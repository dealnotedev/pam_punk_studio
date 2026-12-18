package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"time"

	"github.com/pion/logging"
	"github.com/pion/stun/v4"
	"github.com/pion/turn/v5"
)

// The parent process must run on this host, even when testing a real NIC.
// Do not accept DNS names or wildcard binds.
func localIPv4(address string) (net.IP, error) {
	if address == "127.0.0.1" {
		return net.IPv4(127, 0, 0, 1), nil
	}
	addr, err := netip.ParseAddr(address)
	if err != nil || !addr.Is4() || !(addr.IsGlobalUnicast() || addr.IsLinkLocalUnicast()) {
		return nil, errors.New("expected a local unicast IPv4 address")
	}
	addrs, err := net.InterfaceAddrs()
	if err != nil {
		return nil, err
	}
	for _, local := range addrs {
		if network, ok := local.(*net.IPNet); ok && network.IP.Equal(addr.AsSlice()) {
			return network.IP.To4(), nil
		}
	}
	return nil, errors.New("no local interface has the requested IPv4 address")
}

// Closing the parent's input pipe stops the helper. The deadline also works
// when stdin remains open for the lifetime of this process.
func serverContext(parent context.Context, in io.Reader) (context.Context, context.CancelFunc) {
	ctx, cancel := context.WithCancel(parent)
	go func() {
		_, _ = io.Copy(io.Discard, in)
		cancel()
	}()
	return ctx, cancel
}

type serverInfo struct {
	Port         int    `json:"port"`
	TCPPort      int    `json:"tcpPort,omitempty"`
	TLSPort      int    `json:"tlsPort,omitempty"`
	DTLSPort     int    `json:"dtlsPort,omitempty"`
	DTLSSHA256   string `json:"dtlsSha256,omitempty"`
	DTLSCASHA256 string `json:"dtlsCaSha256,omitempty"`
	CAPEM        string `json:"caPem,omitempty"`
	Username     string `json:"username,omitempty"`
	Password     string `json:"password,omitempty"`
}

func runSTUN(parent context.Context, in io.Reader, out io.Writer, ip net.IP, chain bool) error {
	conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
	if err != nil {
		return err
	}
	defer conn.Close()
	ctx, cancel := serverContext(parent, in)
	defer cancel()
	info := serverInfo{Port: conn.LocalAddr().(*net.UDPAddr).Port}
	if ip.IsLoopback() {
		tcp, secure, err := openStreams(&info)
		if err != nil {
			return err
		}
		defer tcp.Close()
		defer secure.Close()
		go serveSTUNStream(ctx, tcp)
		go serveSTUNStream(ctx, secure)
		datagrams, err := openDTLS(ctx, &info, chain, func(conn net.PacketConn) {
			_ = serveSTUNPackets(ctx, conn, ip)
		})
		if err != nil {
			return err
		}
		defer datagrams.Close()
	}
	if err := json.NewEncoder(out).Encode(info); err != nil {
		return err
	}
	return serveSTUNPackets(ctx, conn, ip)
}

func serveSTUNPackets(ctx context.Context, conn net.PacketConn, ip net.IP) error {
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer stop()

	var packet [2048]byte
	for {
		n, addr, err := conn.ReadFrom(packet[:])
		if err != nil {
			if ctx.Err() != nil {
				return nil
			}
			return err
		}
		remote, ok := addr.(*net.UDPAddr)
		if !ok || !remote.IP.Equal(ip) {
			continue
		}
		if response := bindingResponse(packet[:n], remote.IP, remote.Port); response != nil {
			if _, err := conn.WriteTo(response, remote); err != nil && ctx.Err() == nil {
				return err
			}
		}
	}
}

func bindingResponse(packet []byte, ip net.IP, port int) []byte {
	var req stun.Message
	if stun.Decode(packet, &req) != nil ||
		req.Type != stun.BindingRequest || int(req.Length)+20 != len(packet) ||
		(req.Contains(stun.AttrFingerprint) && stun.Fingerprint.Check(&req) != nil) {
		return nil
	}
	resp, err := stun.Build(&req, stun.BindingSuccess,
		stun.XORMappedAddress{IP: ip, Port: port}, stun.Fingerprint)
	if err != nil {
		return nil
	}
	return resp.Raw
}

func serveSTUNStream(ctx context.Context, listener net.Listener) {
	for {
		conn, err := listener.Accept()
		if err != nil {
			return
		}
		go func() {
			defer conn.Close()
			remote := conn.RemoteAddr().(*net.TCPAddr)
			if !remote.IP.Equal(net.IPv4(127, 0, 0, 1)) {
				return
			}
			stop := context.AfterFunc(ctx, func() { conn.Close() })
			defer stop()
			// STUN over a stream uses the length inside the STUN header.
			// Only ICE-TCP adds the RFC 4571 two-byte prefix.
			var packet [2048]byte
			for {
				if _, err := io.ReadFull(conn, packet[:20]); err != nil {
					return
				}
				n := int(binary.BigEndian.Uint16(packet[2:4])) + 20
				if n > len(packet) {
					return
				}
				if _, err := io.ReadFull(conn, packet[20:n]); err != nil {
					return
				}
				if response := bindingResponse(packet[:n], remote.IP, remote.Port); response != nil {
					if _, err := conn.Write(response); err != nil {
						return
					}
				}
			}
		}()
	}
}

