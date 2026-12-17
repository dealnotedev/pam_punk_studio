package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	"github.com/pion/datachannel"
	"github.com/pion/logging"
	"github.com/pion/sctp"
)

type dcHarness struct {
	ctx     context.Context
	sctp    *sctp.Association
	read    *json.Decoder
	write   *json.Encoder
	stopped <-chan error
}

func startDataChannel(t *testing.T, mode string, hello dcCommand, interleaving bool) *dcHarness {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 6*time.Second)
	t.Cleanup(cancel)
	in, send := io.Pipe()
	t.Cleanup(func() { send.Close() })
	out, receive := io.Pipe()
	t.Cleanup(func() { out.Close() })
	done := make(chan error, 1)
	go func() {
		err := runDataChannel(ctx, in, receive, mode, interleaving)
		in.CloseWithError(err)
		receive.CloseWithError(err)
		done <- err
	}()
	h := &dcHarness{ctx: ctx, read: json.NewDecoder(out), write: json.NewEncoder(send), stopped: done}
	var ready sctpHello
	if err := h.read.Decode(&ready); err != nil || ready.Type != "ready" {
		t.Fatalf("bad ready event %+v: %v", ready, err)
	}
	udp, err := net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: ready.Port})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { udp.Close() })
	stop := context.AfterFunc(ctx, func() { _ = udp.Close(); _ = out.CloseWithError(ctx.Err()) })
	t.Cleanup(func() { stop() })
	hello.Port = udp.LocalAddr().(*net.UDPAddr).Port
	if err = h.write.Encode(hello); err != nil {
		t.Fatal(err)
	}
	h.sctp, err = sctp.ClientContext(ctx, sctp.WithNetConn(udp), sctp.WithEnableInterleaving(interleaving))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { h.sctp.Close() })
	var connected sctpConnected
	if err = h.read.Decode(&connected); err != nil || connected.Type != "connected" || connected.Interleaving != interleaving {
		t.Fatalf("bad SCTP event %+v: %v", connected, err)
	}
	return h
}

func (h *dcHarness) open(t *testing.T, mode string, cfg dcConfig) *datachannel.DataChannel {
	t.Helper()
	config := &datachannel.Config{LoggerFactory: logging.NewDefaultLoggerFactory()}
	var dc *datachannel.DataChannel
	var err error
	if mode == "dial" {
		dc, err = datachannel.Accept(h.sctp, config)
	} else {
		config.ChannelType = cfg.ChannelType
		config.Label = cfg.Label
		config.Priority = cfg.Priority
		config.Protocol = cfg.Protocol
		config.ReliabilityParameter = cfg.ReliabilityParameter
		config.Negotiated = cfg.Negotiated
		dc, err = datachannel.Dial(h.sctp, cfg.Stream, config)
	}
	if err != nil {
		t.Fatal(err)
	}
	var opened dcCommand
	if err = h.read.Decode(&opened); err != nil || opened.Type != "channel" || opened.dcConfig != cfg {
		t.Fatalf("bad channel event %+v: %v", opened, err)
	}
	if dc.ChannelType != cfg.ChannelType || dc.StreamIdentifier() != cfg.Stream || dc.Negotiated != cfg.Negotiated ||
		dc.Label != cfg.Label || dc.Protocol != cfg.Protocol || dc.Priority != cfg.Priority ||
		dc.ReliabilityParameter != cfg.ReliabilityParameter {
		t.Fatalf("unexpected peer metadata %+v", dc.Config)
	}
	return dc
}

func (h *dcHarness) command(t *testing.T, c dcCommand) {
	t.Helper()
	if err := h.write.Encode(c); err != nil {
		t.Fatal(err)
	}
	var reply dcCommand
	if err := h.read.Decode(&reply); err != nil || reply.Type != c.Type || reply.Stream != c.Stream {
		t.Fatalf("bad %s reply %+v: %v", c.Type, reply, err)
	}
}

