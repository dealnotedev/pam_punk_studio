package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"hash/crc32"
	"io"
	"net"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pion/sctp"
)

func sctpOptions(t *testing.T, args string) sctpEchoOptions {
	t.Helper()
	var opts sctpEchoOptions
	fs := flag.NewFlagSet("sctp", flag.ContinueOnError)
	opts.register(fs)
	if err := fs.Parse(strings.Fields(args)); err != nil {
		t.Fatal(err)
	}
	return opts
}

func TestSCTPEcho(t *testing.T) {
	for _, tc := range []struct {
		args, finish string
	}{
		{"-sctp server", "peer"},
		{"-sctp client -interleaving -zero-checksum -unordered -sctp-mtu 512", "shutdown"},
		{"-sctp server -interleaving -unordered", "shutdown"},
		{"-sctp client -zero-checksum", "peer"},
		{"-sctp client -snap -interleaving -zero-checksum", "peer"},
		{"-sctp client", "abort"},
		{"-sctp server -interleaving", "abort"},
	} {
		t.Run(tc.args, func(t *testing.T) { checkSCTPEcho(t, sctpOptions(t, tc.args), tc.finish) })
	}
}

// Observe the SCTP ports and verification tag of this test endpoint. The
// peer under test always sends its original Pion packets unmodified.
type sctpProbe struct {
	net.Conn
	header atomic.Uint64
}

func (c *sctpProbe) Write(b []byte) (int, error) {
	if len(b) >= 16 && (b[12] == 0 || b[12] == 64) {
		c.header.Store(binary.BigEndian.Uint64(b))
	}
	return c.Conn.Write(b)
}

// ActiveHeartbeat in v1.12.3 emits an empty chunk. Exercise the reference
// peer's response to a real Heartbeat Info TLV separately.
func (c *sctpProbe) heartbeat() error {
	b := make([]byte, 28)
	binary.BigEndian.PutUint64(b, c.header.Load())
	copy(b[12:], []byte{4, 0, 0, 16, 0, 1, 0, 12, 0, 1, 2, 3, 4, 5, 6, 7})
	binary.LittleEndian.PutUint32(b[8:], crc32.Checksum(b, crc32.MakeTable(crc32.Castagnoli)))
	_, err := c.Conn.Write(b)
	return err
}

