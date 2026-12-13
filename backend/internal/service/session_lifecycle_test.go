package service

import (
	"context"
	"database/sql"
	"errors"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"pampunk.studio/tiktok/internal/tiktok"
)

type signalExchange struct {
	*fakeTikTok
	done chan struct{}
}

func TestBrowserStatusLinksAreReadOnly(t *testing.T) {
	f := newFixture(t)
	for path, status := range map[string]int{"/readyz": 200, "/healthz": 200, "/v1/config": 403, "/readyz?debug=1": 403} {
		r := httptest.NewRequest("GET", path, nil)
		r.Header.Set("Sec-Fetch-Site", "none")
		w := httptest.NewRecorder()
		f.api.ServeHTTP(w, r)
		if w.Code != status {
			t.Errorf("%s returned %d, want %d", path, w.Code, status)
		}
	}
}

func TestReadinessNeedsConfigurationAndLiveDatabase(t *testing.T) {
	f := newFixture(t)
	for _, api := range []*API{
		New(f.api.store, nil, testKey, false),
		New(nil, f.provider, testKey, false),
		New(f.api.store, f.provider, "", false),
	} {
		if w := request(api, "GET", "/readyz", "", ""); w.Code != 503 || !strings.Contains(w.Body.String(), "service_unavailable") {
			t.Error("service was ready without configuration")
		}
		if w := request(api, "GET", "/healthz", "", ""); w.Code != 200 {
			t.Error("liveness depends on configuration")
		}
	}
	if got := f.call("GET", "/readyz", "", "", 200); len(got) != 1 || got["status"] != "ready" {
		t.Fatal("unexpected readiness response")
	}
	if err := f.api.store.Close(); err != nil {
		t.Fatal(err)
	}
	if got := f.call("GET", "/readyz", "", "", 503); len(got) != 1 || got["error"] != "service_unavailable" {
		t.Error("readiness ignored database failure")
	}
	f.call("GET", "/healthz", "", "", 200)
}

func (p *signalExchange) Exchange(ctx context.Context, code, verifier, redirect string) (tiktok.Token, error) {
	grant, err := p.fakeTikTok.Exchange(ctx, code, verifier, redirect)
	close(p.done)
	return grant, err
}

func TestCanceledLoginKeepsPreviousSession(t *testing.T) {
	f := newFixture(t)
	bearer, account := f.login()
	p := &signalExchange{f.provider, make(chan struct{})}
	f.api.provider = p
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	req := httptest.NewRequestWithContext(ctx, "POST", "/v1/session", strings.NewReader(loginBody))
	req.Header.Set("Content-Type", "application/json")
	w := httptest.NewRecorder()
	unlock := f.api.lock(account)
	finished := make(chan struct{})
	go func() {
		f.api.ServeHTTP(w, req)
		close(finished)
	}()
	select {
	case <-p.done:
	case <-finished:
		unlock()
		t.Fatal("login did not wait for the account")
	}
	cancel()
	unlock()
	<-finished
	if w.Code == 200 || strings.Contains(w.Body.String(), "session") {
		t.Fatal("issued a new session for a canceled login")
	}
	f.call("GET", "/v1/creator", bearer, "", 200)
}

func TestDisconnectWithExpiredAccess(t *testing.T) {
	for _, reason := range []string{"expired", "revoked", "transient", "valid"} {
		t.Run(reason, func(t *testing.T) {
			f := newFixture(t)
			p := f.provider
			if reason == "expired" {
				p.grant.RefreshExpiresIn = p.grant.ExpiresIn
			}
			bearer, account := f.login()
			f.call("POST", "/v1/posts", bearer, postBody, 200)
			f.now = f.now.Add(2 * time.Hour)
			switch reason {
			case "revoked":
				p.refreshErr = &tiktok.Error{Code: "invalid_grant"}
			case "transient":
				p.refreshErr = &tiktok.Error{Code: "upstream_unavailable"}
				f.call("DELETE", "/v1/session", bearer, "", 502)
				if _, err := f.api.store.lookup(bearer, f.now); err != nil {
					t.Fatal("lost retryable session")
				}
				if _, err := f.api.store.attempt(account, attemptID); err != nil {
					t.Fatal("lost pending post on temporary failure")
				}
				p.refreshErr = nil
				p.grant.AccessToken = "rotated"
			case "valid":
				// Revoke an access token with 30 seconds left directly.
				f.now = f.now.Add(-30 * time.Second)
			}
			f.call("DELETE", "/v1/session", bearer, "", 204)
			if _, err := f.api.store.lookup(bearer, f.now); !errors.Is(err, sql.ErrNoRows) {
				t.Error("disconnected session remains")
			}
			if _, err := f.api.store.attempt(account, attemptID); !errors.Is(err, sql.ErrNoRows) {
				t.Error("disconnected attempt remains")
			}
			switch reason {
			case "valid":
				if p.refreshes != 0 || p.revoked != p.grant.AccessToken {
					t.Error("did not revoke valid token directly")
				}
			case "transient":
				if p.refreshes != 2 || p.revoked != "rotated" {
					t.Error("did not retry revocation after refresh recovered")
				}
			default:
				if p.revoked != "" || (reason == "expired" && p.refreshes != 0) {
					t.Error("used an expired credential")
				}
			}
		})
	}
}
