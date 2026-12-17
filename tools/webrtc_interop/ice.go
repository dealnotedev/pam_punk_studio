package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"time"

	"github.com/pion/ice/v4"
	"github.com/pion/logging"
)

// The standalone harness bypasses SDP, DTLS and SCTP. Candidate strings
// use ice.Candidate.Marshal, with no "a=candidate:" prefix.
type iceSignal struct {
	Ufrag      string   `json:"ufrag"`
	Password   string   `json:"password"`
	Candidates []string `json:"candidates"`
	Role       string   `json:"role"`
	Lite       bool     `json:"lite"`
}

type iceEchoReport struct {
	Network    string `json:"network"`
	TCPType    string `json:"tcpType,omitempty"`
	LocalPorts []int  `json:"localPorts"`
	Bytes      int    `json:"bytes"`
}

// Add deterministic latency to one real UDP socket. The other can be
// signaled later to test the peer's measured RTT and automatic renomination.
type delayedICEPath struct{ net.PacketConn }

func (p delayedICEPath) WriteTo(packet []byte, addr net.Addr) (int, error) {
	time.Sleep(40 * time.Millisecond)
	return p.PacketConn.WriteTo(packet, addr)
}

func runICE(ctx context.Context, in io.Reader, out io.Writer, mode string) error {
	return runICEAt(ctx, in, out, mode, net.IPv4(127, 0, 0, 1))
}

func runICEAt(ctx context.Context, in io.Reader, out io.Writer, mode string, ip net.IP) error {
	mdns := mode == "udp-mdns"
	if (mdns && (!ip.IsPrivate() || ip.To4() == nil)) || (!mdns && !ip.IsLoopback()) {
		return errors.New("mDNS requires a private IPv4 interface, other modes require loopback")
	}
	match := func(addr string) bool {
		return addr == ip.String() || (mdns && strings.HasSuffix(addr, ".local") && strings.Count(addr, ".") == 1)
	}
	network := ice.NetworkTypeUDP4
	local := iceSignal{Role: "controlled", Candidates: []string{}}
	logs := logging.NewDefaultLoggerFactory()
	logs.Writer = os.Stderr
	options := []ice.AgentOption{
		ice.WithLoggerFactory(logs),
		ice.WithIncludeLoopback(),
		ice.WithIPFilter(ip.Equal),
		ice.WithRemoteIPFilter(ip.Equal),
		ice.WithMulticastDNSMode(ice.MulticastDNSModeDisabled),
		ice.WithCandidateTypes([]ice.CandidateType{ice.CandidateTypeHost}),
	}
	switch mode {
	case "udp-mdns":
		options = append(options, ice.WithMulticastDNSMode(ice.MulticastDNSModeQueryAndGather))
	case "tcp-passive":
		network = ice.NetworkTypeTCP4
		mux, err := newTCPMux(ip)
		if err != nil {
			return err
		}
		defer mux.Close()
		options = append(options, ice.WithTCPMux(mux), ice.WithDisableActiveTCP())
	case "tcp-active":
		network = ice.NetworkTypeTCP4
		local.Role = "controlling"
	case "udp-controlling":
		local.Role = "controlling"
	case "udp-controlled":
	case "udp-lite":
		local.Lite = true
		options = append(options, ice.WithICELite(true))
	case "udp-renominate", "udp-auto":
		options = append(options, ice.WithRenomination(ice.DefaultNominationValueGenerator()))
	default:
		return fmt.Errorf("unknown ICE mode %q", mode)
	}
	options = append(options, ice.WithNetworkTypes([]ice.NetworkType{network}))
	agent, err := ice.NewAgentWithOptions(options...)
	if err != nil {
		return err
	}
	defer agent.Close()
	if err := gatherICE(ctx, agent, &local, mode); err != nil {
		return err
	}
	writer := json.NewEncoder(out)
	if err := writer.Encode(local); err != nil {
		return err
	}

	read := signalReader(ctx, in)
	var remote iceSignal
	if err := read(&remote); err != nil {
		return err
	}
	if remote.Ufrag == "" || remote.Password == "" || len(remote.Candidates) > 4 ||
		(remote.Lite && local.Role != "controlling" && !local.Lite) {
		return errors.New("invalid ICE description")
	}
	if err := agent.SetRemoteICELite(remote.Lite); err != nil {
		return err
	}
	for _, line := range remote.Candidates {
		c, err := ice.UnmarshalCandidate(line)
		if err != nil || !match(c.Address()) || c.NetworkType() != network ||
			c.Type() != ice.CandidateTypeHost || c.Component() != 1 || c.Port() < 1 {
			return errors.New("expected a host candidate on the requested network")
		}
		if err := agent.AddRemoteCandidate(c); err != nil {
			return err
		}
	}
	connect := agent.Accept
	if local.Role == "controlling" {
		connect = agent.Dial
	}
	conn, err := connect(ctx, remote.Ufrag, remote.Password)
	if err != nil {
		return err
	}
	if deadline, ok := ctx.Deadline(); ok {
		if err := conn.SetReadDeadline(deadline); err != nil {
			return err
		}
	}
	// Two lite peers never exchange connectivity checks. Synchronize the
	// echo explicitly so the first datagram cannot race AddRemoteCandidate.
	if local.Lite && remote.Lite {
		if err := writer.Encode(map[string]string{"type": "ready"}); err != nil {
			return err
		}
	}
	count := 1
	if mode == "udp-renominate" || mode == "udp-auto" {
		count = 2
	}
	report := iceEchoReport{Network: network.String()}
	var packet [1500]byte
	for round := range count {
		n, err := conn.Read(packet[:])
		if err != nil {
			return fmt.Errorf("read ICE packet: %w", err)
		}
		pair, err := agent.GetSelectedCandidatePair()
		if err != nil || pair == nil ||
			!match(pair.Local.Address()) || !match(pair.Remote.Address()) ||
			pair.Local.NetworkType() != network || pair.Remote.NetworkType() != network {
			return errors.New("expected a selected pair on the requested interface")
		}
		if round > 0 && report.LocalPorts[0] == pair.Local.Port() {
			return errors.New("renomination did not switch the selected pair")
		}
		report.TCPType = pair.Local.TCPType().String()
		report.LocalPorts = append(report.LocalPorts, pair.Local.Port())
		report.Bytes += n
		if _, err := conn.Write(packet[:n]); err != nil {
			return err
		}
	}
	if err := readDone(read); err != nil {
		return err
	}
	return writer.Encode(report)
}

