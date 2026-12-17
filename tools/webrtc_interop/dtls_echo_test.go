package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	"github.com/pion/dtls/v3"
	"github.com/pion/dtls/v3/pkg/crypto/signaturehash"
)

func echoOptions(t *testing.T, args ...string) dtlsEchoOptions {
	t.Helper()
	fs := flag.NewFlagSet("dtls", flag.ContinueOnError)
	var opts dtlsEchoOptions
	opts.register(fs)
	if err := fs.Parse(args); err != nil {
		t.Fatal(err)
	}
	return opts
}

func TestDTLSEchoSuites(t *testing.T) {
	suites := []dtls.CipherSuiteID{
		dtls.TLS_PSK_WITH_AES_128_CBC_SHA256,
		dtls.TLS_ECDHE_PSK_WITH_AES_128_CBC_SHA256,
	}
	for _, suite := range dtls.CipherSuites() {
		suites = append(suites, dtls.CipherSuiteID(suite.ID))
	}
	if len(suites) != 18 {
		t.Fatalf("check the Pion cipher suite list, got %d suites", len(suites))
	}
	for _, suite := range suites {
		t.Run(suite.String(), func(t *testing.T) {
			checkDTLSEcho(t, false, "-dtls", "server", "-suite", fmt.Sprintf("%#x", uint16(suite)), "-mtu", "256", "-alpn", "test")
		})
	}
}

func TestDTLSEchoModes(t *testing.T) {
	for _, tc := range []struct {
		name   string
		mutual bool
		flags  string
	}{
		{"P384", true, "-dtls client -cert ecdsa384 -curve p384 -mtu 256"},
		{"Ed25519", true, "-dtls server -curve x25519 -cert ed25519 -no-cookie"},
		{"ClientCID", true, "-dtls client -cid 8 -alpn transfer"},
		{"NoEMS", false, "-dtls server -no-ems"},
		{"ServerCID", false, "-dtls server -cid 8"},
		{"CertificateResume", false, "-dtls server -resume -alpn transfer"},
		{"ClientResume", false, "-dtls client -resume -alpn transfer"},
		{"PSKResume", false, "-dtls client -suite 0x00a8 -resume -alpn transfer"},
		{"DifferentRSASignatures", true, "-dtls server -suite 0xc02f -peer-signature 0x0601 -mtu 256"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			checkDTLSEcho(t, tc.mutual, strings.Fields(tc.flags)...)
		})
	}
}

func TestDTLSEchoSignatures(t *testing.T) {
	for _, role := range []string{"server", "client"} {
		for _, scheme := range []uint16{0x0403, 0x0503, 0x0603, 0x0807, 0x0401, 0x0501, 0x0601} {
			t.Run(fmt.Sprintf("%s/%04x", role, scheme), func(t *testing.T) {
				suite := "0xc02b"
				if scheme&0xff == 1 {
					suite = "0xc02f"
				}
				checkDTLSEcho(t, true, "-dtls", role, "-suite", suite, "-signature", fmt.Sprintf("0x%04x", scheme))
			})
		}
	}
}

// Pion v3.1.16 advertises PSS, but select_13.go skips it for DTLS 1.2
// signing. Exercise verification separately against an external signer.
func TestDTLSEchoPSSVerificationOnly(t *testing.T) {
	client, err := newDTLSEcho(echoOptions(t, "-dtls", "client", "-suite", "0xc02f", "-signature", "0x0804"))
	if err != nil {
		t.Fatal(err)
	}
	for _, scheme := range []tls.SignatureScheme{tls.PSSWithSHA256, tls.PSSWithSHA384, tls.PSSWithSHA512} {
		algorithms, err := signaturehash.ParseSignatureSchemes([]tls.SignatureScheme{scheme}, false)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := signaturehash.SelectSignatureScheme(algorithms, client.identity.PrivateKey); err == nil {
			t.Fatalf("Pion now signs with %v in DTLS 1.2, extend the mutual authentication matrix", scheme)
		}
	}
}

