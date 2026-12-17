package main

import (
	"bufio"
	"context"
	"encoding/binary"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"iter"
	"net"
	"sync/atomic"

	"github.com/pion/sctp"
)

// This harness gives Pion one packet per read, as its DTLS transport does.
// It carries unencrypted SCTP strictly between two local UDP ports.
const (
	sctpMessageLimit = 1 << 20
	sctpReaderLimit  = 64
)

type sctpEchoOptions struct {
	role                                string
	mtu                                 int
	interleaving, zero, unordered, snap bool
}

func (o *sctpEchoOptions) register(fs *flag.FlagSet) {
	fs.StringVar(&o.role, "sctp", "", "standalone Pion SCTP echo on loopback (client or server)")
	fs.IntVar(&o.mtu, "sctp-mtu", 1152, "Pion SCTP packet MTU")
	fs.BoolVar(&o.interleaving, "interleaving", false, "enable SCTP I-DATA and I-FORWARD-TSN")
	fs.BoolVar(&o.zero, "zero-checksum", false, "simulate SCTP lower-layer integrity on loopback only")
	fs.BoolVar(&o.unordered, "unordered", false, "echo SCTP payloads with unordered delivery")
	fs.BoolVar(&o.snap, "snap", false, "use out-of-band SCTP INIT tokens with -sctp client")
}

type sctpHello struct {
	Type  string `json:"type"`
	Port  int    `json:"port"`
	Token []byte `json:"token"`
}

type sctpConnected struct {
	Type         string `json:"type"`
	Interleaving bool   `json:"interleaving"`
	ZeroSend     bool   `json:"zeroSend"`
	ZeroReceive  bool   `json:"zeroReceive"`
	Partial      string `json:"partial"`
}

type sctpCommand struct {
	Type         string `json:"type"`
	Stream       uint16 `json:"stream"`
	PPID         uint32 `json:"ppid"`
	Data         []byte `json:"data"`
	Unordered    bool   `json:"unordered"`
	Reliability  string `json:"reliability"`
	Value        uint32 `json:"value"`
	Interleaving *bool  `json:"interleaving"`
	ZeroChecksum *bool  `json:"zeroChecksum"`
	Reason       string `json:"reason"`
	DropFirst    bool   `json:"dropFirst"`
}

type sctpResult struct {
	Restarts            int    `json:"restarts"`
	Type                string `json:"type"`
	Messages            int    `json:"messages"`
	Bytes               int64  `json:"bytes"`
	Resets              int    `json:"resets"`
	Heartbeats          uint64 `json:"heartbeats"`
	HeartbeatAcks       uint64 `json:"heartbeatAcks"`
	EmptyHeartbeatsSent uint64 `json:"emptyHeartbeatsSent"`
	HeartbeatAcksSent   uint64 `json:"heartbeatAcksSent"`
	ForwardTSN          uint64 `json:"forwardTsn"`
	IForwardTSN         uint64 `json:"iForwardTsn"`
	Shutdown            bool   `json:"shutdown"`
	Aborted             bool   `json:"aborted"`
	Dropped             uint64 `json:"dropped"`
	ForwardTSNSent      uint64 `json:"forwardTsnSent"`
	IForwardTSNSent     uint64 `json:"iForwardTsnSent"`
}

type sctpSocket struct {
	*net.UDPConn
	peer                                     *net.UDPAddr
	heartbeats, heartbeatAcks                atomic.Uint64
	emptyHeartbeatsSent, heartbeatAcksSent   atomic.Uint64
	forwardTSN, iForwardTSN                  atomic.Uint64
	shutdown, shutdownAck, complete          atomic.Bool
	forwardTSNSent, iForwardTSNSent, dropped atomic.Uint64
	dropStream                               atomic.Uint32 // Stream ID plus one, zero when no loss is scheduled.
	abortSent                                atomic.Bool
}

func (s *sctpSocket) RemoteAddr() net.Addr { return s.peer }