func openStreams(info *serverInfo) (net.Listener, net.Listener, error) {
	identity, err := helperChain(net.IPv4(127, 0, 0, 1))
	if err != nil {
		return nil, nil, err
	}
	info.CAPEM = string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: identity.Certificate[1]}))
	identity.Certificate = identity.Certificate[:1]
	config := &tls.Config{MinVersion: tls.VersionTLS12, Certificates: []tls.Certificate{identity}}
	tcp, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, nil, err
	}
	secure, err := tls.Listen("tcp4", "127.0.0.1:0", config)
	if err != nil {
		tcp.Close()
		return nil, nil, err
	}
	info.TCPPort = tcp.Addr().(*net.TCPAddr).Port
	info.TLSPort = secure.Addr().(*net.TCPAddr).Port
	return tcp, secure, nil
}

// Each listener gets its own test CA. Return the leaf first and the CA
// second. No private keys are written to disk or sent to the client.
func helperChain(ip net.IP) (tls.Certificate, error) {
	caKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	now := time.Now()
	ca := &x509.Certificate{
		Subject:               pkix.Name{CommonName: "Pion interop test CA"},
		NotBefore:             now.Add(-time.Minute),
		NotAfter:              now.Add(time.Hour),
		BasicConstraintsValid: true,
		IsCA:                  true,
		MaxPathLenZero:        true,
		KeyUsage:              x509.KeyUsageCertSign,
	}
	root, err := x509.CreateCertificate(rand.Reader, ca, ca, &caKey.PublicKey, caKey)
	if err != nil {
		return tls.Certificate{}, err
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	leaf := &x509.Certificate{
		Subject:     pkix.Name{CommonName: "Pion interop test server"},
		NotBefore:   ca.NotBefore,
		NotAfter:    ca.NotAfter,
		IPAddresses: []net.IP{ip},
		KeyUsage:    x509.KeyUsageDigitalSignature,
		ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, leaf, ca, &key.PublicKey, caKey)
	if err != nil {
		return tls.Certificate{}, err
	}
	return tls.Certificate{Certificate: [][]byte{der, root}, PrivateKey: key}, nil
}

func runTURN(parent context.Context, in io.Reader, out io.Writer) error {
	ip := net.IPv4(127, 0, 0, 1)
	conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
	if err != nil {
		return err
	}
	defer conn.Close()
	const realm = "webrtc-interop.test"
	info := serverInfo{
		Port:     conn.LocalAddr().(*net.UDPAddr).Port,
		Username: rand.Text(),
		Password: rand.Text(),
	}
	tcp, secure, err := openStreams(&info)
	if err != nil {
		return err
	}
	defer tcp.Close()
	defer secure.Close()
	key := turn.GenerateAuthKey(info.Username, realm, info.Password)
	relay := &turn.RelayAddressGeneratorStatic{RelayAddress: ip, Address: ip.String()}
	allowPeer := func(_ net.Addr, peer net.IP) bool { return peer.Equal(ip) }
	logs := logging.NewDefaultLoggerFactory()
	logs.Writer = os.Stderr
	config := turn.ServerConfig{
		LoggerFactory: logs,
		Realm:         realm,
		AuthHandler: func(req *turn.RequestAttributes) (string, []byte, bool) {
			var source net.IP
			switch addr := req.SrcAddr.(type) {
			case *net.UDPAddr:
				source = addr.IP
			case *net.TCPAddr:
				source = addr.IP
			}
			if !source.Equal(ip) || req.Username != info.Username || req.Realm != realm {
				return "", nil, false
			}
			return info.Username, key, true
		},
		PacketConnConfigs: []turn.PacketConnConfig{{
			PacketConn:            conn,
			PermissionHandler:     allowPeer,
			RelayAddressGenerator: relay,
		}},
		ListenerConfigs: []turn.ListenerConfig{
			{Listener: tcp, PermissionHandler: allowPeer, RelayAddressGenerator: relay},
			{Listener: secure, PermissionHandler: allowPeer, RelayAddressGenerator: relay},
		},
	}
	server, err := turn.NewServer(config)
	if err != nil {
		return err
	}
	defer server.Close()
	ctx, cancel := serverContext(parent, in)
	defer cancel()
	datagrams, err := openDTLS(ctx, &info, false, func(client net.PacketConn) {
		// TURN's ListenerConfig wraps accepted connections in a stream
		// parser. DTLS preserves datagrams, including unpadded ChannelData.
		session := config
		session.ListenerConfigs = nil
		session.PacketConnConfigs = []turn.PacketConnConfig{{
			PacketConn: client, PermissionHandler: allowPeer, RelayAddressGenerator: relay,
		}}
		dtlsServer, err := turn.NewServer(session)
		if err != nil {
			return
		}
		defer dtlsServer.Close()
		<-ctx.Done()
	})
	if err != nil {
		return err
	}
	defer datagrams.Close()
	if err := json.NewEncoder(out).Encode(info); err != nil {
		return err
	}
	<-ctx.Done()
	return nil
}
