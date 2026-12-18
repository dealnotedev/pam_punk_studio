package main

import (
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"

	"github.com/coder/websocket"
	"github.com/coder/websocket/wsjson"
	"github.com/pion/ice/v4"
	"github.com/pion/logging"
	"github.com/pion/webrtc/v4"
)

type phoneSignal struct {
	Type      string             `json:"type"`
	Ticket    string             `json:"ticket"`
	ExpiresIn int                `json:"expiresIn"`
	SDP       string             `json:"sdp"`
	Servers   []webrtc.ICEServer `json:"iceServers"`
	Code      string             `json:"code"`
}

func readPhoneSignal(ctx context.Context, conn *websocket.Conn, want string) (phoneSignal, error) {
	var m phoneSignal
	kind, data, err := conn.Read(ctx)
	if ctx.Err() == context.Canceled {
		return m, errors.New("pairing cancelled")
	}
	if ctx.Err() == context.DeadlineExceeded && want == "offer" {
		return m, errors.New("invitation expired")
	}
	if err != nil || kind != websocket.MessageText || json.Unmarshal(data, &m) != nil {
		return m, fmt.Errorf("signaling interrupted while waiting for %s", want)
	}
	switch {
	case m.Type == "error" && m.Code == "expired":
		return m, errors.New("invitation expired")
	case m.Type == "cancel":
		return m, errors.New("pairing cancelled")
	case m.Type != want:
		return m, fmt.Errorf("expected %s from signaling", want)
	}
	return m, nil
}

func runPhone(parent context.Context, path, origin string, invitationJSON bool, out, status io.Writer) (result, error) {
	u, err := url.Parse(origin)
	if err != nil || u.Hostname() == "" || origin != u.Scheme+"://"+u.Host || u.User != nil ||
		(u.Scheme != "https" && !(u.Scheme == "http" && u.Hostname() == "127.0.0.1")) {
		return result{}, errors.New("expected a trusted HTTPS origin, or HTTP on 127.0.0.1")
	}
	file, err := os.Open(path)
	if err != nil {
		return result{}, errors.New("could not open input")
	}
	defer file.Close()
	info, err := file.Stat()
	if err != nil || !info.Mode().IsRegular() || info.Size() < 1 || info.Size() > maxBytes {
		return result{}, errors.New("expected a regular test file of 1 byte to 48 MiB")
	}
	ctx, cancel := context.WithCancelCause(parent)
	defer cancel(nil)
	p, err := pairPhone(ctx, cancel, origin, invitationJSON, out, status)
	if err != nil {
		return result{}, err
	}
	defer p.pc.Close()
	started := time.Now()
	report, err := sendPhoneFile(ctx, p, file, info)
	if err != nil {
		_ = p.dc.SendText(`{"type":"cancel","code":"cancelled"}`)
	} else {
		fmt.Fprintf(status, "Verified receipt in %s.\n", time.Since(started).Round(time.Millisecond))
	}
	return report, err
}