func (h *dcHarness) finish(t *testing.T, abort bool, dropped uint64, resets int) {
	t.Helper()
	var r sctpResult
	if err := h.read.Decode(&r); err != nil || r.Type != "closed" || r.Aborted != abort || r.Shutdown == abort ||
		r.Dropped != dropped || r.Resets != resets {
		t.Fatalf("unexpected result %+v: %v", r, err)
	}
	if err := <-h.stopped; err != nil {
		t.Fatal(err)
	}
}

func checkDataChannelRead(t *testing.T, ch *datachannel.DataChannel, want []byte, text bool) {
	t.Helper()
	buf := make([]byte, 65536)
	n, gotText, err := ch.ReadDataChannel(buf)
	if err != nil || text != gotText || !bytes.Equal(buf[:n], want) {
		t.Fatalf("expected text=%v len=%d, got text=%v len=%d: %v", text, len(want), gotText, n, err)
	}
}

func TestStandaloneDataChannel(t *testing.T) {
	for _, mode := range []string{"accept", "dial", "negotiated"} {
		for _, kind := range []datachannel.ChannelType{0, 1, 2, 128, 129, 130} {
			t.Run(fmt.Sprintf("%s_%s", mode, kind), func(t *testing.T) {
				cfg := dcConfig{
					Stream: 17, ChannelType: kind, Negotiated: mode == "negotiated", Priority: 512,
					Label: "\ufeffClip 🎬\x00", Protocol: "transfer.δ",
				}
				if kind&0x7f != 0 {
					cfg.ReliabilityParameter = 5000
				}
				h := startDataChannel(t, mode, dcCommand{dcConfig: cfg}, kind >= 128)
				dc := h.open(t, mode, cfg)
				var total int
				for _, m := range []struct {
					data []byte
					text bool
				}{
					{[]byte("\ufeffHello 🎬"), true}, {nil, true}, {nil, false}, {bytes.Repeat([]byte{0, 1, 255}, 5463), false},
				} {
					n, err := dc.WriteDataChannel(m.data, m.text)
					if err != nil || n != len(m.data) {
						t.Fatalf("write returned %d: %v", n, err)
					}
					total += n
					checkDataChannelRead(t, dc, m.data, m.text)
				}
				h.command(t, dcCommand{Type: "send", dcConfig: cfg, Text: true})
				checkDataChannelRead(t, dc, nil, true)
				// OnOpen runs asynchronously and only fires for an ACK.
				var stats struct {
					Type                                                            string
					Stream                                                          uint16
					Opens, MessagesSent, MessagesReceived, BytesSent, BytesReceived int
				}
				for {
					if err := h.write.Encode(dcCommand{Type: "stats", dcConfig: cfg}); err != nil {
						t.Fatal(err)
					}
					if err := h.read.Decode(&stats); err != nil {
						t.Fatal(err)
					}
					if mode != "dial" || stats.Opens > 0 {
						break
					}
					time.Sleep(time.Millisecond)
				}
				if stats.Type != "stats" || stats.Stream != cfg.Stream || stats.MessagesSent != 5 || stats.MessagesReceived != 4 ||
					stats.BytesSent != total || stats.BytesReceived != total || stats.Opens > 1 || (stats.Opens == 1) != (mode == "dial") {
					t.Fatalf("bad per-channel counters %+v", stats)
				}
				if mode == "dial" {
					if err := h.write.Encode(dcCommand{Type: "shutdown"}); err != nil {
						t.Fatal(err)
					}
				} else if err := h.sctp.Shutdown(h.ctx); err != nil {
					t.Fatal(err)
				}
				h.finish(t, false, 0, 0)
			})
		}
	}
}