func TestDTLSEchoSRTP(t *testing.T) {
	for _, role := range []string{"server", "client"} {
		for profile := 1; profile <= 8; profile++ {
			t.Run(fmt.Sprintf("%s/%d", role, profile), func(t *testing.T) {
				checkDTLSEcho(t, true, "-dtls", role, "-srtp", fmt.Sprint(profile))
			})
		}
	}
}

func checkDTLSEcho(t *testing.T, mutual bool, args ...string) {
	t.Helper()
	opts := echoOptions(t, args...)
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	in, send := io.Pipe()
	defer send.Close()
	out, receive := io.Pipe()
	defer out.Close()
	stopped := make(chan error, 1)
	go func() {
		err := runDTLS(ctx, in, receive, opts)
		in.CloseWithError(err)
		receive.CloseWithError(err)
		stopped <- err
	}()
	read, write := json.NewDecoder(out), json.NewEncoder(send)
	other := opts
	other.noCookie = false
	other.peerSignature = 0
	other.role = "client"
	if opts.role == "client" {
		other.role = "server"
	}
	peer, err := newDTLSEcho(other)
	if err != nil {
		t.Fatal(err)
	}
	var first dtlsSignal
	var previous []byte
	for round := 1; round <= 2; round++ {
		var hello dtlsSignal
		if err := read.Decode(&hello); err != nil {
			t.Fatal(err)
		}
		if hello.Round != round || hello.Port < 1 || hello.Port > 65535 || (hello.PSK != "") != (peer.psk != nil) {
			t.Fatal("unexpected DTLS helper description")
		}
		if round == 1 {
			first = hello
		} else if first.SHA256 != hello.SHA256 || first.PSK != hello.PSK {
			t.Fatal("helper changed its identity during resumption")
		}
		if hello.PSK != "" {
			peer.psk, err = base64.StdEncoding.DecodeString(hello.PSK)
			if err != nil || len(peer.psk) != 32 || hello.SHA256 != "" {
				t.Fatal("expected a 32-byte PSK and no certificate")
			}
		}
		ip := net.IPv4(127, 0, 0, 1)
		udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
		if err != nil {
			t.Fatal(err)
		}
		defer udp.Close()
		reply := peer.signal(udp.LocalAddr().(*net.UDPAddr).Port, round)
		reply.PSK = ""
		if !mutual {
			if peer.role == "client" {
				reply.SHA256 = ""
			} else {
				hello.SHA256 = ""
			}
		}
		if err := write.Encode(reply); err != nil {
			t.Fatal(err)
		}
		socket := &dtlsEchoSocket{PacketConn: udp, peer: &net.UDPAddr{IP: ip, Port: hello.Port}, cidLength: opts.cid}
		conn, err := peer.connect(socket, hello.SHA256)
		if err != nil {
			t.Fatal(err)
		}
		defer conn.Close()
		if err := conn.HandshakeContext(ctx); err != nil {
			select {
			case helperErr := <-stopped:
				t.Fatalf("handshake failed: %v (helper: %v)", err, helperErr)
			default:
				t.Fatal(err)
			}
		}
		state, ok := conn.ConnectionState()
		if !ok || uint(state.CipherSuiteID) != opts.suite || state.NegotiatedProtocol != opts.alpn {
			t.Fatal("unexpected negotiated parameters")
		}
		if mutual && len(state.PeerCertificates) == 0 {
			t.Fatal("peer certificate missing")
		}
		exporter, err := state.ExportKeyingMaterial("EXTRACTOR-dtls", nil, 32)
		if err != nil {
			t.Fatal(err)
		}
		packet := []byte{0, 0x17, 0xff, byte(round), 0}
		deadline, _ := ctx.Deadline()
		if err := conn.SetDeadline(deadline); err != nil {
			t.Fatal(err)
		}
		if _, err := conn.Write(packet); err != nil {
			t.Fatal(err)
		}
		var echo [64]byte
		n, err := conn.Read(echo[:])
		if err != nil || !bytes.Equal(echo[:n], packet) {
			t.Fatalf("bad DTLS echo: %v", err)
		}
		var result dtlsEchoResult
		if err := read.Decode(&result); err != nil {
			t.Fatal(err)
		}
		profile, negotiated := conn.SelectedSRTPProtectionProfile()
		mki, haveMKI := conn.RemoteSRTPMasterKeyIdentifier()
		if uint(result.SRTP) != opts.srtp || uint16(profile) != result.SRTP ||
			negotiated != (opts.srtp > 0) || haveMKI != negotiated || !bytes.Equal(result.MKI, mki) ||
			(negotiated && !bytes.Equal(mki, []byte{1, 2, 3, 4})) {
			t.Fatalf("unexpected SRTP parameters: profile=%d MKI=%x", result.SRTP, result.MKI)
		}
		if result.Round != round || result.Bytes != n || result.ALPN != opts.alpn || uint(result.Suite) != opts.suite ||
			uint(result.PeerSignature) != opts.peerSignature ||
			!bytes.Equal(result.Exporter, exporter) || bytes.Equal(exporter, previous) ||
			result.Resumed != (round == 2) || result.CID != (opts.cid > 0) {
			t.Fatalf("unexpected DTLS result in round %d (suite=%#x, resumed=%v, cid=%v)", round, result.Suite, result.Resumed, result.CID)
		}
		previous = exporter
		if err := write.Encode(control{Type: "done"}); err != nil {
			t.Fatal(err)
		}
		conn.Close()
		if !opts.resume {
			break
		}
	}
	if err := <-stopped; err != nil {
		t.Fatal(err)
	}
}

