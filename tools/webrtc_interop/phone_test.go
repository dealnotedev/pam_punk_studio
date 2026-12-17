package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"image/png"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"github.com/pion/webrtc/v4"
)

// The fake service carries only signaling. The receiver runs a real second
// Pion peer and the same file protocol used by the Dart interoperability tests.
func TestPhoneSender(t *testing.T) {
	ctx, stop := context.WithTimeout(t.Context(), 15*time.Second)
	defer stop()
	file := filepath.Join(t.TempDir(), "test.mp4")
	payload := bytes.Repeat([]byte{8, 5, 9, 2}, windowBytes/4+1)
	if err := os.WriteFile(file, payload, 0600); err != nil {
		t.Fatal(err)
	}
	digest := sha256.Sum256(payload)
	ticket := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	done := make(chan error, 1)
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/transfers/connect" || r.Header.Get("Origin") != "" {
			t.Error("unexpected signaling endpoint or browser Origin")
			return
		}
		conn, err := websocket.Accept(w, r, nil)
		if err != nil {
			t.Error(err)
			return
		}
		defer conn.CloseNow()
		var create control
		if wsjson.Read(ctx, conn, &create) != nil || create != (control{Type: "create", Version: 1}) {
			t.Error("expected create")
			return
		}
		if err = wsjson.Write(ctx, conn, map[string]any{"type": "created", "ticket": ticket, "expiresIn": 120}); err != nil {
			t.Error("could not send invitation")
			return
		}
		done <- receivePhoneTest(ctx, conn)
	}))
	defer server.Close()
	var out, status bytes.Buffer
	got, err := runPhone(ctx, file, server.URL, true, &out, &status)
	if err != nil {
		t.Fatal(err)
	}
	if err = <-done; err != nil {
		t.Fatal(err)
	}
	var invitation struct{ Type, URL string }
	if json.Unmarshal(out.Bytes(), &invitation) != nil || invitation.Type != "invitation" || invitation.URL != server.URL+"/receive/#"+ticket {
		t.Fatal("invalid private invitation JSON")
	}
	if got.Bytes != len(payload) || got.Chunks != 65 || got.SHA256 != hex.EncodeToString(digest[:]) {
		t.Fatal("wrong receipt for the final short block")
	}
	log := status.String()
	if !strings.Contains(log, "Data channel ready in ") || !strings.Contains(log, "Verified receipt in ") ||
		!strings.Contains(log, "ICE: ") || strings.Contains(log, ticket) || strings.Contains(log, "127.0.0.1") {
		t.Fatal("expected timings and ICE types without an invitation or peer address")
	}
}

func receivePhoneTest(parent context.Context, conn *websocket.Conn) error {
	ctx, cancel := context.WithCancelCause(parent)
	defer cancel(nil)
	receiver, err := newPeer(ctx, cancel, "receiver", net.IPv4(127, 0, 0, 1), nil)
	if err != nil {
		return err
	}
	defer receiver.pc.Close()
	offer, err := receiver.pc.CreateOffer(nil)
	if err != nil {
		return err
	}
	local, err := gather(ctx, receiver, offer)
	if err != nil || wsjson.Write(ctx, conn, local) != nil {
		return errors.New("could not signal offer")
	}
	var answer webrtc.SessionDescription
	if wsjson.Read(ctx, conn, &answer) != nil || answer.Type != webrtc.SDPTypeAnswer || !strings.Contains(answer.SDP, "a=setup:passive") {
		return errors.New("expected a passive DTLS answer")
	}
	if receiver.pc.SetRemoteDescription(answer) != nil || wsjson.Write(ctx, conn, control{Type: "paired"}) != nil {
		return errors.New("pairing failed")
	}
	conn.Close(websocket.StatusNormalClosure, "")
	if err = receiver.waitOpen(ctx); err != nil {
		return err
	}
	_, err = receiveFile(ctx, receiver)
	if err == nil {
		<-ctx.Done()
	}
	return err
}

