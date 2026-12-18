package main

import (
	"context"
	"crypto/ecdsa"
	stdelliptic "crypto/elliptic"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"net"
	"sync/atomic"
	"testing"
	"time"

	"github.com/pion/dtls/v3"
	"github.com/pion/dtls/v3/pkg/crypto/elliptic"
	dtlsnet "github.com/pion/dtls/v3/pkg/net"
	"github.com/pion/dtls/v3/pkg/protocol"
	"github.com/pion/dtls/v3/pkg/protocol/handshake"
	"github.com/pion/dtls/v3/pkg/protocol/recordlayer"
	"github.com/pion/stun/v4"
	"github.com/pion/turn/v5"
)

func TestLocalIPv4(t *testing.T) {
	for _, input := range []string{"", "localhost", "0.0.0.0", "::1", "::ffff:127.0.0.1", "224.0.0.1", "255.255.255.255"} {
		if _, err := localIPv4(input); err == nil {
			t.Errorf("invalid interface %q accepted", input)
		}
	}
	if ip, err := localIPv4("127.0.0.1"); err != nil || !ip.IsLoopback() {
		t.Fatal("loopback selection failed")
	}
}

func TestPeersOnOnePrivateInterface(t *testing.T) {
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		t.Fatal(err)
	}
	for _, addr := range addrs {
		network, ok := addr.(*net.IPNet)
		if !ok || network.IP.To4() == nil || !network.IP.IsPrivate() {
			continue
		}
		ip, err := localIPv4(network.IP.String())
		if err != nil {
			t.Fatal(err)
		}
		deadline, stop := context.WithTimeout(t.Context(), 10*time.Second)
		defer stop()
		ctx, cancel := context.WithCancelCause(deadline)
		defer cancel(nil)
		sender, err := newPeer(ctx, cancel, "sender", ip, nil)
		if err != nil {
			t.Fatal(err)
		}
		defer sender.pc.Close()
		receiver, err := newPeer(ctx, cancel, "receiver", ip, nil)
		if err != nil {
			t.Fatal(err)
		}
		defer receiver.pc.Close()
		if _, _, err := connect(ctx, sender, receiver); err != nil {
			t.Fatal(err)
		}
		if receiver.selected.Loopback || receiver.selected.Role != "controlling" ||
			receiver.selected.Protocol != "udp" || sender.selected.Role != "controlled" {
			t.Fatalf("unexpected ICE pair: %+v", receiver.selected)
		}
		if _, err := transfer(ctx, sender, receiver, new(sequence), 32769, chunkBytes, nil); err != nil {
			t.Fatal(err)
		}
		return
	}
	t.Skip("no private IPv4 interface")
}

func startHelper(t *testing.T, serve func(context.Context, io.Reader, io.Writer) error) serverInfo {
	t.Helper()
	in, parent := io.Pipe()
	output, server := io.Pipe()
	stop := make(chan error, 1)
	ctx, cancel := context.WithTimeout(t.Context(), 10*time.Second)
	go func() {
		err := serve(ctx, in, server)
		server.CloseWithError(err)
		stop <- err
	}()
	t.Cleanup(func() {
		defer cancel()
		defer output.Close()
		defer in.Close()
		parent.Close()
		select {
		case err := <-stop:
			if err != nil {
				t.Errorf("helper failed: %v", err)
			}
		case <-time.After(2 * time.Second):
			t.Error("helper remained active after stdin closed")
		}
	})
	var info serverInfo
	if err := json.NewDecoder(output).Decode(&info); err != nil {
		t.Fatal(err)
	}
	return info
}

func TestSTUNBinding(t *testing.T) {
	ip := net.IPv4(127, 0, 0, 1)
	info := startHelper(t, func(ctx context.Context, in io.Reader, out io.Writer) error {
		return runSTUN(ctx, in, out, ip, false)
	})
	checkHelperTransports(t, info, checkSTUN)
}

func TestSTUNChain(t *testing.T) {
	info := startHelper(t, func(ctx context.Context, in io.Reader, out io.Writer) error {
		return runSTUN(ctx, in, out, net.IPv4(127, 0, 0, 1), true)
	})
	if len(info.DTLSCASHA256) != 64 || info.DTLSCASHA256 == info.DTLSSHA256 {
		t.Fatal("expected a distinct DTLS CA pin")
	}
	conn := dialDTLS(t, info)
	defer conn.Close()
	checkSTUN(t, info, fmt.Sprintf("127.0.0.1:%d", info.DTLSPort), conn)
}

