package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/binary"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"sync"
	"sync/atomic"

	"github.com/pion/dtls/v3"
	"github.com/pion/dtls/v3/pkg/crypto/elliptic"
	"github.com/pion/dtls/v3/pkg/crypto/signaturehash"
	"github.com/pion/dtls/v3/pkg/protocol"
	"github.com/pion/dtls/v3/pkg/protocol/handshake"
	"github.com/pion/dtls/v3/pkg/protocol/recordlayer"
	"github.com/pion/logging"
)

// The DTLS helper runs one authenticated association at a time. Its JSON
// pipe supplies routing and authentication data separately from the wire.
type dtlsEchoOptions struct {
	role, curve, cert, alpn string
	suite, signature, srtp  uint
	peerSignature           uint
	mtu, cid                int
	noCookie, noEMS, resume bool
}

func (o *dtlsEchoOptions) register(fs *flag.FlagSet) {
	fs.StringVar(&o.role, "dtls", "", "standalone loopback DTLS echo: server or client")
	fs.UintVar(&o.suite, "suite", uint(dtls.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256), "DTLS cipher suite ID in decimal or 0x notation")
	fs.UintVar(&o.signature, "signature", 0, "single DTLS handshake signature scheme ID in decimal or 0x notation")
	fs.UintVar(&o.peerSignature, "peer-signature", 0, "RSA client CertificateVerify scheme required by the DTLS server")
	fs.UintVar(&o.srtp, "srtp", 0, "DTLS-SRTP profile ID (1-8) with fixed MKI 01020304")
	fs.StringVar(&o.curve, "curve", "p256", "DTLS key exchange curve: p256, p384 or x25519")
	fs.StringVar(&o.cert, "cert", "auto", "DTLS identity: auto, ecdsa, ecdsa384, ed25519 or rsa")
	fs.StringVar(&o.alpn, "alpn", "", "DTLS application protocol")
	fs.IntVar(&o.mtu, "mtu", 1200, "DTLS handshake MTU")
	fs.IntVar(&o.cid, "cid", -1, "DTLS connection ID length (-1 disabled, 0 send only)")
	fs.BoolVar(&o.noCookie, "no-cookie", false, "skip HelloVerifyRequest on the loopback DTLS server")
	fs.BoolVar(&o.noEMS, "no-ems", false, "disable extended master secret in standalone DTLS tests")
	fs.BoolVar(&o.resume, "resume", false, "test a second DTLS association with session resumption")
}

type dtlsSignal struct {
	Round  int    `json:"round"`
	Port   int    `json:"port"`
	SHA256 string `json:"sha256"`
	PSK    string `json:"psk"`
}

type dtlsEchoResult struct {
	Round         int    `json:"round"`
	Bytes         int    `json:"bytes"`
	Suite         uint16 `json:"suite"`
	ALPN          string `json:"alpn"`
	Exporter      []byte `json:"exporter"`
	Resumed       bool   `json:"resumed"`
	CID           bool   `json:"cid"`
	SRTP          uint16 `json:"srtp,omitempty"`
	MKI           []byte `json:"mki,omitempty"`
	PeerSignature uint16 `json:"peerSignature,omitempty"`
}

type dtlsEcho struct {
	dtlsEchoOptions
	group    elliptic.Curve
	identity tls.Certificate
	psk      []byte
	cache    dtlsEchoCache
}

