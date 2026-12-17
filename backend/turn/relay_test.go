package main

import (
	"errors"
	"fmt"
	"net"
	"os"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/pion/turn/v5"
)

func testAllocation(t *testing.T, p *relayPool, user string) net.PacketConn {
	t.Helper()
	c, addr, err := p.AllocatePacketConn(turn.AllocateListenerConfig{Network: "udp4", UserID: user})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	port := addr.(*net.UDPAddr).Port
	if addr.String() != c.LocalAddr().String() || port < 20000 || port > 29999 {
		t.Fatal("unexpected virtual address", addr)
	}
	return c
}

func TestRelayPoolIsolation(t *testing.T) {
	ip := net.IPv4(192, 0, 2, 1)
	p := newRelayPool(ip)
	if p.Validate() != nil || newRelayPool(net.IPv6loopback).Validate() == nil {
		t.Fatal("expected an IPv4-only pool")
	}
	if _, _, err := p.AllocateListener(turn.AllocateListenerConfig{}); err == nil {
		t.Fatal("accepted a TCP listener")
	}
	if _, err := p.AllocateConn(turn.AllocateConnConfig{}); err == nil {
		t.Fatal("accepted an outbound connection")
	}
	for _, cfg := range []turn.AllocateListenerConfig{
		{Network: "udp4"},
		{Network: "udp6", UserID: "u"},
		{Network: "udp4", UserID: "u", RequestedPort: 17000},
	} {
		if _, _, err := p.AllocatePacketConn(cfg); err == nil {
			t.Fatal("accepted unsupported allocation", cfg)
		}
	}
	a := testAllocation(t, p, "desktop")
	b := testAllocation(t, p, "phone")
	port := b.LocalAddr().(*net.UDPAddr).Port
	for _, dst := range []net.Addr{
		nil, a.LocalAddr(), &net.TCPAddr{IP: ip, Port: port},
		&net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port},
		&net.UDPAddr{IP: net.IPv4(198, 51, 100, 12), Port: port},
		&net.UDPAddr{IP: ip, Port: 3478},
	} {
		if _, err := a.WriteTo([]byte("blocked"), dst); err == nil {
			t.Fatal("unexpectedly accepted", dst)
		}
	}
	if _, err := a.WriteTo(make([]byte, relayMTU+1), b.LocalAddr()); err == nil {
		t.Fatal("oversized datagram accepted")
	}
	data := []byte("ok")
	if _, err := a.WriteTo(data, b.LocalAddr()); err != nil {
		t.Fatal(err)
	}
	data[0] = 'x'
	buf := make([]byte, relayMTU)
	b.SetReadDeadline(time.Now().Add(time.Second))
	n, from, err := b.ReadFrom(buf)
	if err != nil || from.String() != a.LocalAddr().String() || string(buf[:n]) != "ok" {
		t.Fatal("datagram lost or mutated", from, err)
	}
	b.Close()
	if _, err := a.WriteTo(data, b.LocalAddr()); err == nil {
		t.Fatal("closed allocation still reachable")
	}
	if active, total, bytes := p.stats(); active != 1 || total != 2 || bytes != 2 {
		t.Fatal(active, total, bytes)
	}
}

func TestRelayPoolCapacity(t *testing.T) {
	p := newRelayPool(net.IPv4(192, 0, 2, 1))
	var wg sync.WaitGroup
	for i := range 12 {
		wg.Go(func() {
			cfg := turn.AllocateListenerConfig{Network: "udp4", UserID: fmt.Sprint(i)}
			for range maxRelaysPerUser + 1 {
				if c, _, err := p.AllocatePacketConn(cfg); err == nil {
					t.Cleanup(func() { c.Close() })
				}
			}
		})
	}
	wg.Wait()
	counts := map[string]int{}
	for port, c := range p.active {
		if port < 20000 || port > 29999 {
			t.Fatal("virtual port outside the reserved range", port)
		}
		counts[c.user]++
		if counts[c.user] > maxRelaysPerUser {
			t.Fatal("user exceeded allocation limit")
		}
	}
	if active, total, _ := p.stats(); active != maxRelays || total != maxRelays {
		t.Fatal(active, total)
	}
}

func TestRelayPoolExpirationAndDeadlines(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		p := newRelayPool(net.IPv4(192, 0, 2, 1))
		a := testAllocation(t, p, "desktop")
		b := testAllocation(t, p, "phone")
		read := make(chan error, 1)
		go func() {
			_, _, err := b.ReadFrom(make([]byte, relayMTU))
			read <- err
		}()
		synctest.Wait()
		b.SetDeadline(time.Now().Add(time.Second))
		if err := <-read; !errors.Is(err, os.ErrDeadlineExceeded) {
			t.Fatal(err)
		}
		if _, err := b.WriteTo([]byte("x"), a.LocalAddr()); !errors.Is(err, os.ErrDeadlineExceeded) {
			t.Fatal(err)
		}
		b.SetDeadline(time.Time{})
		if _, _, err := b.ReadFrom(nil); !errors.Is(err, net.ErrClosed) {
			t.Fatal(err)
		}
		synctest.Wait()
		if active, _, _ := p.stats(); active != 0 {
			t.Fatal("allocations retained after the hard timeout")
		}
	})
}

func TestRelayPoolCongestionDropsWithoutBlocking(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		p := newRelayPool(net.IPv4(192, 0, 2, 1))
		a := testAllocation(t, p, "desktop")
		b := testAllocation(t, p, "phone")
		data := make([]byte, 1024)
		send := func() {
			if _, err := a.WriteTo(data, b.LocalAddr()); err != nil {
				t.Fatal(err)
			}
		}
		for range 1024 {
			send()
			if _, _, err := b.ReadFrom(data); err != nil {
				t.Fatal(err)
			}
		}
		send()
		if _, _, bytes := p.stats(); bytes != 1<<20 {
			t.Fatal("exceeded global burst", bytes)
		}
		time.Sleep(time.Second)
		for range 200 {
			send()
		}
		if _, _, bytes := p.stats(); bytes != 1<<20+128*1024 {
			t.Fatal("expected a bounded queue", bytes)
		}
	})
}