func checkSTUN(t *testing.T, _ serverInfo, addr string, conn net.PacketConn) {
	t.Helper()
	server, err := net.ResolveUDPAddr("udp4", addr)
	if err != nil {
		t.Fatal(err)
	}
	if err := conn.SetDeadline(time.Now().Add(3 * time.Second)); err != nil {
		t.Fatal(err)
	}
	bad := stun.MustBuild(stun.TransactionID, stun.BindingRequest, stun.Fingerprint)
	bad.Raw[len(bad.Raw)-1] ^= 1
	req := stun.MustBuild(stun.TransactionID, stun.BindingRequest, stun.Fingerprint)
	for _, msg := range []*stun.Message{bad, req} {
		if _, err := conn.WriteTo(msg.Raw, server); err != nil {
			t.Fatal(err)
		}
	}
	var packet [1024]byte
	n, _, err := conn.ReadFrom(packet[:])
	if err != nil {
		t.Fatal(err)
	}
	var resp stun.Message
	if err := stun.Decode(packet[:n], &resp); err != nil {
		t.Fatal(err)
	}
	if resp.Type != stun.BindingSuccess || resp.TransactionID != req.TransactionID || stun.Fingerprint.Check(&resp) != nil {
		t.Fatal("invalid response or response to a bad fingerprint")
	}
	var mapped stun.XORMappedAddress
	if err := mapped.GetFrom(&resp); err != nil || mapped.String() != conn.LocalAddr().String() {
		t.Fatalf("wrong mapped address: %s", mapped.String())
	}
}

func TestLoopbackTURN(t *testing.T) {
	info := startHelper(t, runTURN)
	if info.Username == "" || info.Password == "" {
		t.Fatal("missing TURN credentials")
	}
	checkHelperTransports(t, info, checkTURNRelay)
}

func checkHelperTransports(t *testing.T, info serverInfo, check func(*testing.T, serverInfo, string, net.PacketConn)) {
	t.Helper()
	if info.DTLSCASHA256 != "" {
		t.Fatal("default DTLS mode unexpectedly returned an issuer")
	}
	block, rest := pem.Decode([]byte(info.CAPEM))
	if block == nil || block.Type != "CERTIFICATE" || len(rest) != 0 {
		t.Fatal("expected only the test CA certificate")
	}
	ca, err := x509.ParseCertificate(block.Bytes)
	if err != nil || !ca.IsCA {
		t.Fatal("invalid test CA")
	}
	roots := x509.NewCertPool()
	roots.AddCert(ca)
	for _, tc := range []struct {
		network string
		port    int
	}{{"UDP", info.Port}, {"TCP", info.TCPPort}, {"TLS", info.TLSPort}, {"DTLS", info.DTLSPort}} {
		t.Run(tc.network, func(t *testing.T) {
			addr := fmt.Sprintf("127.0.0.1:%d", tc.port)
			dialer := &net.Dialer{Timeout: 3 * time.Second}
			var conn net.PacketConn
			switch tc.network {
			case "UDP":
				socket, err := net.ListenPacket("udp4", "127.0.0.1:0")
				if err != nil {
					t.Fatal(err)
				}
				conn = socket
			case "TCP":
				stream, err := dialer.Dial("tcp4", addr)
				if err != nil {
					t.Fatal(err)
				}
				conn = turn.NewSTUNConn(stream)
			case "TLS":
				stream, err := tls.DialWithDialer(dialer, "tcp4", addr, &tls.Config{
					RootCAs:    roots,
					MinVersion: tls.VersionTLS12,
				})
				if err != nil {
					t.Fatal(err)
				}
				conn = turn.NewSTUNConn(stream)
			case "DTLS":
				conn = dialDTLS(t, info)
			}
			defer conn.Close()
			check(t, info, addr, conn)
		})
	}
}

// Observe the actual server flight before the DTLS client reassembles it.
type certificateObserver struct {
	net.PacketConn
	fragmented atomic.Bool
}

func (c *certificateObserver) ReadFrom(buf []byte) (int, net.Addr, error) {
	n, peer, err := c.PacketConn.ReadFrom(buf)
	records, _ := recordlayer.UnpackDatagram(buf[:n])
	for _, record := range records {
		var header recordlayer.Header
		var fragment handshake.Header
		if header.Unmarshal(record) == nil && header.Epoch == 0 && header.ContentType == protocol.ContentTypeHandshake &&
			fragment.Unmarshal(record[header.Size():]) == nil && fragment.Type == handshake.TypeCertificate && fragment.FragmentOffset > 0 {
			c.fragmented.Store(true)
		}
	}
	return n, peer, err
}

