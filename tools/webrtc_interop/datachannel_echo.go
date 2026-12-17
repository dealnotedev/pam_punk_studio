package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"sync/atomic"

	"github.com/pion/datachannel"
	"github.com/pion/logging"
	"github.com/pion/sctp"
)

// Keep this peer below pion/webrtc. Both DCEP parsing and payload framing
// belong to the pinned datachannel package. JSON carries control and counters.
type dcConfig struct {
	Stream               uint16                  `json:"stream"`
	ChannelType          datachannel.ChannelType `json:"channelType"`
	Priority             uint16                  `json:"priority"`
	ReliabilityParameter uint32                  `json:"reliabilityParameter"`
	Label                string                  `json:"label"`
	Protocol             string                  `json:"protocol"`
	Negotiated           bool                    `json:"negotiated"`
}

type dcCommand struct {
	dcConfig
	Type      string `json:"type"`
	Port      int    `json:"port"`
	Data      []byte `json:"data"`
	Text      bool   `json:"text"`
	Reason    string `json:"reason"`
	DropFirst bool   `json:"dropFirst"`
}

type dcChannel struct {
	*datachannel.DataChannel
	opens, lowEvents atomic.Uint32
	eof              atomic.Bool
	closing          bool
}

type dcEvent struct {
	accepted *datachannel.DataChannel
	channel  *dcChannel
	payload  []byte
	text     bool
	err      error
}

type dcPeer struct {
	ctx    context.Context
	socket *sctpSocket
	assoc  *sctp.Association
	output *json.Encoder
	active map[uint16]*dcChannel
	events chan dcEvent
	resets int
}

