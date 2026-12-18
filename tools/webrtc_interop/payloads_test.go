package main

import (
	"bytes"
	"context"
	"encoding/hex"
	"encoding/json"
	"net"
	"os"
	"testing"
	"time"

	"github.com/pion/datachannel"
	"github.com/pion/logging"
	"github.com/pion/sctp"
)

// Compare the shared DCEP corpus to the pinned wire parser. Its fuzz entry
// point accepts opaque label bytes and defers channel type validation.
func TestDCEPWireVectors(t *testing.T) {
	source, err := os.ReadFile("../../packages/pam_punk_webrtc/test/fixtures/pion/dcep.json")
	if err != nil {
		t.Fatal(err)
	}
	var vectors []struct {
		Name string `json:"name"`
		Hex  string `json:"hex"`
		Wire bool   `json:"wire"`
	}
	if err := json.Unmarshal(source, &vectors); err != nil {
		t.Fatal(err)
	}
	if len(vectors) == 0 {
		t.Fatal("missing DCEP vectors")
	}
	for _, vector := range vectors {
		data, err := hex.DecodeString(vector.Hex)
		if err != nil {
			t.Fatal(err)
		}
		if got := datachannel.TryMarshalUnmarshal(data) == 1; got != vector.Wire {
			t.Errorf("%s: Pion wire acceptance %t, expected %t", vector.Name, got, vector.Wire)
		}
	}
}

// Observe Pion at the SCTP stream boundary, below webrtc.DataChannel.
// Both the upstream implementation and Dart must match these same vectors.
func TestDataChannelPayloads(t *testing.T) {
	source, err := os.ReadFile("../../packages/pam_punk_webrtc/test/fixtures/pion/messages.json")
	if err != nil {
		t.Fatal(err)
	}
	var vectors []struct {
		IsText  bool                           `json:"isText"`
		Data    []byte                         `json:"data"`
		PPID    sctp.PayloadProtocolIdentifier `json:"ppid"`
		Payload []byte                         `json:"payload"`
	}
	if err := json.Unmarshal(source, &vectors); err != nil {
		t.Fatal(err)
	}
	if len(vectors) == 0 {
		t.Fatal("missing payload vectors")
	}

	// A synchronous pipe preserves the small writes used by this fixture.
	left, right := net.Pipe()
	defer left.Close()
	defer right.Close()
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	stop := context.AfterFunc(ctx, func() {
		left.Close()
		right.Close()
	})
	defer stop()
	type result struct {
		association *sctp.Association
		err         error
	}
	logger := logging.NewDefaultLoggerFactory()
	connect := func(conn net.Conn) (*sctp.Association, error) {
		return sctp.ClientContext(ctx, sctp.WithNetConn(conn), sctp.WithLoggerFactory(logger))
	}
	ready := make(chan result, 1)
	go func() {
		assoc, err := connect(left)
		ready <- result{assoc, err}
	}()
	rx, err := connect(right)
	if err != nil {
		t.Fatal(err)
	}
	defer rx.Close()
	tx := <-ready
	if tx.err != nil {
		t.Fatal(tx.err)
	}
	defer tx.association.Close()

	channel, err := datachannel.Dial(tx.association, 0, &datachannel.Config{
		Label: "transfer", Negotiated: true, ChannelType: datachannel.ChannelTypeReliable,
		LoggerFactory: logger,
	})
	if err != nil {
		t.Fatal(err)
	}
	stream, err := rx.OpenStream(0, sctp.PayloadTypeWebRTCBinary)
	if err != nil {
		t.Fatal(err)
	}

	buffer := make([]byte, 1024)
	for i, v := range vectors {
		if _, err := channel.WriteDataChannel(v.Data, v.IsText); err != nil {
			t.Fatal(err)
		}
		n, id, err := stream.ReadSCTP(buffer)
		if err != nil {
			t.Fatal(err)
		}
		if id != v.PPID || !bytes.Equal(buffer[:n], v.Payload) {
			t.Fatalf("vector %d encoded to PPID %d, payload %x", i, id, buffer[:n])
		}
		if _, err := stream.WriteSCTP(v.Payload, v.PPID); err != nil {
			t.Fatal(err)
		}
		n, text, err := channel.ReadDataChannel(buffer)
		if err != nil {
			t.Fatal(err)
		}
		if text != v.IsText || !bytes.Equal(buffer[:n], v.Data) {
			t.Fatalf("vector %d decoded to text=%t, data %x", i, text, buffer[:n])
		}
	}
}
