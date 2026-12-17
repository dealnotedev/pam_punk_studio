package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"net"
	"os"
	"testing"

	"github.com/pion/ice/v4"
	"github.com/pion/stun/v4"
)

var iceVectorsOut = flag.String("ice-vectors-out", "", "write generated ICE vectors to this file for review")

// Keep this independent of live interfaces, clocks and credentials. Pion
// computes all foundations, priorities, integrity tags and fingerprints.
func TestPionICEVectors(t *testing.T) {
	var vectors struct {
		Candidates []string `json:"candidates"`
		Request    []byte   `json:"request"`
		Success    []byte   `json:"success"`
	}
	add := func(c ice.Candidate, err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
		raw := c.Marshal()
		parsed, err := ice.UnmarshalCandidate(raw)
		if err != nil || parsed.Marshal() != raw || parsed.Priority() != c.Priority() || parsed.Foundation() != c.Foundation() {
			t.Fatalf("Pion candidate round trip failed for %q: %v", raw, err)
		}
		vectors.Candidates = append(vectors.Candidates, raw)
	}
	for _, addr := range []string{"192.0.2.1", "2001:db8::1"} {
		add(ice.NewCandidateHost(&ice.CandidateHostConfig{
			Network: "udp", Address: addr, Component: 1, Port: 49000,
		}))
		add(ice.NewCandidateHost(&ice.CandidateHostConfig{
			Network: "tcp", Address: addr, Component: 1, Port: 9, TCPType: ice.TCPTypeActive,
		}))
		add(ice.NewCandidateHost(&ice.CandidateHostConfig{
			Network: "tcp", Address: addr, Component: 1, Port: 49001, TCPType: ice.TCPTypePassive,
		}))
	}
	mapped, err := ice.NewCandidatePeerReflexive(&ice.CandidatePeerReflexiveConfig{
		Network: "udp", Address: "2001:db8:2::5", Component: 1, Port: 50123,
		RelAddr: "2001:db8::1", RelPort: 49000,
	})
	add(mapped, err)
	// Attribute order follows pion/ice's controlling sendNominationRequest.
	integrity := stun.NewShortTermIntegrity("publicTestCredential0001")
	request := stun.MustBuild(stun.BindingRequest,
		stun.NewTransactionIDSetter([12]byte([]byte("PionIceCheck"))),
		stun.NewUsername("answer:offer"), ice.UseCandidate(),
		ice.AttrControlling(0xfedcba9876543210), ice.PriorityAttr(mapped.Priority()),
		ice.Nomination(7), integrity, stun.Fingerprint)
	success := stun.MustBuild(request, stun.BindingSuccess,
		stun.XORMappedAddress{IP: net.ParseIP(mapped.Address()), Port: mapped.Port()},
		integrity, stun.Fingerprint)
	vectors.Request, vectors.Success = request.Raw, success.Raw
	data, err := json.MarshalIndent(vectors, "", "  ")
	if err != nil {
		t.Fatal(err)
	}
	data = append(data, '\n')
	if *iceVectorsOut != "" {
		if err := os.WriteFile(*iceVectorsOut, data, 0644); err != nil {
			t.Fatal(err)
		}
		return
	}
	want, err := os.ReadFile("../../packages/pam_punk_webrtc/test/fixtures/pion/ice.json")
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(data, want) {
		t.Fatalf("Pion ICE vectors changed. Review the generated fixture:\n%s", data)
	}
}
