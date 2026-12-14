package service

import (
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"time"
)

const (
	exchangeRoute = iota
	accountRoute
	progressRoute
	otherRoute
	routeCount
	maxTrackedClients = 2048
	maxExchanges      = 120
)

// Counts are discarded together every minute. A hard cap bounds memory even
// if a large number of distinct IPv6 addresses reach this small Sandbox.
type rateLimits struct {
	mu        sync.Mutex
	until     time.Time
	clients   map[netip.Addr][routeCount]uint16
	exchanges int
}

// The loopback proxy must replace this header with the TCP peer address.
// Ignore forwarding chains, repeated values and IPv6 interface identifiers.
func clientIP(r *http.Request) netip.Addr {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		host = r.RemoteAddr
	}
	peer, _ := netip.ParseAddr(host)
	peer = peer.Unmap().WithZone("")
	if peer.IsLoopback() {
		values := r.Header.Values("X-Pam-Client-IP")
		if len(values) == 1 && !strings.Contains(values[0], "%") {
			if ip, err := netip.ParseAddr(values[0]); err == nil {
				return ip.Unmap()
			}
		}
	}
	return peer
}

func (l *rateLimits) resetIfExpired(now time.Time) {
	if !now.Before(l.until) {
		l.until = now.Add(time.Minute)
		l.clients = make(map[netip.Addr][routeCount]uint16)
		l.exchanges = 0
	}
}

func (l *rateLimits) allowRequest(r *http.Request, now time.Time) bool {
	peer := clientIP(r)
	bucket, ceiling := otherRoute, uint16(60)
	switch {
	case r.Method == http.MethodPost && r.URL.Path == "/v1/session":
		bucket, ceiling = exchangeRoute, 30
	case r.Method == http.MethodPost && strings.HasPrefix(r.URL.Path, "/v1/posts/") && strings.HasSuffix(r.URL.Path, "/progress"):
		// Diagnostic bursts must not exhaust the budget for real posts and polls.
		bucket = progressRoute
	case r.URL.Path == "/v1/creator" || r.URL.Path == "/v1/posts" ||
		strings.HasPrefix(r.URL.Path, "/v1/posts/") ||
		(r.Method == http.MethodDelete && r.URL.Path == "/v1/session"):
		bucket, ceiling = accountRoute, 120
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	l.resetIfExpired(now)
	counts, known := l.clients[peer]
	if (!known && len(l.clients) >= maxTrackedClients) || counts[bucket] >= ceiling {
		return false
	}
	counts[bucket]++
	l.clients[peer] = counts
	return true
}

// Keep an upstream ceiling across clients, counting only validated grants.
func (l *rateLimits) allowExchange(now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.resetIfExpired(now)
	if l.exchanges >= maxExchanges {
		return false
	}
	l.exchanges++
	return true
}

func rateLimited(w http.ResponseWriter) {
	w.Header().Set("Retry-After", "60")
	fail(w, http.StatusTooManyRequests, "rate_limit_exceeded")
}
