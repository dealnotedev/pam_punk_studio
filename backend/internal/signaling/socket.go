package signaling

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/coder/websocket"
)

const maxMessage = 32 << 10

type message struct {
	Type, Ticket, SDP string
	Sample            map[string]uint32
}

type reply struct {
	ICEServers []iceServer       `json:"iceServers,omitempty"`
	Type       string            `json:"type"`
	Ticket     string            `json:"ticket,omitempty"`
	ExpiresIn  int               `json:"expiresIn,omitempty"`
	SDP        string            `json:"sdp,omitempty"`
	Code       string            `json:"code,omitempty"`
	Stats      bool              `json:"stats,omitempty"`
	Sample     map[string]uint32 `json:"sample,omitempty"`
}

func failure(code string) reply { return reply{Type: "error", Code: code} }

// Require exact, case-sensitive fields. Duplicate JSON keys and trailing
// values must not acquire different meanings at the two endpoints.
func parse(data []byte) (m message, ok bool) {
	if !utf8.Valid(data) {
		return m, false
	}
	dec := json.NewDecoder(bytes.NewReader(data))
	if tok, err := dec.Token(); err != nil || tok != json.Delim('{') {
		return m, false
	}
	seen := map[string]bool{}
	for dec.More() {
		tok, err := dec.Token()
		key, _ := tok.(string)
		if err != nil || seen[key] {
			return m, false
		}
		seen[key] = true
		switch key {
		case "version":
			var version int
			if dec.Decode(&version) != nil || version != 1 {
				return m, false
			}
		case "type":
			if dec.Decode(&m.Type) != nil {
				return m, false
			}
		case "ticket":
			if dec.Decode(&m.Ticket) != nil || len(m.Ticket) != 43 {
				return m, false
			}
		case "sdp":
			if dec.Decode(&m.SDP) != nil || !strings.HasPrefix(m.SDP, "v=0") || strings.ContainsRune(m.SDP, 0) {
				return m, false
			}
		case "sample":
			if m.Sample = parseSample(dec); m.Sample == nil {
				return m, false
			}
		default:
			return m, false
		}
	}
	if tok, err := dec.Token(); err != nil || tok != json.Delim('}') {
		return m, false
	}
	if _, err := dec.Token(); err != io.EOF {
		return m, false
	}
	switch m.Type {
	case "create", "createStats":
		ok = len(seen) == 2 && seen["version"]
	case "prepare":
		ok = len(seen) == 3 && seen["version"] && seen["ticket"]
	case "join":
		ok = len(seen) == 4 && seen["version"] && seen["ticket"] && seen["sdp"]
	case "answer":
		ok = len(seen) == 2 && seen["sdp"]
	case "stats":
		ok = len(seen) == 2 && seen["sample"]
	case "applied", "cancel":
		ok = len(seen) == 1
	}
	return m, ok
}

// Re-encode only recognized numeric counters. A browser's raw getStats()
// report includes addresses, identifiers and other private data.
func parseSample(dec *json.Decoder) map[string]uint32 {
	if tok, err := dec.Token(); err != nil || tok != json.Delim('{') {
		return nil
	}
	sample := make(map[string]uint32)
	for dec.More() {
		tok, err := dec.Token()
		key, _ := tok.(string)
		if _, duplicate := sample[key]; err != nil || duplicate {
			return nil
		}
		switch key {
		case "ms", "phase", "available", "ice", "dtls", "sctp", "channel", "local", "remote",
			"protocol", "switches", "selected", "pairIn", "pairOut", "packetsIn", "packetsOut",
			"checksIn", "checksOut", "repliesIn", "repliesOut", "transportIn", "transportOut",
			"messagesIn", "messagesOut", "dataIn", "dataOut", "ready", "clipBytes", "buffered",
			"rttMs", "retransmits", "unacked", "cwnd", "rwnd", "visibility":
		default:
			return nil
		}
		var value *uint32
		if dec.Decode(&value) != nil || value == nil || *value > 2147483647 {
			return nil
		}
		sample[key] = *value
	}
	if tok, err := dec.Token(); err != nil || tok != json.Delim('}') || len(sample) == 0 {
		return nil
	}
	return sample
}

func (s *Server) connect(w http.ResponseWriter, r *http.Request, browser bool) {
	conn, err := websocket.Accept(w, r, nil)
	if err != nil {
		return
	}
	defer conn.CloseNow()
	conn.SetReadLimit(maxMessage)
	ctx, cancel := context.WithCancel(s.ctx)
	defer cancel()
	p := &peer{browser: browser, out: make(chan reply, 6)}
	defer s.disconnect(p)
	go s.read(ctx, conn, p)

	ticker := time.NewTicker(20 * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			ping, stop := context.WithTimeout(ctx, 5*time.Second)
			err := conn.Ping(ping)
			stop()
			if err != nil {
				return
			}
		case m := <-p.out:
			data, err := json.Marshal(m)
			if err != nil || len(data) > maxMessage {
				return
			}
			write, stop := context.WithTimeout(ctx, 5*time.Second)
			err = conn.Write(write, websocket.MessageText, data)
			stop()
			if err != nil {
				return
			}
			if m.Type == "error" || m.Type == "cancel" || (m.Type == "paired" && !m.Stats) {
				conn.Close(websocket.StatusNormalClosure, "")
				return
			}
		}
	}
}

func (s *Server) read(ctx context.Context, conn *websocket.Conn, p *peer) {
	defer s.disconnect(p)
	for n := 0; n < 4+maxSamples; n++ {
		// After the first frame the invitation timer bounds every phase.
		timeout := 155 * time.Second
		if n == 0 {
			timeout = 10 * time.Second
		}
		read, stop := context.WithTimeout(ctx, timeout)
		kind, data, err := conn.Read(read)
		stop()
		if err != nil {
			return
		}
		m, ok := parse(data)
		if kind != websocket.MessageText || !ok {
			m = message{}
		}
		if !s.receive(p, m) {
			return
		}
	}
}
