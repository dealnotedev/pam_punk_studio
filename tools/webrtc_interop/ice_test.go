package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net"
	"testing"
	"time"

	"github.com/pion/ice/v4"
)

func TestStandaloneICE(t *testing.T) {
	for _, mode := range []string{"tcp-passive", "tcp-active", "udp-controlling", "udp-controlled", "udp-lite", "udp-renominate"} {
		t.Run(mode, func(t *testing.T) { checkICE(t, mode) })
	}
}

func checkICE(t *testing.T, mode string) {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 8*time.Second)
	defer cancel()
	in, parent := io.Pipe()
	defer parent.Close()
	reader, out := io.Pipe()
	defer reader.Close()
	stopped := make(chan error, 1)
	go func() {
		err := runICE(ctx, in, out, mode)
		out.CloseWithError(err)
		in.CloseWithError(err)
		stopped <- err
	}()
	read, write := json.NewDecoder(reader), json.NewEncoder(parent)
	var offer iceSignal
	if err := read.Decode(&offer); err != nil {
		t.Fatal(err)
	}
	ip := net.IPv4(127, 0, 0, 1)
	network := ice.NetworkTypeUDP4
	options := []ice.AgentOption{
		ice.WithIPFilter(ip.Equal), ice.WithRemoteIPFilter(ip.Equal), ice.WithIncludeLoopback(),
		ice.WithMulticastDNSMode(ice.MulticastDNSModeDisabled),
		ice.WithCandidateTypes([]ice.CandidateType{ice.CandidateTypeHost}),
	}
	switch mode {
	case "tcp-active":
		if len(offer.Candidates) != 0 {
			t.Fatal("active TCP should wait for remote passive candidates")
		}
		mux, err := newTCPMux(ip)
		if err != nil {
			t.Fatal(err)
		}
		defer mux.Close()
		network = ice.NetworkTypeTCP4
		options = append(options, ice.WithTCPMux(mux), ice.WithDisableActiveTCP())
	case "tcp-passive":
		network = ice.NetworkTypeTCP4
	case "udp-controlling":
		options = append(options, ice.WithICELite(true))
	case "udp-renominate":
		options = append(options, ice.WithRenomination(ice.DefaultNominationValueGenerator()))
	}
	agent, err := ice.NewAgentWithOptions(append(options, ice.WithNetworkTypes([]ice.NetworkType{network}))...)
	if err != nil {
		t.Fatal(err)
	}
	defer agent.Close()
	answer := iceSignal{Lite: mode == "udp-controlling", Candidates: []string{}}
	if offer.Lite != (mode == "udp-lite") {
		t.Fatal("wrong ICE-lite signal")
	}
	if err := agent.SetRemoteICELite(offer.Lite); err != nil {
		t.Fatal(err)
	}
	clientMode := "udp-controlled"
	if mode == "tcp-passive" {
		clientMode = "tcp-active"
	}
	if err := gatherICE(ctx, agent, &answer, clientMode); err != nil {
		t.Fatal(err)
	}
	if err := write.Encode(answer); err != nil {
		t.Fatal(err)
	}
	var remotes []ice.Candidate
	for _, line := range offer.Candidates {
		c, err := ice.UnmarshalCandidate(line)
		if err != nil {
			t.Fatal(err)
		}
		if err := agent.AddRemoteCandidate(c); err != nil {
			t.Fatal(err)
		}
		remotes = append(remotes, c)
	}
	connect := agent.Dial
	if offer.Role == "controlling" {
		connect = agent.Accept
	}
	conn, err := connect(ctx, offer.Ufrag, offer.Password)
	if err != nil {
		t.Fatal(err)
	}
	deadline, _ := ctx.Deadline()
	if err := conn.SetReadDeadline(deadline); err != nil {
		t.Fatal(err)
	}
	roundtrip := func(data []byte) {
		t.Helper()
		if _, err := conn.Write(data); err != nil {
			t.Fatal(err)
		}
		var packet [1500]byte
		n, err := conn.Read(packet[:])
		if err != nil {
			t.Fatal(err)
		}
		if !bytes.Equal(packet[:n], data) {
			t.Fatal("ICE echo payload mismatch")
		}
	}
	roundtrip([]byte{23, 1, 2, 3, 4})
	expected := 5
	if mode == "udp-renominate" {
		if len(remotes) != 2 {
			t.Fatal("expected two UDP routes")
		}
		pair, err := agent.GetSelectedCandidatePair()
		if err != nil || pair == nil {
			t.Fatal("missing initial selected pair")
		}
		for _, c := range remotes {
			if c.Port() == pair.Remote.Port() {
				continue
			}
			if err := agent.RenominateCandidate(pair.Local, c); err != nil {
				t.Fatal(err)
			}
			for {
				next, err := agent.GetSelectedCandidatePair()
				if err == nil && next != nil && next.Remote.Port() == c.Port() {
					break
				}
				select {
				case <-ctx.Done():
					t.Fatal("Pion did not switch the selected pair")
				case <-time.After(5 * time.Millisecond):
				}
			}
		}
		roundtrip([]byte{23, 5, 6})
		expected += 3
	}
	if err := write.Encode(control{Type: "done"}); err != nil {
		t.Fatal(err)
	}
	var report iceEchoReport
	if err := read.Decode(&report); err != nil {
		t.Fatal(err)
	}
	if report.Bytes != expected || report.Network != network.String() ||
		(network == ice.NetworkTypeTCP4 && mode != "tcp-"+report.TCPType) {
		t.Fatalf("unexpected report: %+v", report)
	}
	if err := <-stopped; err != nil {
		t.Fatal(err)
	}
}