func TestPhoneQRExpiresWithoutRevealingTicket(t *testing.T) {
	ctx, stop := context.WithTimeout(t.Context(), 5*time.Second)
	defer stop()
	ticket := base64.RawURLEncoding.EncodeToString(make([]byte, 32))
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		conn, err := websocket.Accept(w, r, nil)
		if err != nil {
			t.Error(err)
			return
		}
		defer conn.CloseNow()
		var create control
		if wsjson.Read(ctx, conn, &create) != nil || wsjson.Write(ctx, conn,
			map[string]any{"type": "created", "ticket": ticket, "expiresIn": 1}) != nil {
			t.Error("could not issue test ticket")
			return
		}
		conn.Read(ctx)
	}))
	defer server.Close()
	var out bytes.Buffer
	reader, writer := io.Pipe()
	defer reader.Close()
	done := make(chan error, 1)
	go func() {
		_, err := runPhone(ctx, "../../docs/images/studio-demo.mp4", server.URL, false, &out, writer)
		writer.Close()
		done <- err
	}()
	line := make([]byte, 1024)
	n, err := reader.Read(line)
	if err != nil {
		t.Fatal("expected a QR page")
	}
	local := strings.Fields(string(line[:n]))[1]
	req, _ := http.NewRequest(http.MethodPost, local+"start", nil)
	req.Header.Set("X-Show-QR", "1")
	response, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode != http.StatusNoContent {
		t.Fatal("expected local button to start pairing")
	}
	rest, _ := io.ReadAll(reader)
	err = <-done
	if err == nil || !strings.Contains(err.Error(), "expired") || out.Len() != 0 ||
		strings.Contains(string(line[:n])+string(rest)+err.Error(), ticket) {
		t.Fatal("expected a private invitation to expire")
	}
	if response, err := http.Get(local); err == nil {
		response.Body.Close()
		t.Fatal("the QR page was left open after expiry")
	}
}

func TestPhoneQRServedOnlyOnLoopback(t *testing.T) {
	var status bytes.Buffer
	display, err := newQRDisplay(&status)
	if err != nil {
		t.Fatal(err)
	}
	defer display.server.Close()
	page := strings.Fields(status.String())[1]
	for path, want := range map[string]int{"": 200, "code.png": 404, "waiting": 202, "start": 404} {
		resp, err := http.Get(page + path)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		if resp.StatusCode != want {
			t.Fatalf("unexpected status for %s before start", path)
		}
	}
	post, err := http.Post(page+"start", "text/plain", nil)
	if err != nil {
		t.Fatal(err)
	}
	post.Body.Close()
	select {
	case <-display.start:
		t.Fatal("a navigation or form submission started pairing")
	default:
	}
	if err := display.show("https://example.invalid/receive/#test", time.Now().Add(2*time.Minute)); err != nil {
		t.Fatal(err)
	}
	waiting, err := http.Get(page + "waiting")
	if err != nil {
		t.Fatal(err)
	}
	waiting.Body.Close()
	seconds, err := strconv.Atoi(waiting.Header.Get("X-Seconds-Left"))
	if waiting.StatusCode != 204 || err != nil || seconds < 118 || seconds > 120 {
		t.Fatal("expected a two-minute countdown")
	}
	addr := page + "code.png"
	if !strings.HasPrefix(addr, "http://127.0.0.1:") {
		t.Fatal("expected loopback page")
	}
	response, err := http.Get(addr)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if _, err = png.Decode(response.Body); err != nil || response.Header.Get("Cache-Control") != "no-store" {
		t.Fatal("expected a non-cacheable PNG")
	}
	req, _ := http.NewRequest(http.MethodGet, addr, nil)
	req.Header.Set("Sec-Fetch-Site", "cross-site")
	response, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusForbidden {
		t.Fatal("cross-site QR access was accepted")
	}
}

func TestPhoneRejectsInvalidReceipts(t *testing.T) {
	for _, text := range []string{
		`{"type":"cancel","code":"cancelled"}`,
		`{"type":"received","bytes":36,"sha256":"wrong"}`,
		`{"type":"progress","bytes":36}`,
	} {
		p := &peer{incoming: make(chan webrtc.DataChannelMessage, 1)}
		p.incoming <- webrtc.DataChannelMessage{IsString: true, Data: []byte(text)}
		if expectPhone(t.Context(), p, control{Type: "received", Bytes: 36, SHA256: "expected"}) == nil {
			t.Fatal("invalid receipt accepted")
		}
	}
}
