package main

import (
	"context"
	"crypto/rand"
	"net"
	"testing"
	"time"

	"github.com/pion/turn/v5"
)

func TestService(t *testing.T) {
	ip := net.IPv4(127, 0, 0, 1)
	udp, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer udp.Close()
	tcp, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer tcp.Close()
	pool := newRelayPool(ip)
	if _, err := startServer(pool, "short", udp, tcp); err == nil {
		t.Fatal("accepted a weak secret")
	}
	secret := rand.Text() + rand.Text()
	server, err := startServer(pool, secret, udp, tcp)
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	client := func(stream bool, key string, ttl time.Duration) *turn.Client {
		t.Helper()
		var conn net.PacketConn
		addr := udp.LocalAddr().String()
		if stream {
			addr = tcp.Addr().String()
			c, err := net.DialTimeout("tcp4", addr, time.Second)
			if err != nil {
				t.Fatal(err)
			}
			conn = turn.NewSTUNConn(c)
		} else {
			c, err := net.ListenPacket("udp4", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			conn = c
		}
		t.Cleanup(func() { conn.Close() })
		name, password, err := turn.GenerateLongTermTURNRESTCredentials(key, rand.Text(), ttl)
		if err != nil {
			t.Fatal(err)
		}
		c, err := turn.NewClient(&turn.ClientConfig{
			Conn: conn, TURNServerAddr: addr, STUNServerAddr: addr,
			Username: name, Password: password, RTO: 20 * time.Millisecond,
		})
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(c.Close)
		if err := c.Listen(); err != nil {
			t.Fatal(err)
		}
		return c
	}
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	for _, denied := range []*turn.Client{
		client(false, secret, -time.Minute), client(true, rand.Text(), time.Minute),
	} {
		if _, err := denied.AllocateWithContext(ctx); err == nil {
			t.Fatal("invalid credential was accepted")
		}
	}
	if active, total, _ := pool.stats(); active != 0 || total != 0 {
		t.Fatal("unauthorized clients allocated relays")
	}
	a, b := client(false, secret, time.Minute), client(true, secret, time.Minute)
	if mapped, err := a.SendBindingRequest(); err != nil || !mapped.(*net.UDPAddr).IP.Equal(ip) {
		t.Fatal("STUN binding failed", err)
	}
	x, err := a.AllocateWithContext(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer x.Close()
	y, err := b.AllocateWithContext(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer y.Close()
	if err := a.CreatePermission(&net.UDPAddr{IP: net.IPv4(10, 0, 0, 1), Port: 1234}); err == nil {
		t.Fatal("permission granted outside the relay")
	}
	if err := a.CreatePermission(y.LocalAddr()); err != nil {
		t.Fatal(err)
	}
	if err := b.CreatePermission(x.LocalAddr()); err != nil {
		t.Fatal(err)
	}
	for range 2 {
		if _, err := x.WriteTo([]byte("clip"), y.LocalAddr()); err != nil {
			t.Fatal(err)
		}
		y.SetReadDeadline(time.Now().Add(time.Second))
		buf := make([]byte, 32)
		n, src, err := y.ReadFrom(buf)
		if err != nil || src.String() != x.LocalAddr().String() || string(buf[:n]) != "clip" {
			t.Fatal("TURN payload mismatch", err)
		}
		x, y = y, x
	}
	if active, total, bytes := pool.stats(); active != 2 || total != 2 || bytes != 8 {
		t.Fatal("unexpected relay totals", active, total, bytes)
	}
}
