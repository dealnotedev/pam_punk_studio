// Package signaling pairs a desktop and a browser for a single WebRTC offer.
// File bytes never pass through the signaling connection.
package signaling

import (
	"context"
	"embed"
	"errors"
	"log/slog"
	"net/http"
	"net/url"
	"time"
)

//go:embed web/index.html web/receiver.css web/receiver.js
var assets embed.FS

type Config struct {
	Origin                         string
	STUNURLs, TURNURLs, TURNSecret string
}

type Server struct {
	broker
	limits       limits
	ctx          context.Context
	origin, host string
}

func New(ctx context.Context, cfg Config) (*Server, error) {
	origin, err := url.Parse(cfg.Origin)
	if err != nil || !validHost(origin) || cfg.Origin != origin.Scheme+"://"+origin.Host ||
		(origin.Scheme != "https" && !(origin.Scheme == "http" && origin.Hostname() == "127.0.0.1")) {
		return nil, errors.New("set PAM_TRANSFER_ORIGIN to an HTTPS origin or HTTP on 127.0.0.1")
	}
	ice, err := iceSettings(cfg)
	if err != nil {
		return nil, err
	}
	s := &Server{
		ctx: ctx, origin: cfg.Origin, host: origin.Host,
		broker: broker{ice: ice, waiting: make(map[[32]byte]*invitation), totals: make(map[string]aggregate),
			invitationTTL: 120 * time.Second, negotiationTTL: 30 * time.Second},
	}
	go s.report()
	return s, nil
}

// Only fixed, server-selected stages and outcomes enter the journal.
type aggregate struct {
	Count     int
	ElapsedMS int64
}

func (b *broker) record(stage string, elapsed time.Duration) {
	a := b.totals[stage]
	a.Count++
	a.ElapsedMS += elapsed.Milliseconds()
	b.totals[stage] = a
}

func (s *Server) report() {
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-s.ctx.Done():
			return
		case <-ticker.C:
			s.mu.Lock()
			events := s.totals
			s.totals = make(map[string]aggregate)
			s.mu.Unlock()
			for stage, a := range events {
				slog.Info("signaling", "stage", stage, "count", a.Count, "total_elapsed_ms", a.ElapsedMS)
			}
		}
	}
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.Host != s.host || r.URL.RawQuery != "" || r.URL.RawPath != "" {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	h := w.Header()
	h.Set("Cache-Control", "no-store")
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", "default-src 'none'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'; script-src 'self'; style-src 'self'; media-src blob:; connect-src ws"+s.origin[4:]+"/v1/transfers/connect")
	if r.Method != "GET" {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	switch r.URL.Path {
	case "/receive/":
		asset(w, "index.html", "text/html")
		return
	case "/receive/receiver.js":
		asset(w, "receiver.js", "text/javascript")
		return
	case "/receive/receiver.css":
		asset(w, "receiver.css", "text/css")
		return
	case "/v1/transfers/connect":
	default:
		http.NotFound(w, r)
		return
	}
	origins := r.Header.Values("Origin")
	browser := len(origins) > 0
	if (browser && (len(origins) != 1 || origins[0] != s.origin)) || (!browser && r.Header.Get("Sec-Fetch-Site") != "") {
		w.WriteHeader(http.StatusForbidden)
		return
	}
	ip := source(r)
	if !s.limits.acquire(ip) {
		s.mu.Lock()
		s.record("rate_limited", 0)
		s.mu.Unlock()
		w.Header().Set("Retry-After", "60")
		w.WriteHeader(http.StatusTooManyRequests)
		return
	}
	defer s.limits.release(ip)
	s.connect(w, r, browser)
}

func asset(w http.ResponseWriter, file, contentType string) {
	data, err := assets.ReadFile("web/" + file)
	if err != nil {
		w.WriteHeader(http.StatusInternalServerError)
		return
	}
	w.Header().Set("Content-Type", contentType+"; charset=utf-8")
	w.Write(data)
}