func gatherICE(ctx context.Context, agent *ice.Agent, local *iceSignal, mode string) error {
	done := make(chan struct{})
	if err := agent.OnCandidate(func(c ice.Candidate) {
		if c == nil {
			close(done)
		}
	}); err != nil {
		return err
	}
	if err := agent.GatherCandidates(); err != nil {
		return err
	}
	select {
	case <-ctx.Done():
		return ctx.Err()
	case <-done:
	}
	if mode == "udp-renominate" || mode == "udp-auto" {
		// A second real UDP socket lets the controlling peer switch routes
		// without requiring a second network interface.
		conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
		if err != nil {
			return err
		}
		c, err := ice.NewCandidateHost(&ice.CandidateHostConfig{
			Network: "udp", Address: "127.0.0.1", Port: conn.LocalAddr().(*net.UDPAddr).Port,
			Component: 1, Foundation: "alternate", Priority: 2113929471,
		})
		if err == nil {
			var path net.PacketConn = conn
			if mode == "udp-auto" {
				path = delayedICEPath{conn}
			}
			err = agent.AddVirtualCandidate(c, path)
		}
		if err != nil {
			conn.Close()
			return err
		}
	}
	candidates, err := agent.GetLocalCandidates()
	if err != nil {
		return err
	}
	// Pion creates active TCP candidates in response to remote passive
	// candidates, after the initial gathering callback has completed.
	if len(candidates) == 0 && mode != "tcp-active" {
		return errors.New("Pion gathered no loopback candidates")
	}
	for _, c := range candidates {
		local.Candidates = append(local.Candidates, c.Marshal())
	}
	local.Ufrag, local.Password, err = agent.GetLocalUserCredentials()
	return err
}
