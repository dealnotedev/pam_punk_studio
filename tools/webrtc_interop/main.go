// Command webrtc-interop runs the Pion reference peers and phone test sender.
package main

import (
	"context"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	ossignal "os/signal"
	"time"
)

func main() {
	size := flag.Int("size", 1<<20, "synthetic payload size in bytes (1 byte to 48 MiB)")
	path := flag.String("file", "", "stream a local file instead of a synthetic payload")
	sendFile := flag.String("send-file", "", "send one test MP4 to a phone via a private QR invitation")
	origin := flag.String("origin", "https://dealnote.dev", "trusted receiver origin for -send-file")
	invitationJSON := flag.Bool("invitation-json", false, "write the secret invitation to a private automation pipe instead of displaying a QR code")
	output := flag.String("fixtures", "", "write sanitized SDP and a fixed synthetic transfer to a directory")
	sdpMode := flag.Bool("sdp", false, "read base64 JSON strings and report Pion SDP parsing results")
	receiver := flag.Bool("receiver", false, "receive from an external sender using JSON lines for signaling")
	receiverDCEP := flag.String("receiver-dcep", "", "DCEP channel opener for -receiver (dart or remote)")
	dcMode := flag.String("datachannel", "", "standalone Pion DataChannel echo on loopback (accept, dial or negotiated)")
	var dtlsMode dtlsEchoOptions
	dtlsMode.register(flag.CommandLine)
	var sctpMode sctpEchoOptions
	sctpMode.register(flag.CommandLine)
	iceMode := flag.String("ice", "", "standalone ICE echo: tcp-passive, tcp-active, udp-controlling, udp-controlled, udp-lite, udp-mdns, udp-auto or udp-renominate")
	tcp := flag.Bool("tcp", false, "use passive ICE-TCP for -receiver")
	stunServer := flag.Bool("stun", false, "serve Pion STUN Binding over UDP and, on loopback, TCP, TLS and DTLS")
	stunChain := flag.Bool("stun-chain", false, "serve loopback STUN with a fragmented DTLS certificate chain")
	turnServer := flag.Bool("turn", false, "serve authenticated Pion TURN over UDP, TCP, TLS and DTLS on loopback until stdin closes or the deadline expires")
	address := flag.String("interface", "127.0.0.1", "local IPv4 for both endpoints in -receiver, -ice udp-mdns or -stun mode")
	timeout := flag.Duration("timeout", 30*time.Second, "deadline for negotiation and transfer")
	flag.Parse()
	explicitTimeout := false
	var modes int
	stunMode := *stunServer || *stunChain
	if stunMode {
		modes++
	}
	if *stunChain && *address != "127.0.0.1" {
		fmt.Fprintln(os.Stderr, "-stun-chain requires loopback.")
		os.Exit(2)
	}
	flag.Visit(func(f *flag.Flag) {
		if (f.Name == "file" || f.Name == "send-file" || f.Name == "fixtures" || f.Name == "ice" || f.Name == "dtls" || f.Name == "sctp" || f.Name == "datachannel") && f.Value.String() == "" {
			fmt.Fprintf(os.Stderr, "-%s requires a nonempty value.\n", f.Name)
			os.Exit(2)
		}
		switch f.Name {
		case "timeout":
			explicitTimeout = true
		case "origin", "invitation-json":
			if *sendFile == "" {
				fmt.Fprintf(os.Stderr, "-%s requires -send-file.\n", f.Name)
				os.Exit(2)
			}
		case "stun", "stun-chain":
		case "interleaving":
			if sctpMode.role == "" && *dcMode == "" {
				fmt.Fprintln(os.Stderr, "-interleaving requires -sctp or -datachannel.")
				os.Exit(2)
			}
		case "zero-checksum", "unordered", "sctp-mtu", "snap":
			if sctpMode.role == "" {
				fmt.Fprintf(os.Stderr, "-%s requires -sctp.\n", f.Name)
				os.Exit(2)
			}
		case "suite", "signature", "peer-signature", "srtp", "curve", "cert", "alpn", "mtu", "cid", "resume", "no-cookie", "no-ems":
			if dtlsMode.role == "" {
				fmt.Fprintf(os.Stderr, "-%s requires -dtls.\n", f.Name)
				os.Exit(2)
			}
		case "tcp":
			if !*receiver {
				fmt.Fprintln(os.Stderr, "-tcp requires -receiver.")
				os.Exit(2)
			}
		case "receiver-dcep":
			if !*receiver || (*receiverDCEP != "dart" && *receiverDCEP != "remote") {
				fmt.Fprintln(os.Stderr, "-receiver-dcep requires -receiver and an opener of dart or remote.")
				os.Exit(2)
			}
		case "interface":
			if !*receiver && !stunMode && *iceMode != "udp-mdns" {
				fmt.Fprintln(os.Stderr, "-interface requires -receiver, -ice udp-mdns or -stun.")
				os.Exit(2)
			}
		case "receiver", "turn", "sdp":
			if f.Value.String() == "true" {
				modes++
			}
		default:
			modes++
		}
	})
	if modes > 1 || flag.NArg() != 0 || *timeout <= 0 {
		fmt.Fprintln(os.Stderr, "Use one of -size, -file, -send-file, -fixtures, -sdp, -receiver, -ice, -dtls, -sctp, -datachannel, -stun, -stun-chain or -turn and a positive timeout.")
		os.Exit(2)
	}
	ip, err := localIPv4(*address)
	if err != nil {
		fmt.Fprintln(os.Stderr, "Invalid -interface:", err)
		os.Exit(2)
	}
	parent := context.Background()
	if *sendFile != "" {
		if !explicitTimeout {
			*timeout = 5 * time.Minute
		}
		var stop context.CancelFunc
		parent, stop = ossignal.NotifyContext(parent, os.Interrupt)
		defer stop()
	}
	ctx, cancel := context.WithTimeout(parent, *timeout)
	var report result
	switch {
	case *sendFile != "":
		report, err = runPhone(ctx, *sendFile, *origin, *invitationJSON, os.Stdout, os.Stderr)
	case *sdpMode:
		stop := context.AfterFunc(ctx, func() { _ = os.Stdin.Close() })
		err = runSDP(os.Stdin, os.Stdout)
		stop()
		if ctx.Err() != nil {
			err = ctx.Err()
		}
	case *dcMode != "":
		err = runDataChannel(ctx, os.Stdin, os.Stdout, *dcMode, sctpMode.interleaving)
	case sctpMode.role != "":
		err = runSCTP(ctx, os.Stdin, os.Stdout, sctpMode)
	case dtlsMode.role != "":
		err = runDTLS(ctx, os.Stdin, os.Stdout, dtlsMode)
	case *iceMode != "":
		err = runICEAt(ctx, os.Stdin, os.Stdout, *iceMode, ip)
	case stunMode:
		err = runSTUN(ctx, os.Stdin, os.Stdout, ip, *stunChain)
	case *turnServer:
		err = runTURN(ctx, os.Stdin, os.Stdout)
	case *receiver:
		report, err = runReceiverMode(ctx, os.Stdin, os.Stdout, ip, *tcp, *receiverDCEP)
	default:
		report, err = run(ctx, *size, *path, *output)
	}
	cancel()
	if err == nil && !*sdpMode && !stunMode && !*turnServer && *iceMode == "" && dtlsMode.role == "" && sctpMode.role == "" && *dcMode == "" {
		err = json.NewEncoder(os.Stdout).Encode(report)
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "Pion interop:", err)
		os.Exit(1)
	}
}

