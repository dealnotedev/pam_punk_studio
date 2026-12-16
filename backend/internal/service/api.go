// Package service implements the single-clip Desktop API.
// Only metadata crosses this boundary. TikTok receives the file from Windows.
package service

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"mime"
	"net/http"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	"pampunk.studio/tiktok/internal/tiktok"
)

type Provider interface {
	Exchange(context.Context, string, string, string) (tiktok.Token, error)
	Refresh(context.Context, string) (tiktok.Token, error)
	Revoke(context.Context, string) error
	CreatorInfo(context.Context, string) (tiktok.Creator, error)
	Init(context.Context, string, tiktok.Post, int64) (tiktok.Upload, error)
	InitDraft(context.Context, string, int64) (tiktok.Upload, error)
	Status(context.Context, string, string) (tiktok.Result, error)
}

type API struct {
	store    *Store
	provider Provider
	key      string
	audited  bool
	now      func() time.Time
	logger   *slog.Logger
	// Bound parallel upstream requests and serialize refresh, disconnect
	// and publishing for the same account. Never lock across a video upload.
	slots  chan struct{}
	locks  [64]sync.Mutex
	limits rateLimits
	mux    *http.ServeMux
}

type fields map[string]string

func New(store *Store, provider Provider, clientKey string, audited bool) *API {
	a := &API{
		store: store, provider: provider, key: clientKey, audited: audited,
		now: time.Now, logger: slog.Default(), slots: make(chan struct{}, 12), mux: http.NewServeMux(),
	}
	a.mux.HandleFunc("GET /readyz", func(w http.ResponseWriter, r *http.Request) {
		if a.store.db.PingContext(r.Context()) != nil {
			internal(w)
			return
		}
		reply(w, http.StatusOK, fields{"status": "ready"})
	})
	a.mux.HandleFunc("GET /v1/config", func(w http.ResponseWriter, r *http.Request) { reply(w, 200, fields{"client_key": a.key}) })
	a.mux.HandleFunc("POST /v1/session", a.login)
	a.mux.HandleFunc("DELETE /v1/session", a.auth(a.logout))
	a.mux.HandleFunc("GET /v1/creator", a.auth(a.creator))
	a.mux.HandleFunc("POST /v1/posts", a.auth(a.start))
	a.mux.HandleFunc("POST /v1/posts/drafts", a.auth(a.startDraft))
	a.mux.HandleFunc("GET /v1/posts/{attempt}", a.auth(a.status))
	a.mux.HandleFunc(progressPattern, a.auth(a.progress))
	return a
}

func (a *API) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Referrer-Policy", "no-referrer")
	// Allow direct navigation to public status pages. The desktop API has
	// no browser callers, including during the OAuth exchange.
	probe := r.Method == http.MethodGet && (r.URL.Path == "/healthz" || r.URL.Path == "/readyz")
	if r.Header.Get("Origin") != "" || (!probe && r.Header.Get("Sec-Fetch-Site") != "") || r.URL.RawQuery != "" {
		fail(w, 403, "forbidden")
		return
	}
	if r.Method == "GET" && r.URL.Path == "/healthz" {
		reply(w, 200, fields{"status": "ok"})
		return
	}
	if !a.limits.allowRequest(r, a.now()) {
		rateLimited(w)
		return
	}
	if a.provider == nil || a.store == nil || a.key == "" {
		fail(w, 503, "service_unavailable")
		return
	}
	select {
	case a.slots <- struct{}{}:
		defer func() { <-a.slots }()
	default:
		fail(w, 429, "rate_limit_exceeded")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 21*time.Second)
	defer cancel()
	a.mux.ServeHTTP(w, r.WithContext(ctx))
}

func reply(w http.ResponseWriter, status int, body any) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}
func fail(w http.ResponseWriter, status int, code string) { reply(w, status, fields{"error": code}) }
func internal(w http.ResponseWriter)                      { fail(w, 503, "service_unavailable") }

const (
	publishScopeRequired = "publish_scope_required"
	uploadScopeRequired  = "upload_scope_required"
)

// A revoked permission for one action can leave the other available.
// Keep the distinction in both the immediate response and any saved failure.
func postingError(err error, missingScope string) error {
	var e *tiktok.Error
	if errors.As(err, &e) && e.Code == "scope_not_authorized" {
		return &tiktok.Error{Code: missingScope, HTTPStatus: e.HTTPStatus}
	}
	return err
}

func upstream(w http.ResponseWriter, err error) {
	code := tiktok.ErrorCode(err)
	switch code {
	case "access_token_invalid", "invalid_grant":
		fail(w, 401, "unauthorized")
	case "invalid_request", "invalid_param", "privacy_level_option_mismatch":
		fail(w, 400, code)
	case "rate_limit_exceeded":
		fail(w, 429, code)
	case publishScopeRequired, uploadScopeRequired, "scope_not_authorized", "access_denied",
		"spam_risk_too_many_posts", "spam_risk_user_banned_from_posting",
		"spam_risk_too_many_pending_share", "reached_active_user_cap", "unaudited_client_can_only_post_to_private_accounts":
		fail(w, 403, code)
	default:
		fail(w, 502, code)
	}
}

func decode(w http.ResponseWriter, r *http.Request, v any) bool {
	media, _, err := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if err != nil || media != "application/json" {
		fail(w, 415, "invalid_request")
		return false
	}
	d := json.NewDecoder(http.MaxBytesReader(w, r.Body, 32<<10))
	d.DisallowUnknownFields()
	if d.Decode(v) != nil || d.Decode(new(any)) != io.EOF {
		fail(w, 400, "invalid_request")
		return false
	}
	return true
}

