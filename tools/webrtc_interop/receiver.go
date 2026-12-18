package main

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"

	"github.com/pion/ice/v4"
	"github.com/pion/webrtc/v4"
)

// The child process receives no file name, content or expected hash on stdin.
// The sender finishes SCTP shutdown after receiving the verified receipt.
// Wait for confirmation over the independent control pipe.
func runReceiver(parent context.Context, in io.Reader, out io.Writer, address net.IP, tcp bool) (result, error) {
	return runReceiverMode(parent, in, out, address, tcp, "")
}

func runReceiverMode(parent context.Context, in io.Reader, out io.Writer, address net.IP, tcp bool, mode string) (result, error) {
	ctx, cancel := context.WithCancelCause(parent)
	defer cancel(nil)
	var mux ice.TCPMux
	if tcp {
		var err error
		mux, err = newTCPMux(address)
		if err != nil {
			return result{}, err
		}
		defer mux.Close()
	}
	p, err := newPeerMode(ctx, cancel, "receiver", address, mux, mode)
	if err != nil {
		return result{}, err
	}
	defer p.pc.Close()
	offer, err := p.pc.CreateOffer(nil)
	if err != nil {
		return result{}, err
	}
	local, err := gather(ctx, p, offer)
	if err != nil {
		return result{}, err
	}
	if err := json.NewEncoder(out).Encode(local); err != nil {
		return result{}, err
	}

	// DataChannel closure still interrupts waitOpen and receiveFile. Once the
	// receipt is sent, the sender may finish SCTP before writing "done".
	// The parent deadline continues to bound both signaling reads.
	readSignal := signalReader(parent, in)
	var answer webrtc.SessionDescription
	if err := readSignal(&answer); err != nil {
		return result{}, err
	}
	if answer.Type != webrtc.SDPTypeAnswer || answer.SDP == "" {
		return result{}, errors.New("expected a complete SDP answer")
	}
	if err := p.pc.SetRemoteDescription(answer); err != nil {
		return result{}, err
	}
	if err := p.waitOpen(ctx); err != nil {
		return result{}, fmt.Errorf("open Pion receiver: %w", err)
	}
	if mode != "" {
		id := uint16(0)
		if mode == "dart" {
			id = 1
		}
		if p.dc.Negotiated() || !p.dc.Ordered() || p.dc.ID() == nil || *p.dc.ID() != id ||
			p.dc.Label() != "transfer" || p.dc.Protocol() != "pam-punk/1" ||
			p.dc.MaxRetransmits() != nil || p.dc.MaxPacketLifeTime() != nil {
			return result{}, errors.New("unexpected DCEP transfer channel")
		}
	}
	report, err := receiveFile(ctx, p)
	if err != nil {
		return result{}, err
	}
	if err := readDone(readSignal); err != nil {
		return result{}, err
	}
	report.ICE = p.selected
	report.DCEP = mode
	return report, nil
}

func signalReader(ctx context.Context, in io.Reader) func(any) error {
	return signalReaderN(ctx, in, 2)
}

// A stalled pipe must not defeat the process deadline. Each exchange
// reads two lines, a description and a receipt confirmation.
func signalReaderN(ctx context.Context, in io.Reader, count int) func(any) error {
	lines := make(chan string, count)
	go func() {
		defer close(lines)
		scanner := bufio.NewScanner(in)
		for range count {
			if !scanner.Scan() {
				return
			}
			lines <- scanner.Text()
		}
	}()
	return func(v any) error {
		select {
		case <-ctx.Done():
			return context.Cause(ctx)
		case line, ok := <-lines:
			if !ok {
				return errors.New("expected a signaling line")
			}
			return json.Unmarshal([]byte(line), v)
		}
	}
}

func readDone(readSignal func(any) error) error {
	var done control
	if err := readSignal(&done); err != nil {
		return err
	}
	if done != (control{Type: "done"}) {
		return errors.New("expected receipt confirmation")
	}
	return nil
}

func receiveFile(ctx context.Context, p *peer) (result, error) {
	send := func(c control) error {
		data, err := json.Marshal(c)
		if err != nil {
			return err
		}
		return p.dc.SendText(string(data))
	}
	read := func() (control, error) {
		msg, err := readMessage(ctx, p)
		if err != nil {
			return control{}, err
		}
		var c control
		if !msg.IsString || len(msg.Data) > 1024 || json.Unmarshal(msg.Data, &c) != nil {
			return control{}, errors.New("expected control message")
		}
		return c, nil
	}
	begin, err := read()
	if err != nil {
		return result{}, err
	}
	size := begin.Bytes
	if size < 1 || size > maxBytes || begin != (control{
		Type: "begin", Version: 1, Bytes: size, MIME: "video/mp4", ChunkSize: chunkBytes,
	}) {
		return result{}, errors.New("invalid begin message")
	}
	if err := send(control{Type: "ready"}); err != nil {
		return result{}, err
	}
	h := sha256.New()
	var report result
	for report.Bytes < size {
		msg, err := readMessage(ctx, p)
		if err != nil {
			return result{}, err
		}
		if msg.IsString || len(msg.Data) != min(chunkBytes, size-report.Bytes) {
			return result{}, errors.New("unexpected binary message type or size")
		}
		h.Write(msg.Data)
		report.Bytes += len(msg.Data)
		report.Chunks++
		if report.Bytes%windowBytes == 0 || report.Bytes == size {
			if err := send(control{Type: "progress", Bytes: report.Bytes}); err != nil {
				return result{}, err
			}
		}
	}
	report.SHA256 = hex.EncodeToString(h.Sum(nil))
	end, err := read()
	if err != nil {
		return result{}, err
	}
	if end != (control{Type: "end", Bytes: report.Bytes, SHA256: report.SHA256}) {
		return result{}, errors.New("receiver integrity check failed")
	}
	return report, send(control{Type: "received", Bytes: report.Bytes, SHA256: report.SHA256})
}