// Generate 00 01 ... ff repeatedly without allocating the entire file.
type sequence byte

func (s *sequence) Read(buf []byte) (int, error) {
	for i := range buf {
		buf[i] = byte(*s)
		*s += 1
	}
	return len(buf), nil
}

func run(parent context.Context, size int, path, output string) (result, error) {
	var src io.Reader = new(sequence)
	var trace *fixtures
	chunk := chunkBytes
	if path != "" {
		file, err := os.Open(path)
		if err != nil {
			return result{}, err
		}
		defer file.Close()
		info, err := file.Stat()
		if err != nil {
			return result{}, err
		}
		if !info.Mode().IsRegular() || info.Size() > maxBytes {
			return result{}, errors.New("input must be a regular file of at most 48 MiB")
		}
		src, size = file, int(info.Size())
	} else if output != "" {
		trace = &fixtures{}
		size, chunk = 19, 16
	}
	if size <= 0 || size > maxBytes {
		return result{}, errors.New("payload must contain 1 to 50331648 bytes")
	}

	ctx, cancel := context.WithCancelCause(parent)
	defer cancel(nil)
	sender, err := newPeer(ctx, cancel, "sender", net.IPv4(127, 0, 0, 1), nil)
	if err != nil {
		return result{}, err
	}
	defer sender.pc.Close()
	receiver, err := newPeer(ctx, cancel, "receiver", net.IPv4(127, 0, 0, 1), nil)
	if err != nil {
		return result{}, err
	}
	defer receiver.pc.Close()
	offer, answer, err := connect(ctx, sender, receiver)
	if err != nil {
		return result{}, fmt.Errorf("connect: %w", err)
	}
	report, err := transfer(ctx, sender, receiver, src, size, chunk, trace)
	if err == nil && trace != nil {
		err = trace.write(output, offer, answer)
	}
	return report, err
}
