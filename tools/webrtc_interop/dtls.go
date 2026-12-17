package main

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"net"
	"os"
	"time"

	"github.com/pion/dtls/v3"
	dtlscurve "github.com/pion/dtls/v3/pkg/crypto/elliptic"
	dtlsnet "github.com/pion/dtls/v3/pkg/net"
	"github.com/pion/logging"
)

func dtlsIdentity(ip net.IP, chain bool) (tls.Certificate, error) {
	if chain {
		return helperChain(ip)
	}
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, err
	}
	now := time.Now()
	leaf := &x509.Certificate{
		Subject:   pkix.Name{CommonName: "Pion interop DTLS"},
		NotBefore: now.Add(-time.Minute), NotAfter: now.Add(time.Hour),
		IPAddresses: []net.IP{ip},
		KeyUsage:    x509.KeyUsageDigitalSignature,
		ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	der, err := x509.CreateCertificate(rand.Reader, leaf, leaf, &key.PublicKey, key)
	if err != nil {
		return tls.Certificate{}, err
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}, nil
}

func certificatePin(der []byte) string {
	digest := sha256.Sum256(der)
	return hex.EncodeToString(digest[:])
}

func openDTLS(ctx context.Context, info *serverInfo, chain bool, serve func(net.PacketConn)) (net.Listener, error) {
	ip := net.IPv4(127, 0, 0, 1)
	identity, err := dtlsIdentity(ip, chain)
	if err != nil {
		return nil, err
	}
	logs := logging.NewDefaultLoggerFactory()
	logs.Writer = os.Stderr
	options := []dtls.ServerOption{
		dtls.WithCertificates(identity),
		dtls.WithCipherSuites(dtls.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256),
		dtls.WithEllipticCurves(dtlscurve.P256),
		dtls.WithExtendedMasterSecret(dtls.RequireExtendedMasterSecret),
		dtls.WithLoggerFactory(logs),
	}
	if chain {
		// Force the DTLS Certificate message to span multiple records.
		options = append(options, dtls.WithMTU(512))
		info.DTLSCASHA256 = certificatePin(identity.Certificate[1])
	}
	listener, err := dtls.ListenWithOptions("udp4", &net.UDPAddr{IP: ip}, options...)
	if err != nil {
		return nil, err
	}
	info.DTLSSHA256 = certificatePin(identity.Certificate[0])
	info.DTLSPort = listener.Addr().(*net.UDPAddr).Port
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go func() {
				defer conn.Close()
				if !conn.RemoteAddr().(*net.UDPAddr).IP.Equal(ip) {
					return
				}
				handshake, cancel := context.WithTimeout(ctx, 5*time.Second)
				err := conn.(*dtls.Conn).HandshakeContext(handshake)
				cancel()
				if err == nil {
					serve(dtlsnet.PacketConnFromConn(conn))
				}
			}()
		}
	}()
	return listener, nil
}
