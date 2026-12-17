package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	"github.com/pion/webrtc/v4"
)

func TestReceiverRejectsInvalidSignaling(t *testing.T) {
	for _, input := range []string{"", "not json\n", "{\"type\":\"offer\",\"sdp\":\"x\"}\n"} {
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		var output bytes.Buffer
		_, err := runReceiver(ctx, strings.NewReader(input), &output, net.IPv4(127, 0, 0, 1), false)
		cancel()
		if err == nil {
			t.Fatal("invalid signaling was accepted")
		}
		var offer webrtc.SessionDescription
		if err := json.Unmarshal(output.Bytes(), &offer); err != nil ||
			offer.Type != webrtc.SDPTypeOffer || !strings.Contains(offer.SDP, "127.0.0.1") {
			t.Fatalf("expected a single loopback offer, got %q", output.Bytes())
		}
	}
}

func TestReceiverPassiveTCP(t *testing.T) {
	ip := net.IPv4(127, 0, 0, 1)
	deadline, stop := context.WithTimeout(t.Context(), 8*time.Second)
	defer stop()
	ctx, cancel := context.WithCancelCause(deadline)
	defer cancel(nil)
	makePeer := func(role string) *peer {
		t.Helper()
		mux, err := newTCPMux(ip)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { mux.Close() })
		p, err := newPeer(ctx, cancel, role, ip, mux)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { p.pc.Close() })
		return p
	}
	sender, receiver := makePeer("sender"), makePeer("receiver")
	offer, _, err := connect(ctx, sender, receiver)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(offer, "tcptype passive") || strings.Contains(offer, "tcptype active") ||
		receiver.selected.Protocol != "tcp" || sender.selected.Protocol != "tcp" {
		t.Fatal("expected a passive TCP offer and two selected TCP pairs")
	}
	if _, err := transfer(ctx, sender, receiver, new(sequence), 32769, chunkBytes, nil); err != nil {
		t.Fatal(err)
	}
}

func TestReceiverRejectsInvalidBegin(t *testing.T) {
	for _, input := range []string{
		"{}",
		`{"type":"begin","version":1,"bytes":50331649,"mime":"video/mp4","chunkSize":16384}`,
		`{"type":"begin","version":1,"bytes":1,"mime":"video/mp4","chunkSize":0}`,
	} {
		p := &peer{incoming: make(chan webrtc.DataChannelMessage, 1)}
		p.incoming <- webrtc.DataChannelMessage{IsString: true, Data: []byte(input)}
		if _, err := receiveFile(t.Context(), p); err == nil {
			t.Fatal("invalid transfer metadata was accepted")
		}
	}
}

func TestReceiverHonorsCancellationWhileWaitingForAnswer(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	input, writer := io.Pipe()
	defer writer.Close()
	defer input.Close()
	output, offer := io.Pipe()
	defer output.Close()
	defer offer.Close()
	result := make(chan error, 1)
	go func() {
		_, err := runReceiver(ctx, input, offer, net.IPv4(127, 0, 0, 1), false)
		result <- err
		offer.Close()
	}()
	var description webrtc.SessionDescription
	if err := json.NewDecoder(output).Decode(&description); err != nil {
		t.Fatal(err)
	}
	cancel()
	select {
	case err := <-result:
		if err != context.Canceled {
			t.Fatalf("expected cancellation, got %v", err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("receiver waited for input after cancellation")
	}
}
