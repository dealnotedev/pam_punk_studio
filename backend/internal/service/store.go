package service

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/json"
	"errors"
	"time"

	_ "modernc.org/sqlite"

	"pampunk.studio/tiktok/internal/tiktok"
)

const sessionLifetime = 24 * time.Hour
const attemptLifetime = 48 * time.Hour
const uploadLifetime = time.Hour

// The database never contains a usable session key or an unencrypted token.
// Account IDs are stable only within one deployment and TikTok client.
type Store struct {
	db         *sql.DB
	box        cipher.AEAD
	accountKey []byte
}

func Open(path string, key []byte, clientKey string) (*Store, error) {
	if len(key) != 32 {
		return nil, errors.New("expected a 32-byte storage key")
	}
	block, err := aes.NewCipher(mac(key, "pam-tiktok-credentials-v1:"+clientKey))
	if err != nil {
		return nil, err
	}
	box, err := cipher.NewGCMWithRandomNonce(block)
	if err != nil {
		return nil, err
	}
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	_, err = db.Exec(`
        PRAGMA busy_timeout=5000;
        PRAGMA secure_delete=ON;
        CREATE TABLE IF NOT EXISTS sessions (
          account TEXT PRIMARY KEY, digest BLOB NOT NULL UNIQUE,
          credentials BLOB NOT NULL, expires INTEGER NOT NULL
        );
        CREATE TABLE IF NOT EXISTS attempts (
          account TEXT NOT NULL, attempt TEXT NOT NULL,
          created INTEGER NOT NULL, publish_id TEXT NOT NULL DEFAULT '',
          outcome TEXT NOT NULL DEFAULT '', reason TEXT NOT NULL DEFAULT '',
          PRIMARY KEY(account,attempt)
        );
        CREATE INDEX IF NOT EXISTS attempts_age ON attempts(created);
    `)
	if err != nil {
		db.Close()
		return nil, err
	}
	return &Store{db, box, mac(key, "pam-tiktok-account-v1:"+clientKey)}, nil
}

func mac(key []byte, value string) []byte {
	h := hmac.New(sha256.New, key)
	h.Write([]byte(value))
	return h.Sum(nil)
}

func (s *Store) Close() error { return s.db.Close() }

func (s *Store) Purge(now time.Time) error {
	if _, err := s.db.Exec("DELETE FROM sessions WHERE expires<=?", now.Unix()); err != nil {
		return err
	}
	_, err := s.db.Exec("DELETE FROM attempts WHERE created<=?", now.Add(-attemptLifetime).Unix())
	return err
}

type credentials struct {
	Access       string
	Refresh      string
	AccessUntil  int64
	RefreshUntil int64
	CanPublish   bool
	CanUpload    bool
}

func newCredentials(t tiktok.Token, now time.Time) credentials {
	return credentials{
		Access: t.AccessToken, Refresh: t.RefreshToken,
		AccessUntil: now.Unix() + t.ExpiresIn, RefreshUntil: now.Unix() + t.RefreshExpiresIn,
		CanPublish: t.HasScope("video.publish"), CanUpload: t.HasScope("video.upload"),
	}
}

type session struct {
	account string
	digest  [32]byte
	expires int64
	credentials
}

func (s *Store) account(openID string) string {
	return base64.RawURLEncoding.EncodeToString(mac(s.accountKey, openID))
}

func (s *Store) login(t tiktok.Token, now time.Time) (string, error) {
	bearer := base64.RawURLEncoding.EncodeToString(randomBytes())
	sess := session{s.account(t.OpenID), sha256.Sum256([]byte(bearer)), now.Add(sessionLifetime).Unix(), newCredentials(t, now)}
	return bearer, s.save(sess)
}

func randomBytes() []byte {
	var buf [32]byte
	rand.Read(buf[:])
	return buf[:]
}

func (v session) aad() []byte {
	return append([]byte(v.account), v.digest[:]...)
}

// Only one active desktop session per account. Reconnecting keeps the user's
// attempt history so the app can check an upload after signing in again.
func (s *Store) save(v session) error {
	clear, err := json.Marshal(v.credentials)
	if err != nil {
		return err
	}
	sealed := s.box.Seal(nil, nil, clear, v.aad())
	_, err = s.db.Exec(`INSERT INTO sessions(account,digest,credentials,expires)
        VALUES(?,?,?,?) ON CONFLICT(account) DO UPDATE SET
        digest=excluded.digest, credentials=excluded.credentials, expires=excluded.expires`,
		v.account, v.digest[:], sealed, v.expires)
	return err
}

func (s *Store) lookup(bearer string, now time.Time) (session, error) {
	v := session{digest: sha256.Sum256([]byte(bearer))}
	var sealed []byte
	err := s.db.QueryRow(`SELECT account,credentials,expires FROM sessions
       WHERE digest=? AND expires>?`, v.digest[:], now.Unix()).Scan(&v.account, &sealed, &v.expires)
	if err != nil {
		return session{}, err
	}
	clear, err := s.box.Open(nil, nil, sealed, v.aad())
	if err != nil {
		return session{}, err
	}
	// Earlier sessions required video.publish and did not record scopes.
	// New credentials write both fields, including an explicit false.
	v.CanPublish = true
	if err = json.Unmarshal(clear, &v.credentials); err != nil {
		return session{}, err
	}
	return v, nil
}

func (s *Store) disconnect(account string) error {
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err = tx.Exec("DELETE FROM sessions WHERE account=?", account); err != nil {
		return err
	}
	if _, err = tx.Exec("DELETE FROM attempts WHERE account=?", account); err != nil {
		return err
	}
	return tx.Commit()
}

type attempt struct {
	created                    int64
	publishID, outcome, reason string
}

func (s *Store) attempt(account, id string) (attempt, error) {
	var a attempt
	err := s.db.QueryRow(`SELECT created,publish_id,outcome,reason FROM attempts
        WHERE account=? AND attempt=?`, account, id).Scan(&a.created, &a.publishID, &a.outcome, &a.reason)
	return a, err
}

// Reserve before calling TikTok. A crash during init must not allow the same
// request to be sent twice. The signed upload URL is never persisted.
func (s *Store) reserve(account, id string, now time.Time) (bool, error) {
	result, err := s.db.Exec(`INSERT INTO attempts(account,attempt,created) VALUES(?,?,?)
       ON CONFLICT(account,attempt) DO NOTHING`, account, id, now.Unix())
	if err != nil {
		return false, err
	}
	n, err := result.RowsAffected()
	return n == 1, err
}

func (s *Store) accepted(account, id, publishID string) error {
	res, err := s.db.Exec("UPDATE attempts SET publish_id=? WHERE account=? AND attempt=?", publishID, account, id)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil || n != 1 {
		return errors.New("could not persist attempt")
	}
	return nil
}

func (s *Store) finish(account, id string, result tiktok.Result) error {
	_, err := s.db.Exec(`UPDATE attempts SET outcome=?,reason=? WHERE account=? AND attempt=?`,
		result.Status, result.FailReason, account, id)
	return err
}
