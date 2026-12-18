package main

import (
	"crypto/rand"
	"encoding/binary"
	"errors"
	"net"
	"os"
	"slices"
	"sync"
	"time"

	"github.com/pion/turn/v5"
	"golang.org/x/time/rate"
)

const (
	maxRelays        = 48
	maxRelaysPerUser = 6
	firstRelayPort   = 20000
	relayPortCount   = 10000
	relayLifetime    = 10 * time.Minute
	relayMTU         = 1600 // Pion reads each relayed datagram into a 1600-byte buffer.
)

// Both peers must allocate on this server. The public candidate ports are
// virtual addresses, never OS sockets. No packet can leave this pool except
// through Pion on a client's existing TURN connection.
type relayPool struct {
	ip      net.IP
	mu      sync.Mutex
	active  map[int]*relayConn
	traffic *rate.Limiter
	total   uint64
	bytes   uint64
}

var _ turn.RelayAddressGenerator = (*relayPool)(nil)

func newRelayPool(publicIP net.IP) *relayPool {
	return &relayPool{
		ip:      slices.Clone(publicIP.To4()),
		active:  make(map[int]*relayConn),
		traffic: rate.NewLimiter(8<<20, 1<<20),
	}
}

func (p *relayPool) Validate() error {
	if !p.ip.IsGlobalUnicast() && !p.ip.IsLoopback() {
		return errors.New("expected an IPv4 relay address")
	}
	return nil
}

func (p *relayPool) stats() (active int, total uint64, bytes uint64) {
	p.mu.Lock()
	defer p.mu.Unlock()
	return len(p.active), p.total, p.bytes
}

func (p *relayPool) AllocatePacketConn(cfg turn.AllocateListenerConfig) (net.PacketConn, net.Addr, error) {
	if cfg.Network != "udp4" || cfg.RequestedPort != 0 || cfg.UserID == "" {
		return nil, nil, errors.New("expected an authenticated UDP4 allocation without port reservation")
	}
	p.mu.Lock()
	defer p.mu.Unlock()
	if len(p.active) >= maxRelays {
		return nil, nil, errors.New("relay capacity reached")
	}
	var count int
	for _, c := range p.active {
		if c.user == cfg.UserID {
			count++
		}
	}
	if count >= maxRelaysPerUser {
		return nil, nil, errors.New("user allocation limit reached")
	}

	// Keep direct probes to virtual ports away from LiveKit and the
	// host's ephemeral port range. Only 48 of 10000 can be occupied.
	var b [4]byte
	rand.Read(b[:])
	offset := int(binary.BigEndian.Uint32(b[:]) % relayPortCount)
	for p.active[firstRelayPort+offset] != nil {
		offset = (offset + 1) % relayPortCount
	}
	port := firstRelayPort + offset
	c := &relayConn{
		pool: p, port: port, user: cfg.UserID,
		inbox: make(chan relayPacket, 128),
		wake:  make(chan struct{}),
	}
	p.active[port] = c
	p.total++
	// Bound even a continuously refreshed allocation. Closing unblocks
	// Pion's ReadFrom, which also removes the allocation from its manager.
	c.expiry = time.AfterFunc(relayLifetime, func() { c.Close() })
	return c, c.LocalAddr(), nil
}

// TURN over TCP still uses UDP allocations. Disable RFC 6062 peer sockets.
func (*relayPool) AllocateListener(turn.AllocateListenerConfig) (net.Listener, net.Addr, error) {
	return nil, nil, errors.ErrUnsupported
}

func (*relayPool) AllocateConn(turn.AllocateConnConfig) (net.Conn, error) {
	return nil, errors.ErrUnsupported
}

type relayPacket struct {
	from int
	data []byte
}

type relayConn struct {
	pool  *relayPool
	port  int
	user  string
	inbox chan relayPacket

	// Protected by pool.mu. Closing wake notifies all outstanding readers.
	wake       chan struct{}
	expiry     *time.Timer
	readUntil  time.Time
	writeUntil time.Time
}

func (c *relayConn) LocalAddr() net.Addr {
	return &net.UDPAddr{IP: slices.Clone(c.pool.ip), Port: c.port}
}

func (c *relayConn) WriteTo(data []byte, addr net.Addr) (int, error) {
	p := c.pool
	p.mu.Lock()
	defer p.mu.Unlock()
	if p.active[c.port] != c {
		return 0, net.ErrClosed
	}
	now := time.Now()
	if !c.writeUntil.IsZero() && !now.Before(c.writeUntil) {
		return 0, os.ErrDeadlineExceeded
	}
	dst, ok := addr.(*net.UDPAddr)
	if !ok || dst == nil || !dst.IP.Equal(p.ip) || dst.Zone != "" || dst.Port == c.port || p.active[dst.Port] == nil {
		return 0, errors.New("peer is outside the relay pool")
	}
	if len(data) == 0 || len(data) > relayMTU {
		return 0, errors.New("invalid relay packet size")
	}
	// Model congestion as UDP loss. A slow peer must never stall the
	// shared listener. The pool lock serializes all producers.
	queue := p.active[dst.Port].inbox
	if len(queue) < cap(queue) && p.traffic.AllowN(now, len(data)) {
		queue <- relayPacket{from: c.port, data: slices.Clone(data)}
		p.bytes += uint64(len(data))
	}
	return len(data), nil
}

func (c *relayConn) ReadFrom(buf []byte) (int, net.Addr, error) {
	p := c.pool
	for {
		p.mu.Lock()
		closed := p.active[c.port] != c
		wake, deadline := c.wake, c.readUntil
		p.mu.Unlock()
		if closed {
			return 0, nil, net.ErrClosed
		}
		var timeout <-chan time.Time
		if !deadline.IsZero() {
			if time.Until(deadline) <= 0 {
				return 0, nil, os.ErrDeadlineExceeded
			}
			timeout = time.After(time.Until(deadline))
		}
		select {
		case packet := <-c.inbox:
			return copy(buf, packet.data), &net.UDPAddr{IP: slices.Clone(p.ip), Port: packet.from}, nil
		case <-wake:
		case <-timeout:
		}
	}
}

func (c *relayConn) Close() error {
	c.pool.mu.Lock()
	defer c.pool.mu.Unlock()
	if c.pool.active[c.port] == c {
		delete(c.pool.active, c.port)
		c.expiry.Stop()
		close(c.wake)
	}
	return nil
}

func (c *relayConn) SetDeadline(t time.Time) error {
	return c.setDeadline(t, true, true)
}

func (c *relayConn) SetReadDeadline(t time.Time) error {
	return c.setDeadline(t, true, false)
}

func (c *relayConn) SetWriteDeadline(t time.Time) error {
	return c.setDeadline(t, false, true)
}

func (c *relayConn) setDeadline(t time.Time, read, write bool) error {
	c.pool.mu.Lock()
	defer c.pool.mu.Unlock()
	if c.pool.active[c.port] != c {
		return net.ErrClosed
	}
	if read {
		c.readUntil = t
		close(c.wake)
		c.wake = make(chan struct{})
	}
	if write {
		c.writeUntil = t
	}
	return nil
}