func checkSCTPEcho(t *testing.T, opts sctpEchoOptions, finish string) {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
	defer cancel()
	in, send := io.Pipe()
	defer send.Close()
	out, receive := io.Pipe()
	defer out.Close()
	stopped := make(chan error, 1)
	go func() {
		err := runSCTP(ctx, in, receive, opts)
		in.CloseWithError(err)
		receive.CloseWithError(err)
		stopped <- err
	}()
	read, write := json.NewDecoder(out), json.NewEncoder(send)
	var hello sctpHello
	if err := read.Decode(&hello); err != nil {
		t.Fatal(err)
	}
	if hello.Type != "ready" || opts.snap != (len(hello.Token) > 0) {
		t.Fatalf("bad ready message %+v", hello)
	}
	conn, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: hello.Port})
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { _ = conn.Close() })
	defer stop()
	reply := sctpHello{Port: conn.LocalAddr().(*net.UDPAddr).Port}
	probe := &sctpProbe{Conn: conn}
	common := []sctp.ClientOption{
		sctp.WithNetConn(probe), sctp.WithEnableInterleaving(opts.interleaving),
		sctp.WithEnableZeroChecksum(opts.zero), sctp.WithMaxMessageSize(sctpMessageLimit),
	}
	if opts.snap {
		reply.Token, err = sctp.GenerateOutOfBandToken(common...)
		if err != nil {
			t.Fatal(err)
		}
		common = append(common, sctp.WithSNAP(reply.Token, hello.Token))
	}
	if err := write.Encode(reply); err != nil {
		t.Fatal(err)
	}
	var assoc *sctp.Association
	if opts.role == "server" || opts.snap {
		assoc, err = sctp.ClientContext(ctx, common...)
	} else {
		assoc, err = sctp.ServerWithOptions(
			sctp.WithNetConn(probe), sctp.WithEnableInterleaving(opts.interleaving),
			sctp.WithEnableZeroChecksum(opts.zero), sctp.WithMaxMessageSize(sctpMessageLimit),
		)
	}
	if err != nil {
		t.Fatal(err)
	}
	defer assoc.Close()
	var connected sctpConnected
	if err := read.Decode(&connected); err != nil {
		t.Fatal(err)
	}
	partial := "forward-tsn"
	if opts.interleaving {
		partial = "i-forward-tsn"
	}
	if connected != (sctpConnected{"connected", opts.interleaving, opts.zero, opts.zero, partial}) {
		t.Fatalf("bad connected message %+v", connected)
	}

	control := func(c sctpCommand) {
		t.Helper()
		if err := write.Encode(c); err != nil {
			t.Fatal(err)
		}
		var ack sctpCommand
		if err := read.Decode(&ack); err != nil {
			t.Fatal(err)
		}
		if c.Type != ack.Type || c.Stream != ack.Stream {
			t.Fatalf("unexpected control reply %+v", ack)
		}
	}
	assoc.ActiveHeartbeat()
	control(sctpCommand{Type: "heartbeat"})

	buf := make([]byte, sctpMessageLimit)
	verify := func(s *sctp.Stream, data []byte, ppid uint32) {
		t.Helper()
		n, got, err := s.ReadSCTP(buf)
		if err != nil {
			t.Fatal(err)
		}
		if uint32(got) != ppid || !bytes.Equal(buf[:n], data) {
			t.Fatalf("stream %d got PPID %d, %d bytes", s.StreamIdentifier(), got, n)
		}
	}

	messages, total := 0, 0
	var reset *sctp.Stream
	for i, sid := range []uint16{0, 3, 11, 14, 0, 3} {
		s, err := assoc.OpenStream(sid, sctp.PayloadTypeWebRTCBinary)
		if err != nil {
			t.Fatal(err)
		}
		s.SetReliabilityParams(i%2 == 0, sctp.ReliabilityTypeReliable, 0)
		ppid := uint32(53 + i)
		data := bytes.Repeat([]byte{byte(i), 0xfe, 0xff, 0}, 1+997*i)
		if _, err := s.WriteSCTP(data, sctp.PayloadProtocolIdentifier(ppid)); err != nil {
			t.Fatal(err)
		}
		verify(s, data, ppid)
		messages++
		total += len(data)
		reset = s
	}

	if err := probe.heartbeat(); err != nil {
		t.Fatal(err)
	}
	if err := reset.Close(); err != nil {
		t.Fatal(err)
	}
	if _, _, err := reset.ReadSCTP(buf); !errors.Is(err, io.EOF) {
		t.Fatalf("missing reciprocal reset: %v", err)
	}
	reopened, err := assoc.OpenStream(reset.StreamIdentifier(), sctp.PayloadTypeWebRTCBinary)
	if err != nil || reopened == reset {
		t.Fatalf("could not reopen reset stream: %v", err)
	}
	again := []byte("first message after reset")
	if _, err := reopened.WriteSCTP(again, sctp.PayloadTypeWebRTCBinary); err != nil {
		t.Fatal(err)
	}
	verify(reopened, again, 53)
	messages++
	total += len(again)

	for i, rel := range []string{"reliable", "timed", "rexmit"} {
		id := uint16(19 + i)
		data := bytes.Repeat([]byte{byte(i), 0x00, 0xf1}, 1373)
		control(sctpCommand{Type: "send", Stream: id, PPID: 122, Data: data, Unordered: true, Reliability: rel, Value: 1000})
		s, err := assoc.AcceptStream()
		if err != nil {
			t.Fatal(err)
		}
		if s.StreamIdentifier() != id {
			t.Fatalf("got stream %d, expected %d", s.StreamIdentifier(), id)
		}
		verify(s, data, 122)
		if i == 0 {
			control(sctpCommand{Type: "reset", Stream: id})
			if _, _, err := s.ReadSCTP(buf); !errors.Is(err, io.EOF) {
				t.Fatalf("missing helper reset: %v", err)
			}
			if err := s.Close(); err != nil {
				t.Fatal(err)
			}
		}
	}

	restarts := 0
	if opts.interleaving && opts.zero && !opts.snap {
		// Keep the existing local stream and perform another complete
		// handshake on the same UDP path after each simulated peer crash.
		persistent, err := assoc.OpenStream(0, sctp.PayloadTypeWebRTCBinary)
		if err != nil {
			t.Fatal(err)
		}
		for generation, interleaved := range []bool{true, false, true} {
			zero := generation == 2
			if err := write.Encode(sctpCommand{Type: "restart", Interleaving: &interleaved, ZeroChecksum: &zero}); err != nil {
				t.Fatal(err)
			}
			var next sctpConnected
			if err := read.Decode(&next); err != nil {
				t.Fatal(err)
			}
			wantPartial := "forward-tsn"
			if interleaved {
				wantPartial = "i-forward-tsn"
			}
			if next != (sctpConnected{"connected", interleaved, true, zero, wantPartial}) {
				t.Fatalf("restart %d metadata mismatch %+v", generation, next)
			}
			message := bytes.Repeat([]byte{byte(generation), 42}, 1536)
			if _, err := persistent.WriteSCTP(message, sctp.PayloadTypeWebRTCBinary); err != nil {
				t.Fatal(err)
			}
			verify(persistent, message, 53)
			messages++
			restarts++
			total += len(message)
		}
	}
	switch finish {
	case "abort":
		// Lose exactly one ordered message with no retransmissions. The peer
		// must skip the missing message and release the next ordered one.
		c := sctpCommand{Type: "send", Stream: 29, PPID: 53, Data: []byte("lost"), DropFirst: true, Reliability: "rexmit"}
		control(c)
		c.Data = []byte("delivered")
		c.DropFirst = false
		control(c)
		s, err := assoc.AcceptStream()
		if err != nil {
			t.Fatal(err)
		}
		verify(s, c.Data, 53)
		if err := write.Encode(sctpCommand{Type: "abort", Reason: "reference abort"}); err != nil {
			t.Fatal(err)
		}
		if _, _, err := s.ReadSCTP(buf); !errors.Is(err, sctp.ErrUserInitiatedAbort) {
			t.Fatalf("missing abort: %v", err)
		}
	case "shutdown":
		if err := write.Encode(sctpCommand{Type: "shutdown"}); err != nil {
			t.Fatal(err)
		}
	case "peer":
		if err := assoc.Shutdown(ctx); err != nil {
			t.Fatal(err)
		}
	}
	var result sctpResult
	if err := read.Decode(&result); err != nil {
		t.Fatal(err)
	}
	if finish == "abort" && (result.Dropped != 1 || opts.interleaving && result.IForwardTSNSent == 0 ||
		!opts.interleaving && result.ForwardTSNSent == 0) {
		t.Fatalf("missing PR-SCTP telemetry %+v", result)
	}
	if result.Shutdown != (finish != "abort") || result.Aborted != (finish == "abort") || result.Type != "closed" ||
		result.Messages != messages || result.Bytes != int64(total) || result.Restarts != restarts ||
		result.Heartbeats < 2 || result.EmptyHeartbeatsSent == 0 || result.HeartbeatAcksSent == 0 || result.Resets != 2 {
		t.Fatalf("unexpected closing summary %+v", result)
	}
	if err := <-stopped; err != nil {
		t.Fatal(err)
	}
}

