package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"sync"
	"time"

	"github.com/pion/dtls/v3"
	"github.com/pion/dtls/v3/pkg/crypto/elliptic"
	"github.com/pion/ice/v4"
	"github.com/pion/logging"
	"github.com/pion/webrtc/v4"
)

type peer struct {
	role     string
	pc       *webrtc.PeerConnection
	dc       *webrtc.DataChannel
	opened   chan struct{}
	incoming chan webrtc.DataChannelMessage
	address  net.IP
	protocol webrtc.ICEProtocol
	selected *iceReport
}

type iceReport struct {
	Role       string `json:"role"`
	Protocol   string `json:"protocol"`
	LocalType  string `json:"localType"`
	RemoteType string `json:"remoteType"`
	Loopback   bool   `json:"loopback"`
}

// Only connections originating on the chosen interface can reach the mux.
type localListener struct{ net.Listener }

func (l localListener) Accept() (net.Conn, error) {
	for {
		conn, err := l.Listener.Accept()
		if err != nil {
			return nil, err
		}
		if conn.RemoteAddr().(*net.TCPAddr).IP.Equal(l.Addr().(*net.TCPAddr).IP) {
			return conn, nil
		}
		conn.Close()
	}
}

func newTCPMux(ip net.IP) (ice.TCPMux, error) {
	listener, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: ip})
	if err != nil {
		return nil, err
	}
	logs := logging.NewDefaultLoggerFactory()
	logs.Writer = os.Stderr
	return ice.NewTCPMuxDefault(ice.TCPMuxParams{
		Listener: localListener{listener}, Logger: logs.NewLogger("ice"),
		FirstStunBindTimeout: 2 * time.Second,
	}), nil
}

func newPeer(ctx context.Context, fail context.CancelCauseFunc, role string, address net.IP, mux ice.TCPMux) (*peer, error) {
	return newPeerMode(ctx, fail, role, address, mux, "")
}

func newPeerMode(ctx context.Context, fail context.CancelCauseFunc, role string, address net.IP, mux ice.TCPMux, mode string) (*peer, error) {
	if mode != "" && mode != "remote" && mode != "dart" {
		return nil, errors.New("unknown receiver DCEP mode")
	}
	var settings webrtc.SettingEngine
	protocol := webrtc.ICEProtocolUDP
	if mux == nil {
		settings.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	} else {
		protocol = webrtc.ICEProtocolTCP
		settings.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeTCP4})
		settings.SetICETCPMux(mux)
		settings.DisableActiveTCP(role == "receiver")
	}
	settings.SetIncludeLoopbackCandidate(address.IsLoopback())
	settings.SetIPFilter(address.Equal)
	settings.SetRemoteIPFilter(address.Equal)
	settings.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
	p, err := openPeer(ctx, fail, role, mode, settings, nil)
	if err != nil {
		return nil, err
	}
	p.address, p.protocol = address, protocol
	return p, nil
}

