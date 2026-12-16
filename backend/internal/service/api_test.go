package service

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"pampunk.studio/tiktok/internal/tiktok"
)

const (
	testKey   = "test-client"
	callback  = "http://127.0.0.1:54632/callback/"
	verifier  = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ"
	loginBody = `{"code":"temporary+code","code_verifier":"` + verifier + `","redirect_uri":"` + callback + `"}`
	attemptID = "test_attempt_0123456789012345"
	signedURL = "https://open-upload.tiktokapis.com/video/?upload_token=signed-test-token"
)

// Only the TikTok boundary is simulated. Requests exercise the actual router,
// SQLite persistence, authentication, and JSON intended for the desktop app.
type fakeTikTok struct {
	grant                                                 tiktok.Token
	creator                                               tiktok.Creator
	result                                                tiktok.Result
	draftResult                                           tiktok.Result
	refreshErr, revokeErr, creatorErr, initErr, statusErr error

	exchanges, refreshes, queries, polls                               int
	code, verifier, redirect, refreshed, revoked, usedToken, publishID string
	posts                                                              []tiktok.Post
	size                                                               int64
	drafts                                                             int
	draftSize                                                          int64
}

func (p *fakeTikTok) Exchange(_ context.Context, code, verifier, redirect string) (tiktok.Token, error) {
	p.exchanges++
	p.code, p.verifier, p.redirect = code, verifier, redirect
	return p.grant, nil
}
func (p *fakeTikTok) Refresh(_ context.Context, token string) (tiktok.Token, error) {
	p.refreshes++
	p.refreshed = token
	return p.grant, p.refreshErr
}
func (p *fakeTikTok) Revoke(_ context.Context, token string) error {
	p.revoked = token
	return p.revokeErr
}
func (p *fakeTikTok) CreatorInfo(_ context.Context, token string) (tiktok.Creator, error) {
	p.queries++
	p.usedToken = token
	return p.creator, p.creatorErr
}
func (p *fakeTikTok) Init(_ context.Context, token string, post tiktok.Post, size int64) (tiktok.Upload, error) {
	p.posts = append(p.posts, post)
	p.usedToken, p.size = token, size
	return tiktok.Upload{PublishID: "provider-id", UploadURL: signedURL}, p.initErr
}
func (p *fakeTikTok) InitDraft(_ context.Context, token string, size int64) (tiktok.Upload, error) {
	p.drafts++
	p.usedToken, p.draftSize = token, size
	return tiktok.Upload{PublishID: "draft-provider-id", UploadURL: signedURL}, p.initErr
}
func (p *fakeTikTok) Status(_ context.Context, token, publishID string) (tiktok.Result, error) {
	p.polls++
	p.usedToken, p.publishID = token, publishID
	if publishID == "draft-provider-id" {
		return p.draftResult, p.statusErr
	}
	return p.result, p.statusErr
}

type fixture struct {
	t        *testing.T
	api      *API
	provider *fakeTikTok
	now      time.Time
	path     string
	key      []byte
	audited  bool
}

func newFixture(t *testing.T) *fixture {
	t.Helper()
	return newFixtureWithAudit(t, false)
}

func newFixtureWithAudit(t *testing.T, audited bool) *fixture {
	t.Helper()
	f := &fixture{
		t: t, now: time.Unix(1800000000, 0), path: filepath.Join(t.TempDir(), "test.db"), key: randomBytes(),
		audited: audited,
		provider: &fakeTikTok{
			grant: tiktok.Token{OpenID: "private-owner-id", AccessToken: "fake-access-value", RefreshToken: "fake-refresh-value",
				ExpiresIn: 7200, RefreshExpiresIn: 15552000, Scope: "video.publish,user.info.basic"},
			creator: tiktok.Creator{CreatorUsername: "artist", CreatorNickname: "Artist", PrivacyLevelOptions: []string{"SELF_ONLY"},
				MaxVideoPostDurationSec: 60, DuetDisabled: true, StitchDisabled: true},
			result:      tiktok.Result{Status: "PROCESSING_UPLOAD"},
			draftResult: tiktok.Result{Status: "SEND_TO_USER_INBOX"},
		},
	}
	f.start()
	t.Cleanup(func() {
		if err := f.api.store.Close(); err != nil {
			t.Error(err)
		}
	})
	return f
}

func (f *fixture) start() {
	f.t.Helper()
	store, err := Open(f.path, f.key, testKey)
	if err != nil {
		f.t.Fatal(err)
	}
	f.api = New(store, f.provider, testKey, f.audited)
	f.api.now = func() time.Time { return f.now }
}