func dialDTLS(t *testing.T, info serverInfo) net.PacketConn {
	t.Helper()
	ip := net.IPv4(127, 0, 0, 1)
	socket, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { socket.Close() })
	pins := []string{info.DTLSSHA256}
	if info.DTLSCASHA256 != "" {
		pins = append(pins, info.DTLSCASHA256)
	}
	verify := func(raw [][]byte, _ [][]*x509.Certificate) error {
		if len(raw) != len(pins) {
			return fmt.Errorf("received %d DTLS certificates, expected %d", len(raw), len(pins))
		}
		certs := make([]*x509.Certificate, len(raw))
		for i, der := range raw {
			if fmt.Sprintf("%x", sha256.Sum256(der)) != pins[i] {
				return fmt.Errorf("unexpected pin for DTLS certificate %d", i)
			}
			cert, err := x509.ParseCertificate(der)
			if err != nil {
				return err
			}
			pub, ok := cert.PublicKey.(*ecdsa.PublicKey)
			if !ok || pub.Curve != stdelliptic.P256() || cert.IsCA != (i == 1) {
				return fmt.Errorf("unexpected key or CA status for DTLS certificate %d", i)
			}
			certs[i] = cert
		}
		root := certs[len(certs)-1]
		if err := root.CheckSignature(root.SignatureAlgorithm, root.RawTBSCertificate, root.Signature); err != nil {
			return err
		}
		roots := x509.NewCertPool()
		roots.AddCert(root)
		_, err := certs[0].Verify(x509.VerifyOptions{Roots: roots, DNSName: ip.String()})
		return err
	}
	observer := &certificateObserver{PacketConn: socket}
	client, err := dtls.ClientWithOptions(observer, &net.UDPAddr{IP: ip, Port: info.DTLSPort},
		dtls.WithCipherSuites(dtls.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256),
		dtls.WithEllipticCurves(elliptic.P256),
		dtls.WithExtendedMasterSecret(dtls.RequireExtendedMasterSecret),
		// Verify the ephemeral certificates using the helper's pins and
		// a dedicated trust pool.
		dtls.WithInsecureSkipVerify(true),
		dtls.WithVerifyPeerCertificate(verify),
	)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	if err := client.HandshakeContext(ctx); err != nil {
		client.Close()
		t.Fatal(err)
	}
	if observer.fragmented.Load() != (info.DTLSCASHA256 != "") {
		client.Close()
		t.Fatal("only the chain mode should fragment the Certificate message")
	}
	return dtlsnet.PacketConnFromConn(client)
}

func checkTURNRelay(t *testing.T, info serverInfo, addr string, conn net.PacketConn) {
	t.Helper()
	client, err := turn.NewClient(&turn.ClientConfig{
		TURNServerAddr: addr,
		Username:       info.Username, Password: info.Password, Conn: conn,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer client.Close()
	if err := client.Listen(); err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	relay, err := client.AllocateWithContext(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer relay.Close()
	if !relay.LocalAddr().(*net.UDPAddr).IP.Equal(net.IPv4(127, 0, 0, 1)) {
		t.Fatal("unexpected TURN relay interface")
	}
	if err := client.CreatePermission(&net.UDPAddr{IP: net.IPv4(192, 0, 2, 1), Port: 1234}); err == nil {
		t.Fatal("TURN granted a non-loopback permission")
	}
	peer, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer peer.Close()
	if err := client.CreatePermission(peer.LocalAddr()); err != nil {
		t.Fatal(err)
	}
	checkPacket(t, relay, peer, "outbound TURN payload")
	checkPacket(t, peer, relay, "inbound TURN payload")
	if conn.LocalAddr().Network() == "udp" && addr == fmt.Sprintf("127.0.0.1:%d", info.DTLSPort) {
		checkUnpaddedDTLS(t, conn, relay, peer, info.DTLSPort)
	}
}

func checkUnpaddedDTLS(t *testing.T, conn, relay, peer net.PacketConn, port int) {
	t.Helper()
	// Pion starts ChannelBind asynchronously on the first write. Its client
	// pads ChannelData by default. Send a raw five-byte datagram to prove
	// this listener does not wait for another frame or stream padding.
	channels := relay.(interface {
		FindChannelNumberByAddr(net.Addr) (uint16, bool)
		IsChannelActive(uint16) bool
	})
	channel, ok := channels.FindChannelNumberByAddr(peer.LocalAddr())
	if !ok {
		t.Fatal("missing TURN channel")
	}
	deadline := time.Now().Add(2 * time.Second)
	for !channels.IsChannelActive(channel) {
		if time.Now().After(deadline) {
			t.Fatal("DTLS ChannelBind did not complete")
		}
		time.Sleep(time.Millisecond)
	}
	server := &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: port}
	data := []byte{byte(channel >> 8), byte(channel), 0, 1, 0xa5}
	if _, err := conn.WriteTo(data, server); err != nil {
		t.Fatal(err)
	}
	if err := peer.SetReadDeadline(deadline); err != nil {
		t.Fatal(err)
	}
	var buf [16]byte
	n, from, err := peer.ReadFrom(buf[:])
	if err != nil || n != 1 || buf[0] != 0xa5 || from.String() != relay.LocalAddr().String() {
		t.Fatalf("unexpected unpadded DTLS relay result: %d bytes, %v", n, err)
	}
}

func checkPacket(t *testing.T, src, dst net.PacketConn, payload string) {
	t.Helper()
	if err := dst.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
		t.Fatal(err)
	}
	if _, err := src.WriteTo([]byte(payload), dst.LocalAddr()); err != nil {
		t.Fatal(err)
	}
	var buf [128]byte
	n, from, err := dst.ReadFrom(buf[:])
	if err != nil {
		t.Fatal(err)
	}
	if from.String() != src.LocalAddr().String() || string(buf[:n]) != payload {
		t.Fatal("unexpected relay address or payload")
	}
}