func newDTLSEcho(o dtlsEchoOptions) (*dtlsEcho, error) {
	if o.role != "server" && o.role != "client" {
		return nil, errors.New("-dtls requires server or client")
	}
	if o.noCookie && o.role != "server" {
		return nil, errors.New("-no-cookie requires -dtls server")
	}
	if o.resume && o.cid >= 0 {
		return nil, errors.New("test CID and resumption separately with pion/dtls v3.1.16")
	}
	if o.srtp > uint(dtls.SRTP_AEAD_AES_256_GCM) {
		return nil, fmt.Errorf("unknown SRTP protection profile %#x", o.srtp)
	}
	if o.mtu < 128 || o.mtu > 16384 || o.cid < -1 || o.cid > 255 || len(o.alpn) > 255 {
		return nil, errors.New("invalid DTLS MTU, connection ID length or ALPN length")
	}
	group := map[string]elliptic.Curve{"p256": elliptic.P256, "p384": elliptic.P384, "x25519": elliptic.X25519}[o.curve]
	if group == 0 {
		return nil, fmt.Errorf("unknown DTLS curve %q", o.curve)
	}
	// CipherSuites() omits two PSK CBC suites in v3.1.16. Look up the
	// explicit ID using the same registry as WithCipherSuites instead.
	name := dtls.CipherSuiteID(o.suite).String()
	if o.suite > 0xffff || !strings.HasPrefix(name, "TLS_") {
		return nil, fmt.Errorf("unknown DTLS suite %#x", o.suite)
	}
	rsa := strings.Contains(name, "_RSA_")
	if o.peerSignature != 0 {
		if !rsa || o.role != "server" || !supportsSignature("rsa", o.peerSignature) {
			return nil, errors.New("-peer-signature requires a DTLS RSA server and RSA client signature scheme")
		}
		if o.signature == 0 {
			o.signature = uint(tls.PKCS1WithSHA256)
		}
	}
	e := &dtlsEcho{dtlsEchoOptions: o, group: group}
	if strings.Contains(name, "_PSK_") {
		if o.cert != "auto" || o.signature != 0 {
			return nil, errors.New("PSK suites do not use a certificate or signature")
		}
		e.psk = make([]byte, 32)
		_, err := rand.Read(e.psk)
		return e, err
	}
	if o.cert == "auto" {
		o.cert = "ecdsa"
		if rsa {
			o.cert = "rsa"
		} else if o.signature == uint(tls.Ed25519) {
			o.cert = "ed25519"
		}
	}
	if o.signature != 0 && !supportsSignature(o.cert, o.signature) {
		return nil, fmt.Errorf("unsupported DTLS signature scheme %#x for %s", o.signature, o.cert)
	}
	if o.role == "server" && (o.cert == "rsa") != rsa {
		return nil, errors.New("certificate incompatible with the requested server cipher suite")
	}
	var err error
	e.identity, err = selfSignedDTLS(net.IPv4(127, 0, 0, 1), o.cert)
	return e, err
}

// DTLS 1.2 allows all three ECDSA hashes with either supported ECDSA key.
func supportsSignature(cert string, id uint) bool {
	if id > 0xffff {
		return false
	}
	switch tls.SignatureScheme(id) {
	case tls.ECDSAWithP256AndSHA256, tls.ECDSAWithP384AndSHA384, tls.ECDSAWithP521AndSHA512:
		return cert == "ecdsa" || cert == "ecdsa384"
	case tls.Ed25519:
		return cert == "ed25519"
	case tls.PSSWithSHA256, tls.PSSWithSHA384, tls.PSSWithSHA512, tls.PKCS1WithSHA256, tls.PKCS1WithSHA384, tls.PKCS1WithSHA512:
		return cert == "rsa"
	}
	return false
}

func (e *dtlsEcho) signal(port, round int) dtlsSignal {
	s := dtlsSignal{Round: round, Port: port}
	if e.psk != nil {
		s.PSK = base64.StdEncoding.EncodeToString(e.psk)
	} else {
		s.SHA256 = certificatePin(e.identity.Certificate[0])
	}
	return s
}