func (s *sctpSocket) Read(b []byte) (int, error) {
	for {
		n, from, err := s.ReadFromUDP(b)
		if err != nil {
			return 0, err
		}
		if from.Port == s.peer.Port && from.IP.Equal(s.peer.IP) {
			s.observe(b[:n], true)
			return n, nil
		}
	}
}

func (s *sctpSocket) Write(b []byte) (int, error) {
	// Drop the whole datagram at the transport boundary. Pion must see
	// successful transmission even though its peer never sees this TSN.
	if target := s.dropStream.Load(); target != 0 {
		for chunk := range sctpChunks(b) {
			if (chunk[0] == 0 || chunk[0] == 64) && len(chunk) >= 10 &&
				uint32(binary.BigEndian.Uint16(chunk[8:]))+1 == target &&
				s.dropStream.CompareAndSwap(target, 0) {
				s.dropped.Add(1)
				return len(b), nil
			}
		}
	}
	n, err := s.WriteToUDP(b, s.peer)
	if err == nil && n == len(b) {
		s.observe(b, false)
	}
	return n, err
}

// Inspect only the headers. All association state, checksums,
// retransmissions and reassembly remain in the unmodified Pion peer.
func sctpChunks(packet []byte) iter.Seq[[]byte] {
	return func(yield func([]byte) bool) {
		for offset := 12; offset+4 <= len(packet); {
			n := int(binary.BigEndian.Uint16(packet[offset+2:]))
			if n < 4 || offset+n > len(packet) || !yield(packet[offset:offset+n]) {
				return
			}
			offset += (n + 3) &^ 3
		}
	}
}

func (s *sctpSocket) observe(packet []byte, inbound bool) {
	for chunk := range sctpChunks(packet) {
		switch chunk[0] {
		case 4:
			if inbound {
				s.heartbeats.Add(1)
			} else if len(chunk) == 4 {
				s.emptyHeartbeatsSent.Add(1)
			}
		case 5:
			if inbound {
				s.heartbeatAcks.Add(1)
			} else {
				s.heartbeatAcksSent.Add(1)
			}
		case 6:
			if !inbound {
				s.abortSent.Store(true)
			}
		case 7:
			s.shutdown.Store(true)
		case 8:
			s.shutdownAck.Store(true)
		case 14:
			s.complete.Store(true)
		case 192:
			if inbound {
				s.forwardTSN.Add(1)
			} else {
				s.forwardTSNSent.Add(1)
			}
		case 194:
			if inbound {
				s.iForwardTSN.Add(1)
			} else {
				s.iForwardTSNSent.Add(1)
			}
		}
	}
}

func (o sctpEchoOptions) options() []sctp.AssociationOption {
	return []sctp.AssociationOption{
		sctp.WithEnableZeroChecksum(o.zero),
		sctp.WithEnableInterleaving(o.interleaving),
		sctp.WithMTU(uint32(o.mtu)),
		sctp.WithMaxMessageSize(sctpMessageLimit),
		sctp.WithMaxReceiveBufferSize(4 * sctpMessageLimit),
		sctp.WithBlockWrite(true),
	}
}

func (o sctpEchoOptions) clientOptions() []sctp.ClientOption {
	options := o.options()
	client := make([]sctp.ClientOption, len(options))
	for i, option := range options {
		client[i] = option
	}
	return client
}

func (o sctpEchoOptions) connect(ctx context.Context, s *sctpSocket, local, remote []byte) (*sctp.Association, error) {
	if o.role == "client" {
		opts := append(o.clientOptions(), sctp.WithNetConn(s))
		if o.snap {
			opts = append(opts, sctp.WithSNAP(local, remote))
		}
		return sctp.ClientContext(ctx, opts...)
	}
	opts := append(o.options(), sctp.WithNetConn(s))
	server := make([]sctp.ServerOption, len(opts))
	for i, opt := range opts {
		server[i] = opt
	}
	return sctp.ServerWithOptions(server...)
}