func pairPhone(ctx context.Context, cancel context.CancelCauseFunc, origin string, invitationJSON bool, out, status io.Writer) (*peer, error) {
	var display *qrDisplay
	if !invitationJSON {
		var err error
		display, err = newQRDisplay(status)
		if err != nil {
			return nil, err
		}
		defer display.server.Close()
		select {
		case <-display.start:
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
	client := &http.Client{CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	setup, stop := context.WithTimeout(ctx, 10*time.Second)
	defer stop()
	conn, _, err := websocket.Dial(setup, "ws"+origin[4:]+"/v1/transfers/connect", &websocket.DialOptions{HTTPClient: client})
	if err != nil {
		return nil, errors.New("could not connect to signaling")
	}
	defer conn.CloseNow()
	conn.SetReadLimit(32 << 10)
	if wsjson.Write(setup, conn, control{Type: "create", Version: 1}) != nil {
		return nil, errors.New("could not create invitation")
	}
	created, err := readPhoneSignal(setup, conn, "created")
	if err != nil {
		return nil, err
	}
	raw, err := base64.RawURLEncoding.Strict().DecodeString(created.Ticket)
	if err != nil || len(raw) != 32 || len(created.Ticket) != 43 || created.ExpiresIn < 1 || created.ExpiresIn > 120 {
		return nil, errors.New("invalid invitation")
	}
	wait, expire := context.WithTimeout(ctx, time.Duration(created.ExpiresIn)*time.Second)
	defer expire()
	invitation := origin + "/receive/#" + created.Ticket
	if invitationJSON {
		if json.NewEncoder(out).Encode(map[string]any{"type": "invitation", "url": invitation, "expiresIn": created.ExpiresIn}) != nil {
			return nil, errors.New("could not write private invitation")
		}
	} else {
		deadline, _ := wait.Deadline()
		if err := display.show(invitation, deadline); err != nil {
			return nil, err
		}
	}
	offer, err := readPhoneSignal(wait, conn, "offer")
	if display != nil {
		display.server.Close()
	}
	if err != nil {
		return nil, err
	}
	claimed := time.Now()
	fmt.Fprintln(status, "Invitation claimed. Connecting.")
	negotiating, finish := context.WithTimeout(ctx, 30*time.Second)
	defer finish()
	logs := logging.NewDefaultLoggerFactory()
	logs.Writer = io.Discard
	settings := webrtc.SettingEngine{LoggerFactory: logs}
	settings.SetIncludeLoopbackCandidate(strings.HasPrefix(origin, "http://"))
	settings.SetICEMulticastDNSMode(ice.MulticastDNSModeQueryOnly)
	settings.SetSCTPMaxMessageSize(chunkBytes)
	p, err := openPeer(ctx, cancel, "sender", "", settings, offer.Servers)
	if err != nil {
		return nil, errors.New("could not initialize WebRTC")
	}
	paired := false
	defer func() {
		if !paired {
			p.pc.Close()
		}
	}()
	if p.pc.SetRemoteDescription(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: offer.SDP}) != nil {
		return nil, errors.New("invalid browser offer")
	}
	answer, err := p.pc.CreateAnswer(nil)
	if err != nil {
		return nil, errors.New("could not create answer")
	}
	local, err := gather(negotiating, p, answer)
	if err != nil || wsjson.Write(negotiating, conn, local) != nil {
		return nil, errors.New("could not send complete answer")
	}
	if _, err = readPhoneSignal(negotiating, conn, "paired"); err != nil {
		return nil, err
	}
	conn.Close(websocket.StatusNormalClosure, "")
	select {
	case <-p.opened:
		paired = true
	case <-ctx.Done():
		return nil, errors.New("connection interrupted")
	case <-time.After(30 * time.Second):
		return nil, errors.New("data channel timed out")
	}
	fmt.Fprintf(status, "Data channel ready in %s. Sending clip.\n", time.Since(claimed).Round(time.Millisecond))
	if pair, err := p.pc.SCTP().Transport().ICETransport().GetSelectedCandidatePair(); err == nil &&
		pair != nil && pair.Local != nil && pair.Remote != nil {
		fmt.Fprintf(status, "ICE: %s, sender %s, receiver %s.\n", pair.Local.Protocol, pair.Local.Typ, pair.Remote.Typ)
	}
	return p, nil
}

func expectPhone(ctx context.Context, p *peer, want control) error {
	timeout := 30 * time.Second
	if want.Type == "received" {
		timeout = 15 * time.Second
	}
	wait, stop := context.WithTimeout(ctx, timeout)
	defer stop()
	msg, err := readMessage(wait, p)
	if err != nil {
		// The browser closes immediately after sending the final receipt.
		// If both events are ready, always inspect the queued message first.
		select {
		case msg = <-p.incoming:
		default:
			return fmt.Errorf("could not confirm %s", want.Type)
		}
	}
	var got control
	if !msg.IsString || len(msg.Data) > 1024 || json.Unmarshal(msg.Data, &got) != nil || got != want {
		if got.Type == "cancel" {
			return errors.New("phone cancelled the transfer")
		}
		return fmt.Errorf("invalid %s response", want.Type)
	}
	return nil
}

func sendPhoneFile(ctx context.Context, p *peer, file *os.File, info os.FileInfo) (result, error) {
	stable := func() bool {
		now, err := os.Stat(file.Name())
		return err == nil && os.SameFile(now, info) && now.Size() == info.Size() && now.ModTime().Equal(info.ModTime())
	}
	if !stable() {
		return result{}, errors.New("input changed before transfer")
	}
	size := int(info.Size())
	chunk := min(chunkBytes, int(p.pc.SCTP().GetCapabilities().MaxMessageSize))
	if chunk < 1 {
		return result{}, errors.New("no outbound message capacity")
	}
	begin, _ := json.Marshal(control{
		Type: "begin", Version: 1, Bytes: size, MIME: "video/mp4", ChunkSize: chunk,
		FileName: info.Name(),
	})
	if p.dc.SendText(string(begin)) != nil {
		return result{}, errors.New("could not start file transfer")
	}
	if err := expectPhone(ctx, p, control{Type: "ready"}); err != nil {
		return result{}, err
	}
	var report result
	buf, hash := make([]byte, chunk), sha256.New()
	next := windowBytes
	for report.Bytes < size {
		if ctx.Err() != nil {
			return result{}, errors.New("transfer interrupted")
		}
		part := buf[:min(chunk, size-report.Bytes)]
		if _, err := io.ReadFull(file, part); err != nil {
			return result{}, errors.New("could not read input")
		}
		hash.Write(part)
		if p.dc.Send(part) != nil {
			return result{}, errors.New("could not send file data")
		}
		report.Bytes += len(part)
		report.Chunks++
		if report.Bytes >= next || report.Bytes == size {
			if err := expectPhone(ctx, p, control{Type: "progress", Bytes: report.Bytes}); err != nil {
				return result{}, err
			}
			next += windowBytes
		}
	}
	if !stable() {
		return result{}, errors.New("input changed during transfer")
	}
	report.SHA256 = hex.EncodeToString(hash.Sum(nil))
	end, _ := json.Marshal(control{Type: "end", Bytes: size, SHA256: report.SHA256})
	if p.dc.SendText(string(end)) != nil {
		return result{}, errors.New("could not send file digest")
	}
	if err := expectPhone(ctx, p, control{Type: "received", Bytes: size, SHA256: report.SHA256}); err != nil {
		return result{}, err
	}
	return report, nil
}