func request(handler http.Handler, method, path, bearer, body string) *httptest.ResponseRecorder {
	r := httptest.NewRequest(method, path, strings.NewReader(body))
	if bearer != "" {
		r.Header.Set("Authorization", "Bearer "+bearer)
	}
	if body != "" {
		r.Header.Set("Content-Type", "application/json; charset=UTF-8")
	}
	w := httptest.NewRecorder()
	handler.ServeHTTP(w, r)
	return w
}

func (f *fixture) call(method, path, bearer, body string, want int) map[string]any {
	f.t.Helper()
	w := request(f.api, method, path, bearer, body)
	if w.Code != want {
		f.t.Fatalf("%s %s returned %d, expected %d: %s", method, path, w.Code, want, w.Body)
	}
	if w.Header().Get("Cache-Control") != "no-store" {
		f.t.Error("missing no-store")
	}
	for _, s := range []string{"fake-access-value", "fake-refresh-value", "private-owner-id", "provider-id", "temporary+code", verifier} {
		if strings.Contains(w.Body.String(), s) {
			f.t.Fatal("upstream credentials or identifiers exposed")
		}
	}
	if want == 204 {
		if w.Body.Len() != 0 {
			f.t.Error("unexpected body on disconnect")
		}
		return nil
	}
	var result map[string]any
	if err := json.Unmarshal(w.Body.Bytes(), &result); err != nil {
		f.t.Fatal(err)
	}
	return result
}

func (f *fixture) login() (bearer, account string) {
	f.t.Helper()
	res := f.call("POST", "/v1/session", "", loginBody, 200)
	bearer, _ = res["session"].(string)
	account, _ = res["account_id"].(string)
	if len(res) != 2 || len(bearer) != 43 || account == "" || bearer == account {
		f.t.Fatal("unexpected login response")
	}
	return bearer, account
}

func TestHealthWithoutConfiguration(t *testing.T) {
	api := New(nil, nil, "", false)
	if w := request(api, "GET", "/healthz", "", ""); w.Code != 200 || !strings.Contains(w.Body.String(), `"status":"ok"`) {
		t.Fatal("health failed")
	}
	if w := request(api, "GET", "/v1/config", "", ""); w.Code != 503 {
		t.Errorf("unconfigured service returned %d", w.Code)
	}
}

func TestDesktopLogin(t *testing.T) {
	f := newFixture(t)
	if got := f.call("GET", "/v1/config", "", "", 200); !reflect.DeepEqual(got, map[string]any{"client_key": testKey}) {
		t.Fatal("unexpected public config")
	}
	f.call("GET", "/v1/creator", "", "", 401)
	f.call("GET", "/v1/creator", strings.Repeat("a", 43), "", 401)
	f.call("GET", "/v1/config?code=private", "", "", 403)
	for _, header := range []string{"Origin", "Sec-Fetch-Site"} {
		r := httptest.NewRequest("GET", "/v1/config", nil)
		r.Header.Set(header, "cross-site")
		w := httptest.NewRecorder()
		f.api.ServeHTTP(w, r)
		if w.Code != 403 {
			t.Errorf("accepted %s", header)
		}
	}
	f.call("POST", "/v1/session", "", "", 415)
	for _, target := range []string{"https://example.com/callback/", "http://127.0.0.1:0/callback/", "http://127.0.0.1:65536/callback/",
		"http://127.0.0.1:*/callback/", callback + "?q=1", callback + "#fragment", strings.TrimSuffix(callback, "/")} {
		f.call("POST", "/v1/session", "", strings.Replace(loginBody, callback, target, 1), 400)
	}
	for _, bad := range []string{loginBody + "{}", `{"unknown":true}`, strings.Replace(loginBody, verifier, "short", 1),
		strings.Replace(loginBody, verifier, strings.Repeat("a", 129), 1), strings.Repeat(" ", 33<<10) + loginBody} {
		f.call("POST", "/v1/session", "", bad, 400)
	}
	if f.provider.exchanges != 0 {
		t.Fatal("invalid grants were exchanged")
	}
	for _, scope := range []string{"video.publish", "video.upload", "user.info.basic", "user.info.basic,video.publish.other"} {
		f.provider.grant.Scope = scope
		res := f.call("POST", "/v1/session", "", loginBody, 403)
		if res["error"] != "scope_not_authorized" || len(res) != 1 {
			t.Fatal("missing scopes accepted")
		}
	}
	f.provider.grant.Scope = "user.info.basic,video.publish"
	bearer, _ := f.login()
	p := f.provider
	if p.code != "temporary+code" || p.verifier != verifier || p.redirect != callback {
		t.Fatal("OAuth parameters changed")
	}
	profile := f.call("GET", "/v1/creator", bearer, "", 200)
	if profile["creator_username"] != "artist" || profile["duet_disabled"] != true || p.usedToken != p.grant.AccessToken {
		t.Fatal("unexpected account data")
	}
}