// Keep a single scanner for the initial peer address and all subsequent
// commands. A slow or idle signaling pipe must not stall SCTP delivery.
type sctpInput struct {
	line []byte
	err  error
}

func sctpCommands(ctx context.Context, in io.Reader) <-chan sctpInput {
	input := make(chan sctpInput)
	go func() {
		defer close(input)
		scanner := bufio.NewScanner(in)
		scanner.Buffer(nil, 2*sctpMessageLimit)
		for scanner.Scan() {
			line := append([]byte(nil), scanner.Bytes()...)
			select {
			case input <- sctpInput{line: line}:
			case <-ctx.Done():
				return
			}
		}
		if err := scanner.Err(); err != nil {
			select {
			case input <- sctpInput{err: err}:
			case <-ctx.Done():
			}
		}
	}()
	return input
}

func runSCTP(parent context.Context, in io.Reader, out io.Writer, o sctpEchoOptions) error {
	if o.role != "client" && o.role != "server" || o.snap && o.role != "client" {
		return errors.New("expected -sctp server or client, with -snap only for client")
	}
	if o.mtu < 128 || o.mtu > 8192 {
		return errors.New("expected SCTP MTU in [128,8192]")
	}
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	ip := net.IPv4(127, 0, 0, 1)
	udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
	if err != nil {
		return err
	}
	defer udp.Close()

	ready := sctpHello{Type: "ready", Port: udp.LocalAddr().(*net.UDPAddr).Port, Token: []byte{}}
	if o.snap {
		ready.Token, err = sctp.GenerateOutOfBandToken(o.clientOptions()...)
		if err != nil {
			return err
		}
	}
	write := json.NewEncoder(out)
	if err = write.Encode(ready); err != nil {
		return err
	}
	input := sctpCommands(ctx, in)
	var peer sctpHello
	select {
	case <-ctx.Done():
		return ctx.Err()
	case line := <-input:
		if line.err != nil {
			return line.err
		}
		if err := json.Unmarshal(line.line, &peer); err != nil {
			return err
		}
	}
	if peer.Port < 1 || peer.Port > 65535 || peer.Port == ready.Port {
		return errors.New("expected a distinct UDP peer port")
	}
	if o.snap != (len(peer.Token) > 0) || len(peer.Token) > 65535 {
		return errors.New("expected an SCTP INIT token only in SNAP mode")
	}
	run := sctpRun{ready: ready, peer: peer, opts: o, input: input, write: write}
	local := udp.LocalAddr().(*net.UDPAddr)
	for {
		sock := &sctpSocket{UDPConn: udp, peer: &net.UDPAddr{IP: ip, Port: peer.Port}}
		if err := run.generation(ctx, sock); err != nil {
			return err
		}
		if run.result.Shutdown || run.result.Aborted {
			run.result.Type = "closed"
			return write.Encode(run.result)
		}
		// Match Pion TestAssociationPeerRestartEndToEnd. The first endpoint
		// disappeared without SHUTDOWN, and a new client uses both old ports.
		udp, err = net.ListenUDP("udp4", local)
		if err != nil {
			return fmt.Errorf("restart SCTP socket: %w", err)
		}
	}
}

type sctpRun struct {
	ready, peer sctpHello
	opts        sctpEchoOptions
	input       <-chan sctpInput
	write       *json.Encoder
	result      sctpResult
}

