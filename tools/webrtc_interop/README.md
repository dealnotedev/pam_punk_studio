# Pion reference harness

The default mode runs two upstream [Pion v4.2.30](https://github.com/pion/webrtc/tree/v4.2.30) peers in one process over IPv4 UDP on 127.0.0.1. The [Dart interoperability test](../../packages/pam_punk_webrtc/test/live_pion_test.dart) runs Pion as the receiver and Dart as the sender. The offerer represents the phone and the answerer represents Studio. The default transfer uses a negotiated, reliable, ordered DataChannel named `transfer` on stream 0. The answerer is the DTLS server. The harness selects P-256, ECDHE-ECDSA with AES-128-GCM and extended master secret.

The local harness exchanges complete SDP descriptions and verifies the protocol and both addresses of the selected pair before file transfer. It also provides independent ICE, STUN and TURN helpers for testing the [Dart ICE agent](../../packages/pam_punk_webrtc/lib/ice.dart). Only [the phone test sender](#phone-test-sender) contacts external signaling and accepts a remote receiver. The Go module is separate from the [production backend](../../backend/go.mod).

## Run

Use Go 1.26 or later from this directory. The initial download requires network access. Tests need the repository checkout for the shared files.

```powershell
go mod download
go mod verify
go vet ./...
go test -count=1 ./...
go run .
go run . -size 50331648 -timeout 45s
go run . -file ../../docs/images/studio-demo.mp4
```

If Go is installed under this repository's ignored `build/go-toolchain/go` folder, add its `bin` to the current shell's path before running the commands. The tests read fixtures outside the Go module, so use `-count=1` to pick up changes even when all Go sources are unchanged.

The CLI accepts one mode and an optional `-timeout` (default 30 seconds, or 5 minutes for `-send-file`).

| Mode | Behavior |
| --- | --- |
| Default or `-size N` | Generate a repeating byte sequence starting at zero. Default 1 MiB. |
| `-file path` | Read a local file as opaque bytes. The receiver hashes and discards the bytes. It never writes a copy. |
| `-send-file path [-origin URL] [-invitation-json]` | Create a temporary invitation for one browser and send an MP4 to it. |
| `-fixtures dir` | Transfer 19 synthetic bytes in messages of 16 and 3 bytes. Write or replace the three generated reference files in the specified directory. |
| `-sdp` | Compare SDP with the pinned Go parser over a local JSON pipe. No network peer is created. |
| `-receiver [-interface IPv4] [-tcp] [-receiver-dcep dart\|remote]` | Run the Pion offerer. Add `-tcp` to offer only passive ICE-TCP. The default transport is UDP. Select the DCEP opener to test in-band negotiation. |
| `-ice mode` | Echo application packets over [pion/ice v4.4.10](https://github.com/pion/ice/tree/8d07d4a52c623e7edc04f697d274bc113588ead3) on loopback. The optional mDNS case uses one private interface. |
| `-dtls server` or `-dtls client` | Exchange one binary datagram with [pion/dtls v3.1.16](https://github.com/pion/dtls/tree/v3.1.16) on loopback, optionally followed by a resumed association. |
| `-sctp server` or `-sctp client` | Exchange messages on multiple streams with [pion/sctp v1.12.3](https://github.com/pion/sctp/tree/v1.12.3) on loopback. |
| `-datachannel mode` | Echo messages through [pion/datachannel v1.6.4](https://github.com/pion/datachannel/tree/2562c643973d3ebc4762e5b5467bca7071f39aaf) directly over Pion SCTP on loopback. |
| `-stun [-interface IPv4]` | Start a Binding responder using [pion/stun v4.0.1](https://github.com/pion/stun/tree/45d610324d90b26e95024a7febcaa86fdc7f83d7) over UDP and, on loopback, TCP, TLS and DTLS. |
| `-stun-chain` | Run the loopback STUN responder with a fragmented, two-certificate DTLS handshake. Also accepts `-stun -stun-chain`. |
| `-turn` | Start [pion/turn v5.1.4](https://github.com/pion/turn/tree/bc5cb6ceb399661dbaab95867ce290cc309386b2) with UDP, TCP, TLS and DTLS listeners on 127.0.0.1. |

`-interface` accepts a numeric IPv4 address assigned to this computer and defaults to 127.0.0.1. The receiver requires both candidates to use that address. The STUN responder binds there and accepts requests only from the same address. The TURN helper rejects `-interface`.

A successful transfer ends with one JSON object with `bytes`, `chunks` and `sha256`. A validation error, transfer timeout or mismatched receipt produces a nonzero exit. File and synthetic inputs must be between 1 byte and 48 MiB inclusive. Normal transfers use 16 KiB chunks and wait for progress after at most 1 MiB. The sender and receiver independently calculate SHA-256.

In `-receiver` mode, [receiver.go](receiver.go) first writes a JSON offer line to stdout and reads a JSON answer line from stdin. Each contains `type` and `sdp`. The peers exchange `begin`, `ready`, binary chunks, `progress`, `end` and `received` exclusively on the DataChannel. After validating the receipt the Dart sender completes SCTP shutdown and writes `{"type":"done"}` to stdin. The receiver waits for that final confirmation under the process deadline even if the channel has closed. Diagnostics go to stderr.

The receiver report includes an `ice` object with `role`, `protocol`, `localType`, `remoteType` and `loopback` from Pion’s perspective.

Use `-receiver -receiver-dcep remote` to have Pion open stream 0 through DCEP. Use `-receiver -receiver-dcep dart` to have Dart open stream 1. In the latter case an unused, negotiated stream 0 adds the application section to the offer. The receiver checks that the transfer channel was opened in band with label `transfer`, protocol `pam-punk/1`, the expected stream ID and reliable ordered delivery.

## Phone test sender

Use an authorized test clip of up to 48 MiB and a private PC. Run from this directory with the phone and PC on the same Wi-Fi network for the first test.

```powershell
go build -trimpath -o build/webrtc-interop.exe .
.\build\webrtc-interop.exe -send-file ../../docs/images/studio-demo.mp4
```

1. The command connects to `https://dealnote.dev` using [signaling version 1](../../backend/signaling.md#signaling-version-1). To test another trusted deployment, pass `-origin https://transfer.example.org`. Use `-origin http://127.0.0.1:18081` only for browser tests on the same PC.
2. Open the printed loopback address on the PC. Click **Show QR code** when the phone is ready. This starts signaling and the two-minute invitation, within the overall command timeout. The QR code is generated offline and served from memory. Keep it private. Anyone who claims it first can receive the clip. The local display is accessible to other users of the same machine.
3. Within two minutes, scan the code with the phone's camera and tap **Receive clip**. The code disappears when the offer arrives. Press Ctrl+C to cancel. Run the command again to obtain a new invitation after cancellation, expiry or failure.
4. Pion uses the ICE servers supplied by signaling, if configured. Direct connectivity depends on the network. The WebSocket closes after pairing and the clip travels over a reliable ordered DataChannel. The final JSON receipt reports byte count, chunk count and SHA-256 only after the browser verifies the file.
5. Check the preview, **Share**, **Download** and import into the intended app. Record browser, OS, codec, size, timing and results. The receipt confirms delivery only. No post is necessary.

The sender reports two durations on stderr. Setup runs from receipt of the offer to readiness to send after signaling closes. Transfer runs from the start of the file protocol through receipt of the verified digest. Neither duration includes scanning, browser offer gathering or saving. When available, the ICE summary includes the transport protocol and candidate types without peer addresses.

For automation, `-invitation-json` replaces the QR display with a first JSON line on stdout containing `type` set to `invitation`, the secret receiver `url` and `expiresIn` in seconds. Read this line from a private pipe. Never print or save it, forward it to logs or include it in test results. The normal success receipt follows on a second line.

The [sender tests](phone_test.go) use a local WebSocket fixture and two Pion peers. They exercise transfer after signaling closes, a short last chunk, QR expiry and receipt rejection without contacting a deployed service.

## Standalone SDP

[The SDP helper](sdp.go) reads one JSON string per line containing a base64-encoded SDP document. It returns `null` on a Pion parse error, or an object with `wire` (base64 canonical SDP), `size` (the Pion allocation estimate) and `codecs` (payload IDs mapped to codec descriptions). Close stdin after the batch. Keep input lines below the Go scanner's 64 KiB limit. Use synthetic inputs because accepted descriptions are returned in full.

The [live Dart test](../../packages/pam_punk_webrtc/test/live_pion_sdp_test.dart) uses the same `PION_INTEROP` executable as the other tests. It checks deterministic mutations of the shared fixtures and non-UTF-8 bytes. The [standalone SDP guide](../../packages/pam_punk_webrtc/SDP_PARITY.md) covers the two byte modes and the separate data-only profile.

## Standalone ICE

The [ICE helper](ice.go) runs without SDP, DTLS or SCTP. Each mode describes Pion’s initial behavior. The [Dart tests](../../packages/pam_punk_webrtc/test/live_pion_ice_test.dart) exchange binary packets with Pion and check its selected route.

| Mode | Pion behavior |
| --- | --- |
| `-ice tcp-passive` | Advertise one passive candidate through Pion’s TCP mux and accept an incoming connection. |
| `-ice tcp-active` | Start with an empty candidate list. Pion creates its active candidate after receiving the remote passive address. |
| `-ice udp-controlling` | Start as controlling. Use a controlled, ICE-lite or initially conflicting controlling peer. |
| `-ice udp-mdns -interface IPv4` | Publish a generated `.local` name and exchange masked host candidates. Both endpoints must be on the same private IPv4 address. Set `PION_MDNS_INTERFACE=auto` in the Dart tests to exercise multicast on the first private interface. |
| `-ice udp-controlled` | Start as controlled. A second controlled peer can exercise role conflict handling. |
| `-ice udp-lite` | Respond to a full controlling peer. If both peers declare lite, wait for a `{"type":"ready"}` signal before sending the first echo packet. This mode exchanges no checks. |
| `-ice udp-auto` | Delay writes on the `alternate` UDP socket by 40 ms. Signal it first, transfer one packet, then signal the other socket and wait for automatic renomination before the second packet. |
| `-ice udp-renominate` | Offer two UDP sockets on 127.0.0.1. Require the controlling peer to switch the nominated route between echoes. |

The first stdout line is a JSON object with `ufrag`, `password`, `candidates`, `role` and `lite`. Reply on stdin with the same fields. Each candidate is the raw Pion string without an `a=candidate:` prefix. Credentials are ephemeral. After nomination, send one packet up to 1,500 bytes over ICE and verify the echo. In either renomination mode, switch the pair and repeat with a second packet. Send `{"type":"done"}` on stdin after the last echo. Pion reports `network`, `localPorts`, `bytes` and, for TCP, `tcpType`.

## Standalone DTLS

The [DTLS helper](dtls_echo.go) runs over UDP on 127.0.0.1 without ICE, SCTP or SDP. The role refers to Pion. In both roles the external peer sends the application datagram first. Protect the private JSON pipe and keep PSKs and exported key material out of logs.

| Option | Behavior |
| --- | --- |
| `-suite ID` | Select one cipher suite by decimal or hexadecimal ID. Default `0xc02b`. The [Go tests](dtls_echo_test.go) exercise 18 suites including PSK CBC suites `0x00ae` and `0xc037`, which the pinned version omits from `CipherSuites()`. |
| `-signature ID` | Restrict DTLS handshake signatures. Use `0x0403`, `0x0503`, `0x0603` for ECDSA or `0x0807` for Ed25519. With an RSA suite such as `0xc02f`, use `0x0401`, `0x0501`, `0x0601` for PKCS#1. IDs can also be decimal. |
| `-peer-signature ID` | On an RSA server request only this client CertificateVerify scheme and check the received signature ID on the wire. Requires the client's SHA-256 pin. The server's own scheme defaults to `0x0401`. |
| `-srtp ID` | Negotiate a single use_srtp profile (1–8) and the four MKI bytes `01 02 03 04`. This checks the extension only, with no media traffic. |
| `-curve p256` | Select the ECDHE group. Also accepts `p384` and `x25519`. |
| `-cert auto` | Generate an ephemeral RSA-2048 or ECDSA P-256 identity to match the suite. Other options are `rsa`, `ecdsa`, `ecdsa384` and `ed25519`. PSK suites require `auto` and generate a 32-byte key instead. |
| `-mtu 1200` | Set the handshake MTU to 128–16384 bytes. Use 256 to exercise certificate fragmentation. |
| `-alpn protocol` | Offer or accept one protocol name. Default off. |
| `-no-cookie`, `-no-ems` | Skip HelloVerifyRequest on the Pion server or disable extended master secret respectively. Both protections are enabled by default. |
| `-cid N` | Request an N-byte connection ID (1–255), use 0 to send only or omit to disable. The helper still requires the signaled source port. |
| `-resume` | Repeat on a fresh UDP socket with the same identity and an in-memory session cache. Omit mutual authentication and CID. Pion disables caching on client certificate receipt. Its [abbreviated server flight](https://github.com/pion/dtls/blob/v3.1.16/flight4bhandler.go) omits CID, and a combined CID and resumption test timed out between two Pion peers. |

The pinned [Pion DTLS 1.2 signature selector](https://github.com/pion/dtls/blob/v3.1.16/pkg/crypto/signaturehash/select_13.go) skips RSA-PSS when signing. To test Pion verification of an external server signature, use `-dtls client -suite 0xc02f -signature 0x0804` without requesting a client certificate. For an external client signature, use `-dtls server -suite 0xc02f -peer-signature 0x0804` and let the client accept both `0x0401` and `0x0804`. The same procedure applies to `0x0805` and `0x0806`.

For each round, exchange newline-delimited JSON objects and complete the following steps.

1. Read `{"round":1,"port":49152,"sha256":"…","psk":""}` from stdout. Authenticate the Pion leaf using its lowercase hexadecimal SHA-256 digest over DER. PSK suites return an empty digest and a base64-encoded `psk`. Use the ASCII client identity `client` and server hint `server`.
2. Write `{"port":49153,"sha256":"…"}` to stdin with the peer's bound UDP port. The peer's leaf digest is required when Pion is a certificate client. In server mode supplying this digest requests mutual authentication. Omit the digest for PSK.
3. Complete DTLS, send one nonempty binary application datagram and check its echo. Read the stdout report containing `round`, `bytes`, numeric `suite`, `alpn`, `exporter`, `resumed` and `cid`. Compare `exporter` to 32 base64-encoded bytes derived with label `EXTRACTOR-dtls` and empty context. The `cid` field reports reception of a CID record. When negotiated, `srtp` is the numeric selected profile and `mki` is the remote MKI in base64 (`AQIDBA==` for a match). With `-peer-signature`, `peerSignature` is the numeric client scheme.
4. Write `{"type":"done"}` to stdin. With `-resume`, complete round two and require `resumed` to be true and the exporter to change. The timeout covers both rounds.

## Standalone DataChannel

The [DataChannel helper](datachannel_echo.go) runs a passive Pion SCTP endpoint on 127.0.0.1. Only packets from the signaled UDP port enter SCTP. These tests omit SDP, ICE and DTLS and have no encryption or authentication. Use a trusted test machine. Add `-interleaving` to enable I-DATA.

| Mode | How the first channel opens |
| --- | --- |
| `-datachannel accept` | Pion waits for the other peer’s DCEP OPEN and replies with ACK. |
| `-datachannel dial` | Pion sends OPEN using the supplied settings and reads the ACK. |
| `-datachannel negotiated` | Both peers open the same stream with matching settings and skip DCEP. |

1. Read `{"type":"ready","port":49152}` and send a JSON line containing the local peer port. In `accept` mode, `{"port":49153}` is sufficient. To ask Pion to open a channel, send all required settings, for example `{"port":49153,"stream":17,"channelType":129,"priority":512,"reliabilityParameter":3,"label":"clip","protocol":"pam-punk/1"}`.
2. Start an active SCTP association. Read the `connected` event with the negotiated `interleaving` flag. Each channel produces a `channel` event with the stream ID, type, priority, reliability parameter, label, protocol and `negotiated` flag. A dial event can precede the ACK.
3. Exchange user messages over SCTP. The helper echoes text and binary messages, including empty messages. It allows up to 64 readers and 1 MiB per user message. Pion v1.6.4 reads incoming DCEP OPEN into an 8,192-byte buffer.

The six numeric channel types are 0, 1 and 2 for ordered reliable, retransmission-limited and time-limited delivery, plus 128, 129 and 130 for their unordered variants. The reliability parameter counts retransmissions for types 1 and 129 and milliseconds for types 2 and 130.

| JSON line on stdin | Result |
| --- | --- |
| `{"type":"dial","stream":11,"label":"next","negotiated":true}` | Open another channel. Use the same settings as the initial request. The reply is a `channel` event. The helper also accepts additional incoming channels. |
| `{"type":"send","stream":17,"data":"aGk=","text":true}` | Send the base64-decoded bytes on the selected stream and acknowledge submission. Set `dropFirst` to true to discard the next outbound SCTP datagram carrying that stream. This option also works on the initial request. |
| `{"type":"stats","stream":17}` | Report `messagesSent`, `bytesSent`, `messagesReceived`, `bytesReceived`, `bufferedAmount`, the low threshold, low events, `opens` and the association reset count. Pion runs its ACK callback asynchronously. |
| `{"type":"reset","stream":17}` | Initiate an outgoing reset and acknowledge submission. The peer should reset the opposite direction. |
| `{"type":"shutdown"}` | Shut down the association gracefully. Either peer may initiate shutdown. |
| `{"type":"abort","reason":"stop"}` | Send a user-initiated SCTP ABORT. |

Before issuing another `dial` for a reset stream, complete the two-sided reset and exchange a message on a surviving channel. This keeps the control pipe from overtaking the last RE-CONFIG response. The final `closed` event reports shutdown, abort, packet drops, resets and FORWARD-TSN counts. The [Go tests](datachannel_echo_test.go) and [Dart tests](../../packages/pam_punk_webrtc/test/live_pion_datachannel_test.dart) cover all opening modes.

## Standalone SCTP

The [SCTP helper](sctp_echo.go) runs the pinned Pion association over raw UDP on 127.0.0.1, with one SCTP packet per datagram. The adapter accepts only the signaled peer's UDP port. This test path omits ICE and DTLS and provides no encryption or authentication. Use it only on a trusted test host.

| Option | Behavior |
| --- | --- |
| `-interleaving` | Offer I-DATA and I-FORWARD-TSN. The helper defaults to classic DATA and FORWARD-TSN. |
| `-zero-checksum` | Simulate a lower layer with integrity protection and advertise acceptance of a zero checksum. Each endpoint negotiates its sending direction independently. |
| `-unordered` | Echo messages with unordered delivery. Echoes are reliable by default. |
| `-sctp-mtu 1152` | Set Pion's packet MTU in bytes. The helper accepts 128–8192. |
| `-snap` | Use out-of-band SCTP INIT tokens. Requires `-sctp client`. |

1. Read `{"type":"ready","port":49152,"token":""}` from stdout. Reply on stdin with `{"port":49153}` using a distinct bound UDP port on loopback. With SNAP, exchange both INIT tokens as base64 strings in the `token` field.
2. Establish SCTP with the indicated Pion role. Read the `connected` line with Pion's `interleaving`, `zeroSend`, `zeroReceive` and `partial` values. The last field is `forward-tsn`, `i-forward-tsn` or `none`.
3. Send any number of binary messages over SCTP. Expect each echo on the same stream with the same payload protocol identifier (PPID) and bytes. The helper supports up to 64 simultaneous stream readers and messages of 1 byte to 1 MiB. It reciprocates remote stream resets.
4. Finish with SCTP shutdown from either peer or the explicit abort command. Read the final `closed` line. The CLI timeout covers all commands and restarts.

Send optional commands as individual JSON lines on stdin. The `send`, `reset` and `heartbeat` replies repeat the command type and applicable stream ID. They indicate submission to Pion. Check delivery separately on the wire.

| Command | Effect |
| --- | --- |
| `{"type":"send","stream":29,"ppid":53,"data":"YWJj","unordered":true}` | Send the base64-decoded payload from Pion. Defaults to ordered, reliable delivery. For partial reliability set `reliability` to `rexmit` or `timed` and `value` to a retransmission count or lifetime in milliseconds. |
| `{"type":"reset","stream":29}` | Initiate a stream reset. |
| `{"type":"heartbeat"}` | Call Pion's `ActiveHeartbeat()`. |
| `{"type":"restart","interleaving":false,"zeroChecksum":false}` | Close without SHUTDOWN and create a fresh Pion client on the same two UDP ports. Omit either setting to preserve it. Wait for another `connected` line. This mode excludes SNAP. |
| `{"type":"shutdown"}` | Initiate graceful shutdown from Pion. |
| `{"type":"abort","reason":"test"}` | Send a user-initiated ABORT and exit with `aborted: true` and `shutdown: false`. |

To exercise ordered partial reliability, send two messages on an idle stream with `"reliability":"rexmit","value":0`. Add `"dropFirst":true` only to the first command. The adapter silently drops one outbound datagram carrying DATA or I-DATA for that stream. Verify delivery of only the second message and check the corresponding FORWARD-TSN counter. Keep the reliability policy unchanged on that stream while chunks are outstanding.

The `closed` report counts queued echoes in `messages` and `bytes`, incoming stream resets in `resets`, association restarts in `restarts` and deliberate packet losses in `dropped`. It reports incoming `heartbeats`, `heartbeatAcks`, `forwardTsn` and `iForwardTsn` and outgoing `emptyHeartbeatsSent`, `heartbeatAcksSent`, `forwardTsnSent` and `iForwardTsnSent` across all associations. A successful graceful close requires all three shutdown chunks.

In v1.12.3 Pion's `ActiveHeartbeat()` sends an empty HEARTBEAT chunk. The [Go tests](sctp_echo_test.go) additionally send a HEARTBEAT containing a Heartbeat Info parameter and check for Pion's ACK. The [pinned packet parser](https://github.com/pion/sctp/blob/v1.12.3/packet.go) does not dispatch incoming HEARTBEAT ACK chunks. The counters observe packets at the transport boundary.

## STUN and TURN helpers

Each [helper](servers.go) requests ephemeral ports and writes one JSON line to stdout when ready. Keep stdin open for the duration of the test. Closing stdin or reaching `-timeout` stops the server without a transfer report.

- `-stun` returns `{"port":49152,"tcpPort":49153,"tlsPort":49154,"caPem":"…","dtlsPort":49155,"dtlsSha256":"…"}` on loopback. Other interfaces return only the UDP `port`. The responder checks the request fingerprint when present and returns the original transaction ID, XOR-MAPPED-ADDRESS and FINGERPRINT. Stream clients send raw STUN messages using the length in the STUN header.
- `-stun-chain` adds `dtlsCaSha256`, the lowercase SHA-256 digest of the DTLS issuer in DER format. The server sends the certificate for 127.0.0.1 followed by its P-256 test CA. An MTU of 512 forces the DTLS Certificate message to span multiple records. The TLS listener has its own CA in `caPem`.
- `-turn` returns `{"port":49152,"tcpPort":49153,"tlsPort":49154,"caPem":"…","dtlsPort":49155,"dtlsSha256":"…","username":"…","password":"…"}`. All four listeners share one fresh username and password. Pass the values directly to the client and keep them out of logs. Listeners, authenticated clients, relay sockets and peer permissions are restricted to 127.0.0.1.

| Client connection | Port field | Example ICE server URL |
| --- | --- | --- |
| UDP | `port` | `turn:127.0.0.1:49152?transport=udp` |
| TCP | `tcpPort` | `turn:127.0.0.1:49153?transport=tcp` |
| TLS over TCP | `tlsPort` | `turns:127.0.0.1:49154?transport=tcp` |
| DTLS over UDP | `dtlsPort` | `turns:127.0.0.1:49155?transport=udp` |

For TLS, load the public CA certificate in `caPem` into a dedicated test client trust store and verify the server identity against 127.0.0.1. The helper creates a new CA and server certificate in memory for each process. Private keys stay in memory and the system trust store is untouched.

For [DTLS 1.2](dtls.go), compare the SHA-256 digest of the leaf certificate in DER format with the lowercase hexadecimal `dtlsSha256` value. The default STUN and TURN modes send a single self-signed leaf. The helper uses a separate P-256 key, requires extended master secret and selects `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256`. Each decrypted datagram contains a complete STUN or TURN message. [Go tests](servers_test.go) exercise authenticated UDP allocations, denied off-host permissions and bidirectional UDP traffic through each client connection. They also verify that a one-byte TURN payload arrives in a single DTLS ChannelData datagram without stream padding.

## Run the Dart tests

From this directory, build the executable and set its absolute path to enable the [receiver tests](../../packages/pam_punk_webrtc/test/live_pion_test.dart), [ICE server tests](../../packages/pam_punk_webrtc/test/live_ice_servers_test.dart) and [SCTP tests](../../packages/pam_punk_webrtc/test/live_pion_sctp_test.dart).

```powershell
go build -trimpath -o build/webrtc-interop.exe .
$env:PION_INTEROP = (Resolve-Path build/webrtc-interop.exe).Path
Set-Location ../../packages/pam_punk_webrtc
dart pub get --enforce-lockfile
dart test test/live_pion_test.dart test/live_pion_ice_test.dart test/live_ice_servers_test.dart
dart test test/live_pion_sctp_test.dart test/live_pion_datachannel_test.dart
dart run tool/pion_interop.dart $env:PION_INTEROP --file ../../docs/images/studio-demo.mp4 --interface auto
dart run tool/pion_interop.dart $env:PION_INTEROP --file ../../docs/images/studio-demo.mp4 --relay
```

The first MP4 run selects the first private IPv4 address on this computer. Omit `--interface auto` to use loopback if there is no such interface. The second run starts a separate TURN helper and forces the Dart sender to use a relay. Neither run exercises NAT between two networks.

## Reproduce the fixtures

The [SDP vector test](sdp_vectors_test.go) builds [sdp.json](../../packages/pam_punk_webrtc/test/fixtures/pion/sdp.json) with [pion/sdp v3.0.20](https://github.com/pion/sdp/tree/8921edc83d51945017b2e1a987733a23bb9a9004). It checks all 29 inputs from Pion’s `TestRoundTrip` plus boundary and malformed inputs. Each accepted session records the canonical CRLF text and the separate `MarshalSize()` result. For a media line without formats, Pion emits a trailing space that its size estimate omits. The fixture also covers directions, RTP header extensions, codec lookup and a JSEP builder with fixed session ID and version. The Dart tests can read it without Go or a running peer.

Run the comparison from this directory. The second command writes a separate copy for review.

```powershell
go test -count=1 -run '^TestPionSDPVectors$'
go test -count=1 -run '^TestPionSDPVectors$' -args -sdp-vectors-out sdp-review.json
```

The [ICE vector test](ice_vectors_test.go) generates [ice.json](../../packages/pam_punk_webrtc/test/fixtures/pion/ice.json) in memory using the pinned `pion/ice` and `pion/stun` modules. It compares the exact JSON bytes with the checked-in file. The [Dart test](../../packages/pam_punk_webrtc/test/pion_ice_vectors_test.dart) checks UDP and TCP candidates for both address families, computed priorities and foundations, a signed controlling nomination and the signed IPv6 XOR-MAPPED-ADDRESS reply. The base64 messages use a fixed public test credential and transaction ID. To write a separate copy for review, run the following from the Go module.

```powershell
go test -count=1 -run '^TestPionICEVectors$' -args -ice-vectors-out ice-review.json
```

Run `go run . -fixtures build/fixtures` and compare the output with [the checked-in references](../../packages/pam_punk_webrtc/test/fixtures/pion/). Review differences before changing them. A normal test run generates the same files in a temporary directory and compares their bytes.

- `offer.sdp` and `answer.sdp` retain CRLF and Pion attribute order. The generator replaces session origins, fingerprints, ICE credentials including candidate fragments, and ephemeral ports after negotiation. The placeholders are unsuitable for live connections.
- `transfer.json` records the direction and received content of `begin`, `ready`, binary chunks, `progress`, `end` and `received`. Only the fixture represents binary messages as base64. The synthetic sequence exercises framing and has no playable video.
- `messages.json` is a separate, hand-authored set of application bytes, text flags, SCTP payload identifiers and payload bytes. [The stream test](payloads_test.go) checks both directions using upstream `pion/datachannel` and `pion/sctp` over an in-memory pipe. [The Dart test](../../packages/pam_punk_webrtc/test/message_test.dart) checks the same vectors. Regenerating SDP leaves these vectors untouched.

Follow [the port inventory](../../packages/pam_punk_webrtc/PORTING.md) when updating Pion. The reference harness is for development and CI only.