func TestStandaloneDataChannelReuse(t *testing.T) {
	cfg := dcConfig{Stream: 3, Priority: 256, Label: "first"}
	h := startDataChannel(t, "accept", dcCommand{}, true)
	ch := h.open(t, "accept", cfg)
	if _, err := ch.Write([]byte("before")); err != nil {
		t.Fatal(err)
	}
	checkDataChannelRead(t, ch, []byte("before"), false)
	side := dcConfig{Stream: 11, Label: "parallel", Negotiated: true}
	if err := h.write.Encode(dcCommand{Type: "dial", dcConfig: side}); err != nil {
		t.Fatal(err)
	}
	parallel := h.open(t, "negotiated", side)
	if err := ch.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := ch.Read(make([]byte, 128)); !errors.Is(err, io.EOF) {
		t.Fatalf("missing reciprocal reset: %v", err)
	}
	// The JSON control pipe can overtake the final SCTP RE-CONFIG reply.
	// Finish a round trip on the surviving channel before reusing the ID.
	if _, err := parallel.Write([]byte("still open")); err != nil {
		t.Fatal(err)
	}
	checkDataChannelRead(t, parallel, []byte("still open"), false)
	cfg.Label = "second"
	if err := h.write.Encode(dcCommand{Type: "dial", dcConfig: cfg}); err != nil {
		t.Fatal(err)
	}
	second := h.open(t, "dial", cfg)
	if _, err := second.Write([]byte("after")); err != nil {
		t.Fatal(err)
	}
	checkDataChannelRead(t, second, []byte("after"), false)

	// Drop a reliable message on the surviving channel to exercise SCTP
	// retransmission without touching DCEP.
	h.command(t, dcCommand{Type: "reset", dcConfig: cfg})
	if _, err := second.Read(make([]byte, 128)); !errors.Is(err, io.EOF) {
		t.Fatalf("missing Pion reset: %v", err)
	}
	h.command(t, dcCommand{Type: "send", dcConfig: side, Text: true, Data: []byte("recovered"), DropFirst: true})
	checkDataChannelRead(t, parallel, []byte("recovered"), true)
	if err := h.write.Encode(dcCommand{Type: "abort", Reason: "end of DataChannel test"}); err != nil {
		t.Fatal(err)
	}
	if _, err := parallel.Read(make([]byte, 128)); !errors.Is(err, sctp.ErrUserInitiatedAbort) {
		t.Fatalf("missing user abort: %v", err)
	}
	h.finish(t, true, 1, 2)
}

func TestStandaloneDataChannelRejectsMissingOpen(t *testing.T) {
	h := startDataChannel(t, "accept", dcCommand{}, false)
	s, err := h.sctp.OpenStream(1, sctp.PayloadTypeWebRTCBinary)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = s.Write([]byte("no DCEP")); err != nil {
		t.Fatal(err)
	}
	select {
	case <-h.ctx.Done():
		t.Fatal("Pion did not reject binary before DCEP")
	case err = <-h.stopped:
		if !errors.Is(err, datachannel.ErrInvalidPayloadProtocolIdentifier) {
			t.Fatalf("expected PPID error, got %v", err)
		}
	}
}

func TestStandaloneDataChannelDeadline(t *testing.T) {
	in, send := io.Pipe()
	defer send.Close()
	ctx, cancel := context.WithTimeout(t.Context(), 50*time.Millisecond)
	defer cancel()
	if err := runDataChannel(ctx, in, io.Discard, "dial", false); !errors.Is(err, context.DeadlineExceeded) {
		t.Fatalf("missing input deadline: %v", err)
	}
}

func TestStandaloneDataChannelRejectsInvalidInput(t *testing.T) {
	for _, tc := range []struct{ mode, input string }{
		{"unknown", ""}, {"accept", "{"}, {"dial", `{"port":0}`}, {"negotiated", `{"port":42,"stream":65535}`},
	} {
		ctx, cancel := context.WithTimeout(t.Context(), time.Second)
		err := runDataChannel(ctx, strings.NewReader(tc.input), io.Discard, tc.mode, false)
		cancel()
		if err == nil || errors.Is(err, context.DeadlineExceeded) {
			t.Fatalf("expected invalid setup with %q, got %v", tc.input, err)
		}
	}
}
