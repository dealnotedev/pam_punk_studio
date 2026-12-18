package main

import (
	"context"
	"errors"
	"net"
	"testing"
	"time"

	"github.com/pion/stun/v4"
	"github.com/pion/turn/v5"
)

// This exercises the pinned client's actual Allocate behavior. The presence
// of CodeTryAlternate in pion/stun alone does not imply redirect support.
func TestPionTURNAlternate(t *testing.T) {
	for _, stage := range []string{"initial", "authenticated"} {
		t.Run(stage, func(t *testing.T) {
			ip := net.IPv4(127, 0, 0, 1)
			bind := func() *net.UDPConn {
				t.Helper()
				conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: ip})
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { conn.Close() })
				return conn
			}
			origin, alternate := bind(), bind()
			const user, password, realm = "fixture", "publicTestCredential0001", "turn.example"
			key := stun.NewLongTermIntegrity(user, realm, password)
			client, err := turn.NewClient(&turn.ClientConfig{
				TURNServerAddr: origin.LocalAddr().String(), Conn: bind(),
				Username: user, Password: password,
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
			result := make(chan error, 1)
			go func() {
				relay, err := client.AllocateWithContext(ctx)
				if relay != nil {
					relay.Close()
				}
				result <- err
			}()
			if err := origin.SetReadDeadline(time.Now().Add(2 * time.Second)); err != nil {
				t.Fatal(err)
			}
			reply := func(signed bool, attrs ...stun.Setter) {
				t.Helper()
				var data [1500]byte
				n, from, err := origin.ReadFromUDP(data[:])
				if err != nil {
					t.Fatal(err)
				}
				var request stun.Message
				if stun.Decode(data[:n], &request) != nil || request.Type != stun.NewType(stun.MethodAllocate, stun.ClassRequest) ||
					request.Contains(stun.AttrUsername) != signed || (signed && key.Check(&request) != nil) {
					t.Fatal("unexpected Allocate request")
				}
				setters := []stun.Setter{&request, stun.NewType(stun.MethodAllocate, stun.ClassErrorResponse)}
				response := stun.MustBuild(append(append(setters, attrs...), stun.Fingerprint)...)
				if _, err := origin.WriteToUDP(response.Raw, from); err != nil {
					t.Fatal(err)
				}
			}
			target := &stun.AlternateServer{IP: ip, Port: alternate.LocalAddr().(*net.UDPAddr).Port}
			if stage == "authenticated" {
				reply(false, stun.CodeUnauthorized, stun.NewRealm(realm), stun.NewNonce("first"))
				reply(true, stun.CodeTryAlternate, target, key)
				var response *stun.TurnError
				if err := <-result; !errors.As(err, &response) || response.ErrorCodeAttr.Code != stun.CodeTryAlternate {
					t.Fatalf("expected TURN 300, got %v", err)
				}
			} else {
				reply(false, stun.CodeTryAlternate, target)
				if err := <-result; !errors.Is(err, stun.ErrAttributeNotFound) {
					t.Fatalf("expected missing authentication challenge, got %v", err)
				}
			}
			if err := alternate.SetReadDeadline(time.Now().Add(30 * time.Millisecond)); err != nil {
				t.Fatal(err)
			}
			var packet [1500]byte
			var timeout net.Error
			if _, _, err := alternate.ReadFromUDP(packet[:]); !errors.As(err, &timeout) || !timeout.Timeout() {
				t.Fatalf("expected no datagrams at the alternate server, got %v", err)
			}
		})
	}
}