func (e *dtlsEcho) options(pin string) ([]dtls.Option, error) {
	logs := logging.NewDefaultLoggerFactory()
	logs.Writer = os.Stderr
	ems := dtls.RequireExtendedMasterSecret
	if e.noEMS {
		ems = dtls.DisableExtendedMasterSecret
	}
	opts := []dtls.Option{
		dtls.WithCipherSuites(dtls.CipherSuiteID(e.suite)),
		dtls.WithEllipticCurves(e.group),
		dtls.WithExtendedMasterSecret(ems),
		dtls.WithMTU(e.mtu),
		dtls.WithLoggerFactory(logs),
	}
	if e.alpn != "" {
		opts = append(opts, dtls.WithSupportedProtocols(e.alpn))
	}
	if e.signature != 0 {
		schemes := []tls.SignatureScheme{tls.SignatureScheme(e.signature)}
		if e.peerSignature != 0 {
			if pin == "" {
				return nil, errors.New("-peer-signature requires a client certificate pin")
			}
			schemes = append(schemes, tls.SignatureScheme(e.peerSignature))
		}
		// The handshake signature can differ from the signature on the
		// pinned certificate, for example RSA-PSS over a PKCS#1 leaf.
		opts = append(opts,
			dtls.WithSignatureSchemes(schemes...),
			dtls.WithCertificateSignatureSchemes(tls.ECDSAWithP256AndSHA256,
				tls.ECDSAWithP384AndSHA384, tls.Ed25519, tls.PKCS1WithSHA256),
		)
	}
	if e.srtp != 0 {
		opts = append(opts, dtls.WithSRTPProtectionProfiles(dtls.SRTPProtectionProfile(e.srtp)),
			dtls.WithSRTPMasterKeyIdentifier([]byte{1, 2, 3, 4}))
	}
	if e.resume {
		opts = append(opts, dtls.WithSessionStore(&e.cache))
	}
	if e.cid >= 0 {
		opts = append(opts, dtls.WithConnectionIDGenerator(dtls.RandomCIDGenerator(e.cid)))
	}
	if e.psk != nil {
		if pin != "" {
			return nil, errors.New("unexpected certificate pin in PSK mode")
		}
		peer := "client"
		if e.role == "client" {
			peer = "server"
		}
		return append(opts, dtls.WithPSKIdentityHint([]byte(e.role)), dtls.WithPSK(func(hint []byte) ([]byte, error) {
			if string(hint) != peer {
				return nil, errors.New("unexpected DTLS PSK identity")
			}
			return e.psk, nil
		})), nil
	}
	opts = append(opts, dtls.WithCertificates(e.identity))
	if e.role == "server" && pin == "" {
		return opts, nil
	}
	if e.role == "server" && e.resume {
		return nil, errors.New("Pion does not store sessions with a client certificate")
	}
	if _, err := hex.DecodeString(pin); len(pin) != 64 || err != nil || strings.ToLower(pin) != pin {
		return nil, errors.New("expected a lowercase SHA-256 pin for the peer certificate")
	}
	// These ephemeral certificates are authenticated by a leaf pin supplied
	// on the private test pipe, independent of the machine trust store.
	return append(opts, dtls.WithInsecureSkipVerify(true), dtls.WithVerifyPeerCertificate(func(raw [][]byte, _ [][]*x509.Certificate) error {
		if len(raw) == 0 || certificatePin(raw[0]) != pin {
			return errors.New("DTLS peer certificate pin mismatch")
		}
		return nil
	})), nil
}

func (e *dtlsEcho) connect(socket *dtlsEchoSocket, pin string) (*dtls.Conn, error) {
	opts, err := e.options(pin)
	if err != nil {
		return nil, err
	}
	if e.role == "client" {
		client := make([]dtls.ClientOption, len(opts))
		for i := range opts {
			client[i] = opts[i]
		}
		return dtls.ClientWithOptions(socket, socket.peer, client...)
	}
	server := make([]dtls.ServerOption, len(opts))
	for i := range opts {
		server[i] = opts[i]
	}
	if pin != "" {
		server = append(server, dtls.WithClientAuth(dtls.RequireAnyClientCert))
	}
	if e.peerSignature != 0 {
		requested, err := signaturehash.ParseSignatureSchemes([]tls.SignatureScheme{tls.SignatureScheme(e.peerSignature)}, false)
		if err != nil {
			return nil, err
		}
		socket.expected = uint16(e.peerSignature)
		server = append(server, dtls.WithCertificateRequestMessageHook(func(req handshake.MessageCertificateRequest) handshake.Message {
			req.SignatureHashAlgorithms = requested
			return &req
		}))
	}
	if e.noCookie {
		server = append(server, dtls.WithInsecureSkipVerifyHello(true))
	}
	return dtls.ServerWithOptions(socket, socket.peer, server...)
}

// Accept datagrams only from the signaled loopback endpoint, including
// when connection IDs would otherwise allow the remote address to change.
type dtlsEchoSocket struct {
	net.PacketConn
	peer      *net.UDPAddr
	cidLength int
	sawCID    atomic.Bool
	expected  uint16
	observed  atomic.Uint32
}

func (s *dtlsEchoSocket) ReadFrom(buf []byte) (int, net.Addr, error) {
	for {
		n, from, err := s.PacketConn.ReadFrom(buf)
		if err != nil {
			return n, from, err
		}
		origin := from.(*net.UDPAddr)
		if origin.Port != s.peer.Port || !origin.IP.Equal(s.peer.IP) {
			continue
		}
		if (s.cidLength > 0 && !s.sawCID.Load()) || (s.expected != 0 && s.observed.Load() == 0) {
			records, _ := recordlayer.ContentAwareUnpackDatagram(buf[:n], max(0, s.cidLength))
			for _, record := range records {
				var h recordlayer.Header
				if h.Unmarshal(record) != nil {
					continue
				}
				if h.ContentType == protocol.ContentTypeConnectionID {
					s.sawCID.Store(true)
				}
				// Pion validates against the union of allowed client and server
				// signatures. Check the client's actual choice independently.
				if s.expected != 0 && h.ContentType == protocol.ContentTypeHandshake && h.Epoch == 0 {
					var msg handshake.Header
					payload := record[h.Size():]
					if msg.Unmarshal(payload) == nil && msg.Type == handshake.TypeCertificateVerify &&
						msg.FragmentOffset == 0 && msg.FragmentLength >= 2 && len(payload) >= handshake.HeaderLength+2 {
						s.observed.Store(uint32(binary.BigEndian.Uint16(payload[handshake.HeaderLength:])))
					}
				}
			}
		}
		return n, from, nil
	}
}