func runDataChannel(parent context.Context, in io.Reader, out io.Writer, mode string, interleaving bool) error {
	if mode != "accept" && mode != "dial" && mode != "negotiated" {
		return errors.New("expected -datachannel accept, dial or negotiated")
	}
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	ip := net.IPv4(127, 0, 0, 1)
	udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
	if err != nil {
		return err
	}
	defer udp.Close()
	stop := context.AfterFunc(ctx, func() { _ = udp.Close() })
	defer stop()

	output := json.NewEncoder(out)
	port := udp.LocalAddr().(*net.UDPAddr).Port
	if err = output.Encode(map[string]any{"type": "ready", "port": port}); err != nil {
		return err
	}
	input := sctpCommands(ctx, in)
	var hello dcCommand
	select {
	case <-ctx.Done():
		return ctx.Err()
	case line := <-input:
		if line.err != nil {
			return line.err
		}
		if err := json.Unmarshal(line.line, &hello); err != nil {
			return err
		}
	}
	if hello.Port < 1 || hello.Port > 65535 || hello.Port == port || hello.Stream == 65535 {
		return errors.New("expected a distinct peer port and valid stream ID")
	}
	sock := &sctpSocket{UDPConn: udp, peer: &net.UDPAddr{IP: ip, Port: hello.Port}}
	opts := sctpEchoOptions{role: "server", mtu: 1152, interleaving: interleaving}
	assoc, err := opts.connect(ctx, sock, nil, nil)
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if err != nil {
		return err
	}
	defer assoc.Close()
	meta, ok := assoc.Metadata()
	if !ok {
		return errors.New("missing SCTP metadata")
	}
	if err = output.Encode(map[string]any{"type": "connected", "interleaving": meta.MessageInterleavingEnabled}); err != nil {
		return err
	}
	peer := dcPeer{
		ctx: ctx, socket: sock, assoc: assoc, output: output,
		active: make(map[uint16]*dcChannel), events: make(chan dcEvent),
	}
	if hello.DropFirst {
		sock.dropStream.Store(uint32(hello.Stream) + 1)
	}
	if mode != "accept" {
		hello.Negotiated = mode == "negotiated"
		if err = peer.dial(hello.dcConfig); err != nil {
			return err
		}
	}
	if err = peer.run(input); err != nil {
		return err
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	aborted := sock.abortSent.Load()
	shutdown := sock.shutdown.Load() && sock.shutdownAck.Load() && sock.complete.Load()
	if !aborted && !shutdown {
		return errors.New("DataChannel transport closed without SCTP shutdown or abort")
	}
	return output.Encode(map[string]any{
		"type": "closed", "shutdown": shutdown, "aborted": aborted,
		"dropped": sock.dropped.Load(), "resets": peer.resets,
		"forwardTsnSent": sock.forwardTSNSent.Load(), "iForwardTsnSent": sock.iForwardTSNSent.Load(),
	})
}

func (p *dcPeer) dial(c dcConfig) error {
	if prior := p.active[c.Stream]; prior != nil && !prior.eof.Load() {
		return errors.New("DataChannel ID still in use")
	}
	if c.Stream == 65535 || (c.ChannelType&0x7f) > 2 {
		return errors.New("invalid DataChannel stream or channel type")
	}
	dc, err := datachannel.Dial(p.assoc, c.Stream, &datachannel.Config{
		ChannelType: c.ChannelType, Priority: c.Priority, ReliabilityParameter: c.ReliabilityParameter,
		Label: c.Label, Protocol: c.Protocol, Negotiated: c.Negotiated,
		LoggerFactory: logging.NewDefaultLoggerFactory(),
	})
	if err != nil {
		return err
	}
	return p.watch(dc)
}

func (p *dcPeer) notify(event dcEvent) bool {
	select {
	case <-p.ctx.Done():
		return false
	case p.events <- event:
		return true
	}
}

func (p *dcPeer) accept() {
	for {
		dc, err := datachannel.Accept(p.assoc, &datachannel.Config{LoggerFactory: logging.NewDefaultLoggerFactory()})
		if !p.notify(dcEvent{accepted: dc, err: err}) || err != nil {
			return
		}
	}
}

// Reading drives Pion’s DCEP ACK handler. Attach observers before the
// first read even when the peer has already sent an ACK.
func (p *dcPeer) watch(dc *datachannel.DataChannel) error {
	if len(p.active) >= sctpReaderLimit {
		return errors.New("too many simultaneous DataChannels")
	}
	ch := &dcChannel{DataChannel: dc}
	dc.OnOpen(func() { ch.opens.Add(1) })
	dc.SetBufferedAmountLowThreshold(0)
	dc.OnBufferedAmountLow(func() { ch.lowEvents.Add(1) })
	id := dc.StreamIdentifier()
	p.active[id] = ch
	go func() {
		buf := make([]byte, sctpMessageLimit)
		for {
			n, text, err := dc.ReadDataChannel(buf)
			event := dcEvent{channel: ch, text: text, err: err}
			if err == nil {
				event.payload = append([]byte(nil), buf[:n]...)
			} else {
				ch.eof.Store(true)
			}
			if !p.notify(event) || err != nil {
				return
			}
		}
	}()
	return p.output.Encode(struct {
		Type string `json:"type"`
		dcConfig
	}{"channel", dcConfig{
		Stream: id, ChannelType: dc.ChannelType, Priority: dc.Priority,
		ReliabilityParameter: dc.ReliabilityParameter, Label: dc.Label,
		Protocol: dc.Protocol, Negotiated: dc.Negotiated,
	}})
}

func (p *dcPeer) handle(ev dcEvent) error {
	if ev.accepted != nil {
		return p.watch(ev.accepted)
	}
	ch := ev.channel
	if ev.err != nil {
		if p.active[ch.StreamIdentifier()] == ch {
			delete(p.active, ch.StreamIdentifier())
		}
		// ReadDataChannel reciprocates stream resets before returning EOF.
		// During transport shutdown that reset can be refused by SCTP.
		if errors.Is(ev.err, io.EOF) {
			if !p.socket.shutdown.Load() {
				p.resets++
			}
			return nil
		}
		if p.socket.shutdown.Load() && (errors.Is(ev.err, sctp.ErrResetPacketInStateNotExist) || errors.Is(ev.err, net.ErrClosed)) {
			return nil
		}
		return ev.err
	}
	if ch.closing {
		return nil
	}
	_, err := ch.WriteDataChannel(ev.payload, ev.text)
	return err
}

func (p *dcPeer) command(c dcCommand) error {
	if c.Type == "dial" {
		return p.dial(c.dcConfig)
	}
	ch := p.active[c.Stream]
	if ch == nil {
		return errors.New("unknown DataChannel stream")
	}
	switch c.Type {
	case "stats":
		return p.output.Encode(map[string]any{
			"type": "stats", "stream": c.Stream, "opens": ch.opens.Load(), "resets": p.resets,
			"messagesSent": ch.MessagesSent(), "bytesSent": ch.BytesSent(),
			"messagesReceived": ch.MessagesReceived(), "bytesReceived": ch.BytesReceived(),
			"bufferedAmount": ch.BufferedAmount(), "bufferedAmountLowThreshold": ch.BufferedAmountLowThreshold(),
			"bufferedAmountLowEvents": ch.lowEvents.Load(),
		})
	case "send":
		if len(c.Data) > sctpMessageLimit || ch.closing {
			return errors.New("invalid DataChannel send")
		}
		if c.DropFirst && !p.socket.dropStream.CompareAndSwap(0, uint32(c.Stream)+1) {
			return errors.New("another SCTP drop is pending")
		}
		if _, err := ch.WriteDataChannel(c.Data, c.Text); err != nil {
			return err
		}
	case "reset":
		if err := ch.Close(); err != nil {
			return err
		}
		ch.closing = true
	default:
		return fmt.Errorf("unknown DataChannel command %q", c.Type)
	}
	return p.output.Encode(map[string]any{"type": c.Type, "stream": c.Stream})
}

func (p *dcPeer) run(input <-chan sctpInput) error {
	go p.accept()
	accepting := true
	for accepting || len(p.active) > 0 {
		select {
		case <-p.ctx.Done():
			return p.ctx.Err()
		case ev := <-p.events:
			if ev.err != nil && ev.channel == nil {
				if !errors.Is(ev.err, io.EOF) {
					return ev.err
				}
				accepting = false
				input = nil
				continue
			}
			if err := p.handle(ev); err != nil {
				return err
			}
		case line, ok := <-input:
			if !ok {
				input = nil
				continue
			}
			if line.err != nil {
				return line.err
			}
			var c dcCommand
			if err := json.Unmarshal(line.line, &c); err != nil {
				return err
			}
			switch c.Type {
			case "shutdown":
				input = nil
				if err := p.assoc.Shutdown(p.ctx); err != nil {
					return err
				}
			case "abort":
				if len(c.Reason) > int(p.assoc.MTU())-20 {
					return errors.New("DataChannel abort reason exceeds packet limit")
				}
				p.assoc.Abort(c.Reason)
				return nil
			default:
				if err := p.command(c); err != nil {
					return err
				}
			}
		}
	}
	return nil
}
