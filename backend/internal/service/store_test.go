package service

import (
	"bytes"
	"database/sql"
	"errors"
	"os"
	"testing"
	"time"
)

func TestStoredCredentialsRequireBothKeys(t *testing.T) {
	f := newFixture(t)
	bearer, account := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	if err := f.api.store.Close(); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(f.path)
	if err != nil {
		t.Fatal(err)
	}
	// A real attempt should exist. The URL, caption, and credentials should not.
	if !bytes.Contains(data, []byte(attemptID)) {
		t.Fatal("expected a persisted attempt")
	}
	grant := f.provider.grant
	for _, s := range []string{bearer, grant.AccessToken, grant.RefreshToken, grant.OpenID, "Private caption", "signed-test-token", verifier, "temporary+code"} {
		if bytes.Contains(data, []byte(s)) {
			t.Fatal("sensitive data found in database")
		}
	}
	for _, tc := range []struct {
		key    []byte
		client string
	}{{f.key, "different-client"}, {randomBytes(), testKey}} {
		store, err := Open(f.path, tc.key, tc.client)
		if err != nil {
			t.Fatal(err)
		}
		if store.account(grant.OpenID) == account {
			t.Error("account identifier shared across deployments")
		}
		if _, err := store.lookup(bearer, f.now); err == nil {
			t.Error("decrypted a different deployment's credentials")
		}
		if err := store.Close(); err != nil {
			t.Fatal(err)
		}
	}
	f.start()
	f.call("GET", "/v1/creator", bearer, "", 200)
	if f.provider.usedToken != grant.AccessToken {
		t.Fatal("credentials did not survive restart")
	}
}

func TestInvalidStorageKey(t *testing.T) {
	if store, err := Open(":memory:", make([]byte, 16), testKey); err == nil {
		store.Close()
		t.Fatal("short storage key accepted")
	}
}

func TestCiphertextBoundToAccountAndSession(t *testing.T) {
	f := newFixture(t)
	_, owner := f.login()
	f.provider.grant.OpenID = "unrelated-user"
	bearer, other := f.login()
	store := f.api.store
	// Substituting another row's encrypted credentials must fail authentication.
	_, err := store.db.Exec(`UPDATE sessions SET credentials=(SELECT credentials FROM sessions WHERE account=?) WHERE account=?`, owner, other)
	if err != nil {
		t.Fatal(err)
	}
	f.call("GET", "/v1/creator", bearer, "", 503)
	if f.provider.queries != 0 {
		t.Fatal("used substituted credentials")
	}
}

func TestPurgePreservesAttemptsAcrossSessionExpiry(t *testing.T) {
	f := newFixture(t)
	bearer, account := f.login()
	f.call("POST", "/v1/posts", bearer, postBody, 200)
	store := f.api.store
	if err := store.Purge(f.now.Add(24 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	// Use the original timestamp to verify deletion, independent of the
	// expiry filter that protects normal authenticated requests.
	if _, err := store.lookup(bearer, f.now); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("expired session still present")
	}
	if _, err := store.attempt(account, attemptID); err != nil {
		t.Fatal("attempt removed too early")
	}
	if err := store.Purge(f.now.Add(48 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	if _, err := store.attempt(account, attemptID); !errors.Is(err, sql.ErrNoRows) {
		t.Fatal("attempt retained after expiry")
	}
}