func TestSCTPRejectsInvalidSetup(t *testing.T) {
	for i, c := range []struct{ args, signal string }{
		{"-sctp invalid", ""},
		{"-sctp server -snap", ""},
		{"-sctp client -sctp-mtu 23", ""},
		{"-sctp server", "{\"port\":0}"},
		{"-sctp client -snap", "{\"port\":42}"},
		{"-sctp server", "{\"port\":42,\"token\":\"AQID\"}"},
	} {
		t.Run(fmt.Sprint(i), func(t *testing.T) {
			ctx, cancel := context.WithTimeout(t.Context(), time.Second)
			defer cancel()
			err := runSCTP(ctx, strings.NewReader(c.signal), io.Discard, sctpOptions(t, c.args))
			if err == nil || errors.Is(err, context.DeadlineExceeded) {
				t.Fatalf("expected prompt rejection, got %v", err)
			}
		})
	}
}

func TestSCTPIdleTimeout(t *testing.T) {
	in, send := io.Pipe()
	defer send.Close()
	for name, input := range map[string]io.Reader{
		"signaling": in,
		"handshake": strings.NewReader(`{"port":1}`),
	} {
		t.Run(name, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(t.Context(), 50*time.Millisecond)
			defer cancel()
			if err := runSCTP(ctx, input, io.Discard, sctpOptions(t, "-sctp server")); !errors.Is(err, context.DeadlineExceeded) {
				t.Fatalf("unexpected result on stalled %s: %v", name, err)
			}
		})
	}
}
