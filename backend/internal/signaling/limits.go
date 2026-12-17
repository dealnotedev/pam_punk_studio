package signaling

import (
	"net"
	"net/http"
	"net/netip"
	"sync"
	"time"
)

// Caddy replaces the client IP field. Never use a forwarding chain or trust
// headers from a non-loopback peer. IPs stay in memory for one window.
func source(r *http.Request) netip.Addr {
	host, _, _ := net.SplitHostPort(r.RemoteAddr)
	addr, _ := netip.ParseAddr(host)
	forwarded := r.Header.Values("X-Pam-Client-IP")
	if addr.IsLoopback() && len(forwarded) == 1 {
		if ip, err := netip.ParseAddr(forwarded[0]); err == nil && ip.Zone() == "" {
			return ip.Unmap()
		}
	}
	return addr.Unmap()
}

type limits struct {
	mu       sync.Mutex
	until    time.Time
	attempts map[netip.Addr]int
	open     map[netip.Addr]int
	sockets  int
}

func (l *limits) acquire(ip netip.Addr) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	now := time.Now()
	if !now.Before(l.until) {
		l.until = now.Add(time.Minute)
		l.attempts = make(map[netip.Addr]int)
	}
	if (l.attempts[ip] == 0 && len(l.attempts) >= 4096) || l.attempts[ip] >= 60 {
		return false
	}
	l.attempts[ip]++
	if l.sockets >= 512 || l.open[ip] >= 16 {
		return false
	}
	if l.open == nil {
		l.open = make(map[netip.Addr]int)
	}
	l.sockets++
	l.open[ip]++
	return true
}

func (l *limits) release(ip netip.Addr) {
	l.mu.Lock()
	defer l.mu.Unlock()
	l.sockets--
	l.open[ip]--
	if l.open[ip] == 0 {
		delete(l.open, ip)
	}
}