func TestEachUploadRequiresItsOwnGrant(t *testing.T) {
	f := newFixture(t)
	p := f.provider
	p.grant.Scope = "user.info.basic,video.upload"
	bearer, _ := f.login()
	if got := f.call("GET", "/v1/creator", bearer, "", 403); got["error"] != "publish_scope_required" {
		t.Fatal("an upload-only grant must remain usable for drafts")
	}
	if got := f.call("POST", "/v1/posts", bearer, postBody, 403); got["error"] != "publish_scope_required" {
		t.Fatal("expected a Direct Post grant error")
	}
	f.call("POST", "/v1/posts/drafts", bearer, draftBody, 200)
	if p.queries != 0 || len(p.posts) != 0 || p.drafts != 1 {
		t.Fatal("upload-only account accessed Direct Post")
	}

	// Refresh can change the grant. The old upload permission must not survive.
	f.now = f.now.Add(2 * time.Hour)
	p.grant.Scope = "user.info.basic,video.publish,video.upload.other"
	if got := f.call("POST", "/v1/posts/drafts", bearer, strings.Replace(draftBody, attemptID, attemptID+"2", 1), 403); got["error"] != "upload_scope_required" {
		t.Fatal("expected an upload grant error")
	}
	f.call("POST", "/v1/posts", bearer, strings.Replace(postBody, attemptID, attemptID+"2", 1), 200)
	if p.drafts != 1 || len(p.posts) != 1 {
		t.Fatal("refreshed credentials did not honor the new grant")
	}
}

func TestCreatorPermissionErrorLeavesDraftAccessAvailable(t *testing.T) {
	f := newFixture(t)
	f.provider.grant.Scope += ",video.upload"
	bearer, _ := f.login()
	f.provider.creatorErr = &tiktok.Error{Code: "scope_not_authorized"}
	if got := f.call("GET", "/v1/creator", bearer, "", 403); got["error"] != "publish_scope_required" {
		t.Fatal("missing Direct Post permission must not demand a new session")
	}
	f.call("POST", "/v1/posts/drafts", bearer, draftBody, 200)
}

func TestExchangeLimitResets(t *testing.T) {
	f := newFixture(t)
	f.provider.grant.Scope = ""
	for range 30 {
		f.call("POST", "/v1/session", "", loginBody, 403)
	}
	f.call("POST", "/v1/session", "", loginBody, 429)
	if f.provider.exchanges != 30 {
		t.Fatal("rate-limited request reached TikTok")
	}
	f.now = f.now.Add(time.Minute)
	f.call("POST", "/v1/session", "", loginBody, 403)
}

func TestRefreshSerializesAndPersistsRotation(t *testing.T) {
	f := newFixture(t)
	bearer, _ := f.login()
	p := f.provider
	f.now = f.now.Add(2*time.Hour - time.Minute)
	p.grant.AccessToken = "new-access"
	p.grant.RefreshToken = "new-refresh"
	// Both requests race the same expiry. Exactly one should rotate the token.
	results := make(chan int, 2)
	for range 2 {
		go func() { results <- request(f.api, "GET", "/v1/creator", bearer, "").Code }()
	}
	first, second := <-results, <-results
	if first != 200 || second != 200 || p.refreshes != 1 || p.refreshed != "fake-refresh-value" || p.usedToken != "new-access" {
		t.Fatal("invalid concurrent refresh")
	}
	if err := f.api.store.Close(); err != nil {
		t.Fatal(err)
	}
	f.start()
	f.now = f.now.Add(2 * time.Hour)
	f.call("GET", "/v1/creator", bearer, "", 200)
	if p.refreshes != 2 || p.refreshed != "new-refresh" {
		t.Fatal("rotated refresh token was lost")
	}
	f.now = f.now.Add(24 * time.Hour)
	f.call("GET", "/v1/creator", bearer, "", 401)
	if p.refreshes != 2 {
		t.Fatal("expired session refreshed")
	}
}

func TestRefreshRejectsChangedGrant(t *testing.T) {
	for _, name := range []string{"identity", "scope", "expired", "revoked", "unavailable"} {
		t.Run(name, func(t *testing.T) {
			f := newFixture(t)
			p := f.provider
			if name == "expired" {
				p.grant.RefreshExpiresIn = 7200
			}
			bearer, _ := f.login()
			f.now = f.now.Add(2 * time.Hour)
			want := 401
			switch name {
			case "identity":
				p.grant.OpenID = "other-account"
			case "scope":
				p.grant.Scope = "user.info.basic"
			case "revoked":
				p.refreshErr = &tiktok.Error{Code: "invalid_grant"}
			case "unavailable":
				p.refreshErr = errors.New("fake-refresh-value")
				want = 502
			}
			f.call("GET", "/v1/creator", bearer, "", want)
			if p.queries != 0 || name == "expired" && p.refreshes != 0 {
				t.Fatal("expired or unauthorized grant used")
			}
		})
	}
}