func (r *sctpRun) generation(parent context.Context, sock *sctpSocket) error {
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	defer sock.Close()
	stop := context.AfterFunc(ctx, func() { _ = sock.Close() })
	defer stop()
	assoc, err := r.opts.connect(ctx, sock, r.ready.Token, r.peer.Token)
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if err != nil {
		return err
	}
	defer assoc.Close()
	meta, ok := assoc.Metadata()
	if !ok {
		return errors.New("missing established Pion SCTP metadata")
	}
	mode := "none"
	switch meta.PartialReliabilityMode {
	case sctp.PartialReliabilityModeForwardTSN:
		mode = "forward-tsn"
	case sctp.PartialReliabilityModeIForwardTSN:
		mode = "i-forward-tsn"
	}
	if err = r.write.Encode(sctpConnected{
		Type: "connected", Interleaving: meta.MessageInterleavingEnabled,
		ZeroSend: meta.ZeroChecksumSendingEnabled, ZeroReceive: meta.ZeroChecksumReceivingEnabled,
		Partial: mode,
	}); err != nil {
		return err
	}

	echo := sctpEcho{
		ctx: ctx, assoc: assoc, socket: sock, unordered: r.opts.unordered, write: r.write, result: &r.result,
		events: make(chan sctpEvent), active: make(map[*sctp.Stream]bool),
	}
	if err = echo.run(r.input); err != nil {
		return err
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	r.result.Heartbeats += sock.heartbeats.Load()
	r.result.HeartbeatAcks += sock.heartbeatAcks.Load()
	r.result.EmptyHeartbeatsSent += sock.emptyHeartbeatsSent.Load()
	r.result.HeartbeatAcksSent += sock.heartbeatAcksSent.Load()
	r.result.ForwardTSN += sock.forwardTSN.Load()
	r.result.IForwardTSN += sock.iForwardTSN.Load()
	r.result.ForwardTSNSent += sock.forwardTSNSent.Load()
	r.result.IForwardTSNSent += sock.iForwardTSNSent.Load()
	r.result.Dropped += sock.dropped.Load()
	if r.result.Aborted {
		if !sock.abortSent.Load() {
			return errors.New("Pion could not send SCTP ABORT")
		}
		return nil
	}
	if c := echo.restart; c != nil {
		if r.opts.snap {
			return errors.New("cannot restart a SNAP association")
		}
		r.opts.role = "client"
		if c.Interleaving != nil {
			r.opts.interleaving = *c.Interleaving
		}
		if c.ZeroChecksum != nil {
			r.opts.zero = *c.ZeroChecksum
		}
		r.result.Restarts++
		return nil
	}
	r.result.Shutdown = sock.shutdown.Load() && sock.shutdownAck.Load() && sock.complete.Load()
	if !r.result.Shutdown {
		return errors.New("SCTP closed without a complete shutdown exchange")
	}
	return nil
}

type sctpEvent struct {
	stream *sctp.Stream
	opened bool
	data   []byte
	ppid   sctp.PayloadProtocolIdentifier
	err    error
}

// Serialize writes and reliability changes in one event loop. ReadSCTP
// blocks independently on each stream until a complete message is available.
type sctpEcho struct {
	socket    *sctpSocket
	ctx       context.Context
	assoc     *sctp.Association
	unordered bool
	write     *json.Encoder
	active    map[*sctp.Stream]bool
	events    chan sctpEvent
	result    *sctpResult
	restart   *sctpCommand
}

func (e *sctpEcho) notify(event sctpEvent) bool {
	select {
	case <-e.ctx.Done():
		return false
	case e.events <- event:
		return true
	}
}

func (e *sctpEcho) accept() {
	for {
		stream, err := e.assoc.AcceptStream()
		if !e.notify(sctpEvent{stream: stream, opened: true, err: err}) || err != nil {
			return
		}
	}
}

func (e *sctpEcho) watch(s *sctp.Stream) error {
	if e.active[s] {
		return nil
	}
	if len(e.active) >= sctpReaderLimit {
		return errors.New("too many simultaneous SCTP echo streams")
	}
	e.active[s] = true
	go func() {
		buf := make([]byte, sctpMessageLimit)
		for {
			n, ppid, err := s.ReadSCTP(buf)
			event := sctpEvent{stream: s, ppid: ppid, err: err}
			if err == nil {
				event.data = append([]byte(nil), buf[:n]...)
			}
			if !e.notify(event) || err != nil {
				return
			}
		}
	}()
	return nil
}

func (e *sctpEcho) handle(event sctpEvent) error {
	s := event.stream
	if event.opened {
		return e.watch(s)
	}
	if event.err != nil {
		delete(e.active, s)
		switch {
		case errors.Is(event.err, io.EOF):
			// Reciprocate a peer's stream reset, as a data channel does.
			e.result.Resets++
			if err := s.Close(); err != nil && !errors.Is(err, sctp.ErrResetPacketInStateNotExist) {
				return err
			}
			return nil
		case errors.Is(event.err, net.ErrClosed):
			return nil
		default:
			return event.err
		}
	}
	s.SetReliabilityParams(e.unordered, sctp.ReliabilityTypeReliable, 0)
	n, err := s.WriteSCTP(event.data, event.ppid)
	if err != nil {
		return err
	}
	e.result.Messages++
	e.result.Bytes += int64(n)
	return nil
}

func (e *sctpEcho) command(c sctpCommand) error {
	if c.Type == "heartbeat" {
		e.assoc.ActiveHeartbeat()
		return e.write.Encode(map[string]string{"type": c.Type})
	}
	if c.Type != "send" && c.Type != "reset" {
		return fmt.Errorf("unknown SCTP command %q", c.Type)
	}
	if c.Stream == 65535 {
		return errors.New("invalid stream ID")
	}
	s, err := e.assoc.OpenStream(c.Stream, sctp.PayloadProtocolIdentifier(c.PPID))
	if err != nil {
		return err
	}
	if err = e.watch(s); err != nil {
		return err
	}
	if c.Type == "reset" {
		err = s.Close()
	} else {
		if len(c.Data) == 0 || len(c.Data) > sctpMessageLimit {
			return errors.New("expected 1 byte to 1 MiB in SCTP send")
		}
		rel := sctp.ReliabilityTypeReliable
		switch c.Reliability {
		case "", "reliable":
		case "rexmit":
			rel = sctp.ReliabilityTypeRexmit
		case "timed":
			rel = sctp.ReliabilityTypeTimed
		default:
			return fmt.Errorf("unknown SCTP reliability %q", c.Reliability)
		}
		s.SetReliabilityParams(c.Unordered, rel, c.Value)
		if c.DropFirst && !e.socket.dropStream.CompareAndSwap(0, uint32(c.Stream)+1) {
			return errors.New("another SCTP drop is pending")
		}
		_, err = s.WriteSCTP(c.Data, sctp.PayloadProtocolIdentifier(c.PPID))
	}
	if err != nil {
		return err
	}
	return e.write.Encode(map[string]any{"type": c.Type, "stream": c.Stream})
}

func (e *sctpEcho) run(input <-chan sctpInput) error {
	go e.accept()
	closed := false
	for !closed || len(e.active) > 0 {
		select {
		case <-e.ctx.Done():
			return e.ctx.Err()
		case event := <-e.events:
			if event.opened && event.err != nil {
				if !errors.Is(event.err, io.EOF) {
					return event.err
				}
				closed = true
				input = nil
				continue
			}
			if err := e.handle(event); err != nil {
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
			var c sctpCommand
			if err := json.Unmarshal(line.line, &c); err != nil {
				return err
			}
			if c.Type == "abort" {
				if len(c.Reason) > int(e.assoc.MTU())-20 {
					return errors.New("SCTP abort reason exceeds packet limit")
				}
				e.assoc.Abort(c.Reason)
				e.result.Aborted = true
				return nil
			}
			if c.Type == "shutdown" {
				input = nil
				if err := e.assoc.Shutdown(e.ctx); err != nil {
					return err
				}
				continue
			}
			if c.Type == "restart" {
				e.restart = &c
				return nil
			}
			if err := e.command(c); err != nil {
				return err
			}
		}
	}
	return nil
}