// Each process talks to exactly one peer. A new UDP port in round two
// still maps to the same pinned server or PSK. For a server-side cache
// lookup the client must present the original session ID.
type dtlsEchoCache struct {
	mu      sync.Mutex
	session dtls.Session
}

func (s *dtlsEchoCache) Get(key []byte) (dtls.Session, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.session.IsClient && !bytes.Equal(s.session.ID, key) {
		return dtls.Session{}, nil
	}
	return s.session, nil
}

func (s *dtlsEchoCache) Set(_ []byte, session dtls.Session) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.session = session
	return nil
}

func (s *dtlsEchoCache) Del(key []byte) error {
	return s.Set(key, dtls.Session{})
}

func runDTLS(ctx context.Context, in io.Reader, out io.Writer, o dtlsEchoOptions) error {
	e, err := newDTLSEcho(o)
	if err != nil {
		return err
	}
	rounds := 1
	if o.resume {
		rounds++
	}
	read := signalReaderN(ctx, in, 2*rounds)
	write := json.NewEncoder(out)
	var pin string
	var sessionID []byte
	ip := net.IPv4(127, 0, 0, 1)
	for round := 1; round <= rounds; round++ {
		udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
		if err != nil {
			return err
		}
		defer udp.Close()
		local := e.signal(udp.LocalAddr().(*net.UDPAddr).Port, round)
		if err := write.Encode(local); err != nil {
			return err
		}
		var remote dtlsSignal
		if err := read(&remote); err != nil {
			return err
		}
		if remote.Port < 1 || remote.Port > 65535 || remote.Port == local.Port {
			return errors.New("expected a distinct UDP peer port")
		}
		if round > 1 && remote.SHA256 != pin {
			return errors.New("peer pin changed between DTLS associations")
		}
		pin = remote.SHA256
		socket := &dtlsEchoSocket{PacketConn: udp, peer: &net.UDPAddr{IP: ip, Port: remote.Port}, cidLength: o.cid}
		conn, err := e.connect(socket, pin)
		if err != nil {
			return err
		}
		sessionID, err = exchangeDTLS(ctx, conn, socket, round, sessionID, read, write)
		conn.Close()
		if err != nil {
			return fmt.Errorf("DTLS round %d: %w", round, err)
		}
	}
	return nil
}

func exchangeDTLS(ctx context.Context, conn *dtls.Conn, socket *dtlsEchoSocket, round int, previous []byte,
	read func(any) error, write *json.Encoder) ([]byte, error) {
	if err := conn.HandshakeContext(ctx); err != nil {
		return nil, err
	}
	peerSignature := uint16(socket.observed.Load())
	if peerSignature != socket.expected {
		return nil, fmt.Errorf("peer signature %#x did not match requested scheme %#x", peerSignature, socket.expected)
	}
	state, ok := conn.ConnectionState()
	if !ok {
		return nil, errors.New("missing DTLS connection state")
	}
	exporter, err := state.ExportKeyingMaterial("EXTRACTOR-dtls", nil, 32)
	if err != nil {
		return nil, err
	}
	if deadline, ok := ctx.Deadline(); ok {
		if err := conn.SetDeadline(deadline); err != nil {
			return nil, err
		}
	}
	var packet [16384]byte
	n, err := conn.Read(packet[:])
	if err != nil {
		return nil, err
	}
	if n == 0 {
		return nil, errors.New("empty DTLS datagram")
	}
	if _, err := conn.Write(packet[:n]); err != nil {
		return nil, err
	}
	report := dtlsEchoResult{
		Round: round, Bytes: n, Suite: uint16(state.CipherSuiteID), ALPN: state.NegotiatedProtocol,
		Exporter: exporter, Resumed: len(previous) != 0 && bytes.Equal(previous, state.SessionID),
		CID:           socket.sawCID.Load(),
		PeerSignature: peerSignature,
	}
	if profile, ok := conn.SelectedSRTPProtectionProfile(); ok {
		report.SRTP = uint16(profile)
		report.MKI, _ = conn.RemoteSRTPMasterKeyIdentifier()
	}
	if err := write.Encode(report); err != nil {
		return nil, err
	}
	return state.SessionID, readDone(read)
}
