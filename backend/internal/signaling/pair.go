package signaling

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"sync"
	"time"
)

const maxSamples = 48

// All invitation transitions run under one lock. A socket has exactly one
// role and never participates in a second invitation. No I/O under the lock.
type broker struct {
	ice                           iceConfig
	mu                            sync.Mutex
	totals                        map[string]aggregate
	waiting                       map[[32]byte]*invitation
	active                        int
	invitationTTL, negotiationTTL time.Duration
}

type peer struct {
	browser bool
	pair    *invitation
	done    bool
	// Up to three setup replies. Samples always leave room for termination.
	out chan reply
}

type invitation struct {
	sender, receiver *peer
	started          time.Time
	digest           [32]byte
	phase            string
	deadline         time.Time
	timer            *time.Timer
	stats            bool
	samples          int
}

func (b *broker) receive(p *peer, m message) bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	if p.done {
		return false
	}
	if p.pair != nil && b.expire(p.pair) {
		return false
	}

	switch {
	case m.Type == "cancel":
		b.finish(p, reply{Type: "cancel"})
	case (m.Type == "create" || m.Type == "createStats") && !p.browser && p.pair == nil:
		if b.active >= 256 {
			b.finish(p, failure("busy"))
			break
		}
		var raw [32]byte
		rand.Read(raw[:])
		i := &invitation{sender: p, digest: sha256.Sum256(raw[:]), phase: "waiting", started: time.Now(), stats: m.Type == "createStats"}
		p.pair = i
		b.waiting[i.digest] = i
		b.active++
		b.record("created", 0)
		b.arm(i, b.invitationTTL)
		p.out <- reply{Type: "created", Ticket: base64.RawURLEncoding.EncodeToString(raw[:]), ExpiresIn: int(b.invitationTTL.Seconds())}
	case (m.Type == "prepare" || m.Type == "join") && p.browser:
		if p.pair != nil && (m.Type != "join" || p.pair.phase != "waiting") {
			b.finish(p, failure("protocol"))
			break
		}
		raw, err := base64.RawURLEncoding.Strict().DecodeString(m.Ticket)
		i := b.waiting[sha256.Sum256(raw)]
		if err != nil || len(raw) != 32 || i == nil || b.expire(i) ||
			(i.receiver != nil && i.receiver != p) || (p.pair != nil && p.pair != i) {
			b.finish(p, failure("unavailable"))
			break
		}
		i.receiver, p.pair = p, i
		if m.Type == "prepare" {
			b.record("prepared", time.Since(i.started))
			p.out <- reply{Type: "prepared", ICEServers: b.ice.servers()}
			break
		}
		delete(b.waiting, i.digest)
		i.digest = [32]byte{}
		i.phase = "offered"
		b.record("offered", time.Since(i.started))
		b.arm(i, b.negotiationTTL)
		i.sender.out <- reply{Type: "offer", SDP: m.SDP, ICEServers: b.ice.servers()}
	case m.Type == "answer" && !p.browser && p.pair != nil && p.pair.phase == "offered":
		p.pair.phase = "answered"
		b.record("answered", time.Since(p.pair.started))
		p.pair.receiver.out <- reply{Type: "answer", SDP: m.SDP}
	case m.Type == "applied" && p.browser && p.pair != nil && p.pair.phase == "answered":
		i := p.pair
		paired := reply{Type: "paired", Stats: i.stats}
		if !i.stats {
			b.finish(p, paired)
			break
		}
		i.phase = "stats"
		b.record("paired", time.Since(i.started))
		b.arm(i, time.Minute)
		i.sender.out <- paired
		i.receiver.out <- paired
	case m.Type == "stats" && p.browser && p.pair != nil && p.pair.phase == "stats" && p.pair.samples < maxSamples:
		i := p.pair
		i.samples++
		// A slow reader can lose samples. Only the broker writes to out,
		// and it must always have one slot left for the terminal reply.
		out := i.sender.out
		if len(out) < cap(out)-1 {
			out <- reply{Type: "stats", Sample: m.Sample}
		}
	default:
		b.finish(p, failure("protocol"))
	}
	return !p.done
}

func (b *broker) arm(i *invitation, d time.Duration) {
	if i.timer != nil {
		i.timer.Stop()
	}
	i.deadline = time.Now().Add(d)
	i.timer = time.AfterFunc(d, func() {
		b.mu.Lock()
		defer b.mu.Unlock()
		b.expire(i)
	})
}

// Recheck the absolute deadline at claim time, even if the timer is delayed.
// A stale expiry callback cannot cut short an ongoing negotiation.
func (b *broker) expire(i *invitation) bool {
	if time.Now().Before(i.deadline) {
		return false
	}
	code := "timeout"
	if i.phase == "waiting" {
		code = "expired"
	}
	b.finish(i.sender, failure(code))
	return true
}

func (b *broker) disconnect(p *peer) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.finish(p, failure("disconnected"))
}

func (b *broker) finish(p *peer, result reply) {
	if p.done {
		return
	}
	end := func(c *peer) {
		c.done = true
		c.pair = nil
		c.out <- result
	}
	i := p.pair
	outcome := result.Type
	if result.Code != "" {
		outcome = result.Code
	}
	if i == nil {
		b.record(outcome, 0)
		end(p)
		return
	}
	i.timer.Stop()
	b.record(outcome, time.Since(i.started))
	if i.phase == "waiting" {
		delete(b.waiting, i.digest)
	}
	b.active--
	end(i.sender)
	if i.receiver != nil {
		end(i.receiver)
	}
}