func openPeer(ctx context.Context, fail context.CancelCauseFunc, role, mode string, settings webrtc.SettingEngine, servers []webrtc.ICEServer) (*peer, error) {
	settings.SetDTLSCipherSuites(dtls.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256)
	settings.SetDTLSEllipticCurves(elliptic.P256)
	settings.SetDTLSExtendedMasterSecret(dtls.RequireExtendedMasterSecret)
	if err := settings.SetAnsweringDTLSRole(webrtc.DTLSRoleServer); err != nil {
		return nil, err
	}

	api := webrtc.NewAPI(
		webrtc.WithSettingEngine(settings),
		webrtc.WithMediaEngine(nil),
		webrtc.WithInterceptorRegistry(nil),
	)
	pc, err := api.NewPeerConnection(webrtc.Configuration{ICEServers: servers})
	if err != nil {
		return nil, err
	}
	p := &peer{
		role: role, pc: pc,
		opened:   make(chan struct{}),
		incoming: make(chan webrtc.DataChannelMessage, windowBytes/chunkBytes),
	}
	var once sync.Once
	attach := func(dc *webrtc.DataChannel) {
		once.Do(func() {
			p.dc = dc
			dc.OnMessage(func(message webrtc.DataChannelMessage) {
				select {
				case p.incoming <- message:
				case <-ctx.Done():
				}
			})
			dc.OnError(func(err error) { fail(err) })
			dc.OnClose(func() { fail(errors.New("data channel closed early")) })
			dc.OnOpen(func() { close(p.opened) })
		})
	}
	if mode == "dart" {
		// A negotiated stream reserves the application section in the offer.
		// Only a real in-band OPEN for stream 1 can activate the receiver.
		if _, err = pc.CreateDataChannel("bootstrap", &webrtc.DataChannelInit{
			Negotiated: new(true), ID: new(uint16(0)),
		}); err == nil {
			pc.OnDataChannel(attach)
		}
	} else {
		init := &webrtc.DataChannelInit{
			Negotiated: new(mode == ""), Ordered: new(true), ID: new(uint16(0)),
		}
		if mode != "" {
			init.Protocol = new("pam-punk/1")
		}
		var dc *webrtc.DataChannel
		dc, err = pc.CreateDataChannel("transfer", init)
		if err == nil {
			attach(dc)
		}
	}
	if err != nil {
		_ = pc.Close()
		return nil, err
	}
	pc.OnConnectionStateChange(func(state webrtc.PeerConnectionState) {
		if state == webrtc.PeerConnectionStateFailed {
			fail(errors.New("peer connection failed"))
		}
	})
	return p, nil
}

func gather(ctx context.Context, local *peer, description webrtc.SessionDescription) (*webrtc.SessionDescription, error) {
	complete := webrtc.GatheringCompletePromise(local.pc)
	if err := local.pc.SetLocalDescription(description); err != nil {
		return nil, err
	}
	select {
	case <-ctx.Done():
		return nil, context.Cause(ctx)
	case <-complete:
	}
	return local.pc.LocalDescription(), nil
}

// The test signals only the two complete descriptions, just like the receiver page.
func signal(ctx context.Context, local, remote *peer, description webrtc.SessionDescription) (string, error) {
	sdp, err := gather(ctx, local, description)
	if err != nil {
		return "", err
	}
	return sdp.SDP, remote.pc.SetRemoteDescription(*sdp)
}

func (p *peer) waitOpen(ctx context.Context) error {
	select {
	case <-ctx.Done():
		return context.Cause(ctx)
	case <-p.opened:
	}
	transport := p.pc.SCTP().Transport().ICETransport()
	pair, err := transport.GetSelectedCandidatePair()
	if err != nil {
		return err
	}
	if pair == nil || pair.Local == nil || pair.Remote == nil ||
		!p.address.Equal(net.ParseIP(pair.Local.Address)) ||
		!p.address.Equal(net.ParseIP(pair.Remote.Address)) ||
		pair.Local.Protocol != p.protocol || pair.Remote.Protocol != p.protocol {
		return fmt.Errorf("expected a %s ICE pair on the selected local IPv4", p.protocol)
	}
	p.selected = &iceReport{
		Role: transport.Role().String(), Protocol: pair.Local.Protocol.String(),
		LocalType: pair.Local.Typ.String(), RemoteType: pair.Remote.Typ.String(),
		Loopback: p.address.IsLoopback(),
	}
	return nil
}

func connect(ctx context.Context, sender, receiver *peer) (offerSDP, answerSDP string, err error) {
	offer, err := receiver.pc.CreateOffer(nil)
	if err != nil {
		return "", "", err
	}
	offerSDP, err = signal(ctx, receiver, sender, offer)
	if err != nil {
		return "", "", fmt.Errorf("signal offer: %w", err)
	}
	answer, err := sender.pc.CreateAnswer(nil)
	if err != nil {
		return "", "", err
	}
	answerSDP, err = signal(ctx, sender, receiver, answer)
	if err != nil {
		return "", "", fmt.Errorf("signal answer: %w", err)
	}
	for _, p := range []*peer{sender, receiver} {
		if err := p.waitOpen(ctx); err != nil {
			return "", "", err
		}
	}
	return offerSDP, answerSDP, nil
}
