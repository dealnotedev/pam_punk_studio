package service

import (
	"fmt"
	"net/http/httptest"
	"net/netip"
	"testing"
	"time"
)

func TestTrustedClientAddress(t *testing.T) {
	for _, tc := range []struct {
		peer   string
		header []string
		want   string
	}{
		{"127.0.0.1:54321", []string{"192.0.2.1"}, "192.0.2.1"},
		{"[::1]:54321", []string{"2001:db8::1"}, "2001:db8::1"},
		{"127.0.0.1:54321", []string{"::ffff:192.0.2.1"}, "192.0.2.1"},
		{"127.0.0.1:54321", []string{"192.0.2.1", "192.0.2.2"}, "127.0.0.1"},
		{"127.0.0.1:54321", []string{"192.0.2.1,192.0.2.2"}, "127.0.0.1"},
		{"127.0.0.1:54321", []string{"192.0.2.1:80"}, "127.0.0.1"},
		{"127.0.0.1:54321", []string{"fe80::1%eth0"}, "127.0.0.1"},
		{"127.0.0.1:54321", nil, "127.0.0.1"},
		{"192.0.2.5:54321", []string{"192.0.2.1"}, "192.0.2.5"},
		{"[2001:db8::2]:54321", []string{"192.0.2.1"}, "2001:db8::2"},
		{"192.0.2.7", nil, "192.0.2.7"},
	} {
		r := httptest.NewRequest("GET", "/v1/config", nil)
		r.RemoteAddr = tc.peer
		r.Header.Set("X-Forwarded-For", "203.0.113.5")
		for _, ip := range tc.header {
			r.Header.Add("X-Pam-Client-IP", ip)
		}
		if clientIP(r) != netip.MustParseAddr(tc.want) {
			t.Fatalf("bad client address for %s with %v", tc.peer, tc.header)
		}
	}
}

func TestRateLimitsAreIndependent(t *testing.T) {
	f := newFixture(t)
	run := func(ip, method, path string, status int) {
		t.Helper()
		r := httptest.NewRequest(method, path, nil)
		r.RemoteAddr = "127.0.0.1:40638"
		r.Header.Set("X-Pam-Client-IP", ip)
		w := httptest.NewRecorder()
		f.api.ServeHTTP(w, r)
		if w.Code != status {
			t.Fatalf("%s expected %d, got %d", path, status, w.Code)
		}
		if status == 429 && w.Header().Get("Retry-After") == "" {
			t.Error("missing backoff hint")
		}
	}
	for _, route := range []struct {
		method, path  string
		count, status int
	}{
		{"POST", "/v1/session", 30, 415},
		{"POST", progressPath, 60, 401},
		{"GET", "/v1/creator", 120, 401},
		{"GET", "/v1/config", 60, 200},
	} {
		for range route.count {
			run("192.0.2.1", route.method, route.path, route.status)
		}
		run("192.0.2.1", route.method, route.path, 429)
		run("192.0.2.2", route.method, route.path, route.status)
	}
	run("192.0.2.1", "GET", postPath, 429)
	run("192.0.2.1", "POST", "/v1/posts", 429)
	run("192.0.2.1", "DELETE", "/v1/session", 429)
	f.now = f.now.Add(time.Minute)
	run("192.0.2.1", "GET", "/v1/creator", 401)
	run("192.0.2.1", "POST", "/v1/session", 415)
	run("192.0.2.1", "GET", "/v1/config", 200)
}

func TestRateLimitsBoundStateAndUpstreamWork(t *testing.T) {
	var l rateLimits
	now := time.Unix(1800000000, 0)
	r := httptest.NewRequest("GET", "/v1/config", nil)
	for i := range maxTrackedClients {
		r.RemoteAddr = fmt.Sprintf("[2001:db8::%x]:12345", i+1)
		if !l.allowRequest(r, now) {
			t.Fatal("rejected new address below cap")
		}
	}
	r.RemoteAddr = "192.0.2.5:1234"
	if l.allowRequest(r, now) || len(l.clients) != maxTrackedClients {
		t.Fatal("client table exceeded bound")
	}
	r.RemoteAddr = "[2001:db8::1]:8888"
	if !l.allowRequest(r, now) {
		t.Fatal("existing client blocked at capacity")
	}
	for range maxExchanges {
		if !l.allowExchange(now) {
			t.Fatal("unexpected exchange rejection")
		}
	}
	if l.allowExchange(now) {
		t.Fatal("upstream cap exceeded")
	}
	now = now.Add(time.Minute)
	if !l.allowExchange(now) || len(l.clients) != 0 || !l.allowRequest(r, now) {
		t.Fatal("limits did not reset")
	}
}