func TestDTLSEchoValidation(t *testing.T) {
	for _, args := range []string{
		"-dtls both", "-dtls client -no-cookie", "-dtls server -cid 256", "-dtls client -mtu 0",
		"-dtls server -suite 0x1c02b", "-dtls server -suite 0xffff", "-dtls server -curve unknown",
		"-dtls server -cert rsa", "-dtls client -suite 0x00a8 -cert ed25519", "-dtls server -resume -cid 8",
		"-dtls server -signature 0x0401", "-dtls client -signature 0x10403", "-dtls server -srtp 9",
		"-dtls server -suite 0x00a8 -signature 0x0403",
		"-dtls client -suite 0xc02f -peer-signature 0x0804", "-dtls server -peer-signature 0x0806",
	} {
		if _, err := newDTLSEcho(echoOptions(t, strings.Fields(args)...)); err == nil {
			t.Errorf("accepted %s", args)
		}
	}
	client, err := newDTLSEcho(echoOptions(t, "-dtls", "client"))
	if err != nil {
		t.Fatal(err)
	}
	if _, err := client.options(""); err == nil {
		t.Fatal("accepted an unpinned DTLS server")
	}
}

func TestDTLSEchoRejectsWrongPeerPin(t *testing.T) {
	for _, role := range []string{"client", "server"} {
		t.Run(role, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
			defer cancel()
			ip := net.IPv4(127, 0, 0, 1)
			endpoint := func(role string) (*dtlsEcho, *dtlsEchoSocket) {
				echo, err := newDTLSEcho(echoOptions(t, "-dtls", role))
				if err != nil {
					t.Fatal(err)
				}
				udp, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { udp.Close() })
				return echo, &dtlsEchoSocket{PacketConn: udp}
			}
			client, a := endpoint("client")
			server, b := endpoint("server")
			a.peer, b.peer = b.LocalAddr().(*net.UDPAddr), a.LocalAddr().(*net.UDPAddr)
			connect := func(e *dtlsEcho, socket *dtlsEchoSocket, peer *dtlsEcho) *dtls.Conn {
				pin := certificatePin(peer.identity.Certificate[0])
				if e.role == role {
					pin = strings.Repeat("0", 64)
				}
				conn, err := e.connect(socket, pin)
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { conn.Close() })
				return conn
			}
			check, peer := connect(client, a, server), connect(server, b, client)
			if role == "server" {
				check, peer = peer, check
			}
			done := make(chan error, 1)
			go func() { done <- peer.HandshakeContext(ctx) }()
			err := check.HandshakeContext(ctx)
			cancel()
			if err == nil || !strings.Contains(err.Error(), "pin mismatch") || <-done == nil {
				t.Fatalf("expected a pin mismatch during the %s handshake, got %v", role, err)
			}
		})
	}
}