var verifierPattern = regexp.MustCompile("^[a-zA-Z0-9._~-]{43,128}$")
var redirectPattern = regexp.MustCompile("^http://127[.]0[.]0[.]1:([1-9][0-9]{0,4})/callback/$")
var bearerPattern = regexp.MustCompile("^[a-zA-Z0-9_-]{43}$")

func validRedirect(raw string) bool {
	parts := redirectPattern.FindStringSubmatch(raw)
	if parts == nil {
		return false
	}
	port, err := strconv.Atoi(parts[1])
	return err == nil && port <= 65535
}

func permitted(t tiktok.Token) bool {
	return t.HasScope("user.info.basic") && (t.HasScope("video.publish") || t.HasScope("video.upload"))
}

func (a *API) lock(account string) func() {
	m := &a.locks[account[0]%64]
	m.Lock()
	return m.Unlock
}

func (a *API) login(w http.ResponseWriter, r *http.Request) {
	var grant struct {
		Code     string `json:"code"`
		Verifier string `json:"code_verifier"`
		Redirect string `json:"redirect_uri"`
	}
	if !decode(w, r, &grant) {
		return
	}
	if strings.TrimSpace(grant.Code) == "" || len(grant.Code) > 4096 || !verifierPattern.MatchString(grant.Verifier) || !validRedirect(grant.Redirect) {
		fail(w, 400, "invalid_request")
		return
	}
	if !a.limits.allowExchange(a.now()) {
		rateLimited(w)
		return
	}
	t, err := a.provider.Exchange(r.Context(), grant.Code, grant.Verifier, grant.Redirect)
	if err != nil {
		upstream(w, err)
		return
	}
	account := a.store.account(t.OpenID)
	unlock := a.lock(account)
	defer unlock()
	// A canceled login can finish its exchange and then wait for an upload
	// initialization. Do not replace the previous session in that case.
	if r.Context().Err() != nil {
		internal(w)
		return
	}
	if !permitted(t) {
		fail(w, 403, "scope_not_authorized")
		return
	}
	token, err := a.store.login(t, a.now())
	if err != nil {
		internal(w)
		return
	}
	reply(w, 200, fields{"account_id": account, "session": token})
}

func (a *API) auth(next func(http.ResponseWriter, *http.Request, session)) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		bearer, ok := strings.CutPrefix(r.Header.Get("Authorization"), "Bearer ")
		if !ok || !bearerPattern.MatchString(bearer) {
			fail(w, 401, "unauthorized")
			return
		}
		v, err := a.store.lookup(bearer, a.now())
		if err != nil {
			authError(w, err)
			return
		}
		// Desktop reports only read the session and attempt. They must
		// never rotate tokens or hold the account lock while reading a body.
		if r.Pattern == progressPattern {
			next(w, r, v)
			return
		}
		unlock := a.lock(v.account)
		defer unlock()
		// Sign-in can replace this session while waiting on the account lock.
		v, err = a.store.lookup(bearer, a.now())
		if err != nil {
			authError(w, err)
			return
		}
		if r.Context().Err() != nil {
			internal(w)
			return
		}
		now := a.now().Unix()
		disconnect := r.Pattern == "DELETE /v1/session"
		// A still-valid token can be revoked directly, including in the
		// last minute before expiry. Do not rotate it just to disconnect.
		if v.AccessUntil <= now+60 && !(disconnect && v.AccessUntil > now) {
			if v.RefreshUntil <= now {
				if disconnect {
					a.clearSession(w, v)
					return
				}
				fail(w, 401, "unauthorized")
				return
			}
			t, err := a.provider.Refresh(r.Context(), v.Refresh)
			if err != nil {
				if disconnect && tiktok.ErrorCode(err) == "invalid_grant" {
					a.clearSession(w, v)
					return
				}
				upstream(w, err)
				return
			}
			if a.store.account(t.OpenID) != v.account || !permitted(t) {
				fail(w, 401, "unauthorized")
				return
			}
			v.credentials = newCredentials(t, a.now())
			if a.store.save(v) != nil {
				internal(w)
				return
			}
		}
		next(w, r, v)
	}
}

func authError(w http.ResponseWriter, err error) {
	if errors.Is(err, sql.ErrNoRows) {
		fail(w, 401, "unauthorized")
		return
	}
	internal(w)
}

func (a *API) logout(w http.ResponseWriter, r *http.Request, v session) {
	err := a.provider.Revoke(r.Context(), v.Access)
	if err != nil && tiktok.ErrorCode(err) != "access_token_invalid" {
		upstream(w, err)
		return
	}
	a.clearSession(w, v)
}

func (a *API) clearSession(w http.ResponseWriter, v session) {
	if a.store.disconnect(v.account) != nil {
		internal(w)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (a *API) creator(w http.ResponseWriter, r *http.Request, v session) {
	if !v.CanPublish {
		fail(w, 403, publishScopeRequired)
		return
	}
	c, err := a.provider.CreatorInfo(r.Context(), v.Access)
	if err != nil {
		upstream(w, postingError(err, publishScopeRequired))
		return
	}
	// Audit status belongs to this deployment. Keep the creator's actual
	// options intact so Desktop can explain unavailable choices.
	reply(w, 200, struct {
		tiktok.Creator
		Audited bool `json:"audited"`
	}{Creator: c, Audited: a.audited})
}
