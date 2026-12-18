# pam_punk_webrtc

A pure Dart port of a subset of Pion's data-only WebRTC transport for [Send to Phone](../../docs/send-to-phone-implementation-plan.md). The library runs on the Dart VM with `crypto`, `pointycastle`, `pinenacl` and `cipherlib`. It uses no Flutter, FFI, media engine, Go runtime or native WebRTC library.

For a real phone, use the [standalone Dart sender](../../tools/phone_transfer/README.md#stage-g-with-dart). That tool owns pairing, QR display and file transfer. This package owns the data channel and transport.

## Connect from Dart

Use [WebRtcPeer](lib/src/web_rtc_peer.dart) for data-only WebRTC. It accepts an SDP offer containing one application section. You can pass additional remote candidates through `addRemoteCandidate`. The example uses an ordered, negotiated DataChannel with ID 0 on both sides and takes its ICE endpoints and temporary credentials from your own trusted signaling service.

```dart
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

Future<void> sendGreeting(
  String offer,
  Future<void> Function(String answer) signal,
  String stunUrl,
  String turnUrl,
  String username,
  String credential,
) async {
  final peer = WebRtcPeer(
    configuration: WebRtcConfiguration(
      iceServers: [
        IceServer(urls: [stunUrl]),
        IceServer(
          urls: [turnUrl],
          username: username,
          credential: credential,
        ),
      ],
    ),
  );
  try {
    await signal(await peer.answer(offer, negotiatedChannelId: 0));
    final channel = await peer.connected;
    await channel.sendText('hello');
    await channel.messages.first.timeout(const Duration(seconds: 10));
  } finally {
    await peer.close();
  }
}
```

- `WebRtcPeer()` gathers UDP host candidates on eligible IPv4 and IPv6 interfaces. There is no subnet restriction or built-in public ICE service. Set `bindAddresses` to choose interfaces. Use `includeLoopback` or bind loopback explicitly. Specify `networkTypes` and `tcpType` to advertise direct ICE-TCP.
- Supply URLs such as `stun:stun.example.org:3478`, `turn:turn.example.org:3478?transport=udp`, `turn:turn.example.org:3478?transport=tcp` and `turns:turn.example.org:5349`. For `turns:turn.example.org:5349?transport=udp`, provide a trusted certificate pin, a certificate verifier or an authenticated DTLS dialer as described in [STUN compatibility](STUN_PARITY.md). Configure the transports you want the agent to try. TURN over TCP and TLS uses UDP between the relay and the peer. An HTTPS signaling endpoint alone does not provide STUN or TURN.
- The default `IceTransportPolicy.all` gathers direct candidates and configured relays. `directOnly` skips local TURN allocations. `relay` requires TURN and advertises only relay addresses. Configure both endpoints for relay-only tests.
- Protect the SDP and credentials in signaling. TURN forwards encrypted datagrams and incurs traffic costs. Use short-lived credentials. Avoid logging the SDP, secrets and IP addresses.
- Inspect `iceConnectionStates`, `selectedPair`, `iceRole` and `gatheringErrors` for diagnostics. The [standalone ICE API](ICE_PARITY.md) also supports ICE-lite, trickle, shared ports, path changes and fresh credentials through `restart()`. The [STUN API](STUN_PARITY.md) exposes messages, transactions and client connections independently of WebRTC.

## Session descriptions

The standalone [sdp.dart](lib/sdp.dart) library parses, edits and writes SDP. It exposes the session and media model, JSEP builders, header extension mappings, directions and codec lookups from [pion/sdp v3.0.20](SDP_PARITY.md). These helpers only describe media. The peer still carries data alone.

```dart
import 'package:pam_punk_webrtc/sdp.dart' as sdp;

List<String> applicationMids(String text) {
  final session = sdp.SessionDescription.parse(text);
  return [
    for (final section in session.mediaDescriptions)
      if (section.mediaName.media == 'application') ?section.attribute('mid'),
  ];
}
```

Use `session.marshal()` for canonical CRLF text or `session.marshalBytes()` for bytes. Pass the original offer to `WebRtcPeer.answer`. Normalization can hide duplicate fields or an empty attribute value that the data-only profile must reject.

## Open channels through DCEP

For in-band signaling, the phone can create a channel with `pc.createDataChannel('transfer', {protocol: 'pam-punk/1'})` before creating the offer. On Dart, signal the result of `await peer.answer(offer)`, then call `await peer.acceptDataChannel()`. After the application section is established, Dart can also open channels using `peer.openDataChannel(config)`. Several channels can share the same SCTP association. The negotiated channel shown above is still supported.

The standalone [datachannel.dart](lib/datachannel.dart) entry point offers the lower-level `RtcDataChannel` API. See the [compatibility and test matrix](DATACHANNEL_PARITY.md) for both opening roles, channel types, deadlines, reset and differences from Pion.

## DTLS as a standalone transport

Import [dtls.dart](lib/dtls.dart) to run a DTLS 1.2 client or server over an existing datagram transport, dial a UDP peer or accept several connections on one port. [DTLS compatibility](DTLS_PARITY.md) covers certificate and PSK authentication, supported cipher suites, the Pion test matrix, session resumption and remaining differences. WebRTC and secure TURN use the same engine.

## SCTP as a standalone transport

Import [sctp.dart](lib/sctp.dart) to create an association, open or accept streams, select ordered or unordered delivery, set retransmission or lifetime limits, and await graceful shutdown. See [SCTP compatibility](SCTP_PARITY.md) for the public API, wire modes, flow control, the direct Pion harness and known differences.

## Windows interoperability results

Dart 3.14.0 AOT, Pion WebRTC v4.2.30 and Chrome 159.0.8154.58 on one PC, December 17, 2026. The table shows twelve prearranged stream 0 runs after [integrating SDP](SDP_PARITY.md#verification). The [full DataChannel matrix](DATACHANNEL_PARITY.md#verification) adds 24 in-band DCEP runs. All 36 transfers sent [studio-demo.mp4](../../docs/images/studio-demo.mp4) in 38 messages. All receipts matched the original 617,823 bytes and SHA-256 `30e852d431650942765a14c87faaf153b1ceb2ca20d3078d6248ff5b6df53e7f`. Chrome decoded a 720 × 1280 frame and reported a 3.5 s duration each time.

| Route | Dart → Pion | Dart → Chrome |
| --- | ---: | ---: |
| UDP loopback | 284 ms | 1,549 ms |
| UDP private IPv4 interface on this PC | 493 ms | 1,550 ms |
| Direct ICE-TCP | 1,096 ms | 1,531 ms |
| Pion TURN over UDP | 2,127 ms | 1,517 ms |
| Pion TURN over TCP | 2,341 ms | 1,536 ms |
| Pion TURN over TLS | 2,134 ms | Not tested |
| Pion TURN over DTLS | 2,141 ms | Not tested |

The direct TCP runs used an active Dart candidate against Pion and a passive Dart candidate against Chrome. The harness ran Pion TURN on loopback. Dart used a relay and Pion used a host candidate. In the Chrome relay runs both peers used a relay. The Dart tool trusts a temporary CA for TLS or pins the temporary DTLS server certificate for one run.

Pion negotiated I-DATA with I-FORWARD-TSN on all seven paths. Chrome negotiated DATA with FORWARD-TSN on all five. File messages used reliable ordered delivery in both modes. The harness verified the application receipt and completed SCTP shutdown before reporting success.

These single runs include setup, transfer, verification and shutdown. The Chrome timer includes browser launch and frame decoding. A separate run opened the transfer channel from Dart using DCEP and sent 48 MiB in 3,072 messages to Pion over the private interface in 2,024 ms. The results cover same-machine interoperability. The [port mapping tests](test/ice_path_test.dart) simulate two translated UDP endpoints. Public internet connectivity, real NATs, phone browsers and mobile throughput remain unverified.

## Live Dart to Chrome transfer

The [Dart controller](tool/chrome_interop.dart) launches headless Chrome with a temporary profile. It serves the [receiver](tool/chrome/receiver.js) on an ephemeral HTTP port on 127.0.0.1. Only the page, signaling and test diagnostics use HTTP. The sender opens the file after the channel connects. Chrome receives the MP4 on a reliable, ordered WebRTC DataChannel. With DCEP enabled, a second channel checks unordered partial reliability and reciprocal stream reset. Direct runs need only Dart and Chrome. The optional relay run starts a temporary Pion TURN server.

Run from the repository root in PowerShell.

```powershell
$env:CHROME_EXECUTABLE = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
Set-Location packages/pam_punk_webrtc
dart pub get --enforce-lockfile
dart test test/live_chrome_test.dart
New-Item -ItemType Directory -Force build | Out-Null
dart compile exe tool/chrome_interop.dart -o build/chrome_interop.exe
.\build\chrome_interop.exe $env:CHROME_EXECUTABLE --file ..\..\docs\images\studio-demo.mp4
.\build\chrome_interop.exe $env:CHROME_EXECUTABLE --file ..\..\docs\images\studio-demo.mp4 --interface auto
.\build\chrome_interop.exe $env:CHROME_EXECUTABLE --file ..\..\docs\images\studio-demo.mp4 --tcp
# For this run, build the Pion helper and set PION_INTEROP as shown below.
.\build\chrome_interop.exe $env:CHROME_EXECUTABLE --file ..\..\docs\images\studio-demo.mp4 --relay
.\build\chrome_interop.exe $env:CHROME_EXECUTABLE --file ..\..\docs\images\studio-demo.mp4 --relay-tcp
Get-FileHash ..\..\docs\images\studio-demo.mp4 -Algorithm SHA256
```

Keep the executable in the package's `build` directory so it can read `../tool/chrome/receiver.js`. For a source run, use `dart tool/chrome_interop.dart` with the same arguments. The [live Chrome tests](test/live_chrome_test.dart) run when `CHROME_EXECUTABLE` is set. They check the real Studio MP4 and rejection of a file with a valid digest but no decodable video.

Chrome computes SHA-256 with Web Crypto, checks the size and digest, decodes a video frame from an in-memory Blob and inspects the selected ICE pair with `getStats()`. Only then does it send a receipt on the channel. Dart also compares the browser's HTTP test report to the receipt and its own digest. The browser keeps no downloaded copy. This local interoperability test runs independently of the production signaling service.

### Earlier ICE-lite measurements

Dart 3.14.0 AOT and Chrome 159.0.8154.58 on the same PC, December 17, 2026. Each run used a fresh browser profile. All file digests matched PowerShell `Get-FileHash`. Chrome reported a UDP pair with a peer-reflexive local candidate and the Dart host candidate at 127.0.0.1, DTLS 1.2 and `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256`.

| MP4 | Bytes | Binary messages | First frame | Duration | Elapsed ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| [studio-demo](../../docs/images/studio-demo.mp4) | 617,823 | 38 | 720 × 1280 | 3.5 s | 1,419 / 1,451 / 1,389 |
| [sound-demo](../../docs/images/sound-demo.mp4) | 659,078 | 41 | 360 × 640 | 6 s | 1,415 |
| [time-demo](../../docs/images/time-demo.mp4) | 328,241 | 21 | 360 × 640 | 7.033 s | 1,372 |
| Local build fixture, 30 s | 2,816,763 | 172 | 320 × 180 | 30 s | 1,558 |

`openedMs` includes the browser launch and connection setup. `elapsedMs` runs through transfer, verification, frame decoding and receipt, before browser cleanup. The longer clip crossed two 1 MiB progress boundaries. The three Studio runs took a median 1,419 ms overall, including 1,277 ms to open the connection. These are loopback results.

## Live Dart to Pion transfer

The [Dart sender](tool/pion_interop.dart) starts a separate [Pion receiver](../../tools/webrtc_interop/README.md) and connects with the same `WebRtcPeer` used for Chrome. Standard input and output carry SDP, a shutdown confirmation and a final test report. File bytes and transfer controls travel over one encrypted DataChannel. The Go receiver hashes and discards the data. The sender checks the DataChannel receipt and the receiver process report against its own SHA-256.

Run from the repository root on Windows with Go 1.26 and Dart on PATH.

```powershell
go -C tools/webrtc_interop build -trimpath -o build/webrtc-interop.exe .
$env:PION_INTEROP = (Resolve-Path tools/webrtc_interop/build/webrtc-interop.exe).Path
Set-Location packages/pam_punk_webrtc
dart pub get --enforce-lockfile
dart test
New-Item -ItemType Directory -Force build | Out-Null
dart compile exe tool/pion_interop.dart -o build/pion_interop.exe
.\build\pion_interop.exe $env:PION_INTEROP --file ..\..\docs\images\studio-demo.mp4
.\build\pion_interop.exe $env:PION_INTEROP --file ..\..\docs\images\studio-demo.mp4 --interface auto
.\build\pion_interop.exe $env:PION_INTEROP --file ..\..\docs\images\studio-demo.mp4 --tcp
.\build\pion_interop.exe $env:PION_INTEROP --file ..\..\docs\images\studio-demo.mp4 --relay
.\build\pion_interop.exe $env:PION_INTEROP --file ..\..\docs\images\studio-demo.mp4 --relay-tcp
.\build\pion_interop.exe $env:PION_INTEROP --file ..\..\docs\images\studio-demo.mp4 --relay-tls
.\build\pion_interop.exe $env:PION_INTEROP --file ..\..\docs\images\studio-demo.mp4 --relay-dtls
.\build\pion_interop.exe $env:PION_INTEROP --size 50331648
```

The sender accepts a local file or a synthetic payload between 1 byte and 48 MiB. Omitting both options sends 1 MiB. The sender waits for progress every 1 MiB and after a partial final window. A failed handshake, timeout or invalid receipt exits with a nonzero code. The [live Pion tests](test/live_pion_test.dart) run when `PION_INTEROP` is set. They cover MP4 transfers over direct TCP and through TURN over UDP, TCP, TLS and DTLS, a single byte, a file with distinct chunks across a progress boundary, and rejection of a modified SDP fingerprint.

Both tools support `--dcep-dart` and `--dcep-remote` after the input file or size and before the network options. Omit both flags to use the manually negotiated channel on stream 0. The [DCEP test matrix](DATACHANNEL_PARITY.md) includes both opening directions.

Both tools default to loopback. Append `--interface auto` for a private IPv4 address on this computer or `--interface <IPv4>` for a specific local address. Use `--relay` or `--relay-tcp` to force an isolated TURN allocation over UDP or TCP. Use `--tcp` alone to force direct ICE-TCP. The Pion tool also supports `--relay-tls` and `--relay-dtls`. Chrome relay runs require `PION_INTEROP` and verify both selected relay candidates with `getStats()`.

## Supported profile

- [DataPeer and DataChannel](lib/src/peer.dart) cover one offer and answer, ICE over UDP or TCP, a DTLS 1.2 server and SCTP port 5000. Subscribe to `messages` once, await each send and close in a `finally` block. The high-level peer is single-use. The old `LoopbackDataPeer` is available for ICE-lite regression tests.
- Each channel has a 16 KiB message limit, reduced for outgoing messages if the remote advertises less. The default connection deadline is 30 seconds after gathering. A stalled reader with more than 64 messages pending causes its channel to reset. Other streams can continue.
- The WebRTC peer uses the standalone SCTP engine with a 1,152-byte packet budget and up to 64 DATA fragments in flight. This reserves space for control and retransmission in the 128-frame ICE-TCP and TURN write queues. Inspect `sctpMetadata` and `sctpStats` for negotiated extensions, acknowledgements and loss recovery. After the application receipt, `await peer.shutdown()` drains SCTP and closes the transports. Use `close()` for immediate cancellation.
- ICE uses one component. WebRTC renegotiation and independent security review remain open. See the [port inventory](PORTING.md) before deploying.

## Message codec and references

- [DataChannelMessage](lib/src/data_channel/message.dart) encodes and decodes complete SCTP user messages, including empty messages and UTF-8 text. Binary messages own immutable snapshots.
- [The port inventory](PORTING.md) maps Dart code to pinned Pion commits and lists deviations. Retain the [third-party notices](THIRD_PARTY_NOTICES.md) when distributing this code.
- The shared [fixtures](test/fixtures/pion/) connect the two test suites. Go checks raw payloads against Pion and reproduces the SDP and transfer transcript. Dart checks the payloads and replays the transcript, including the short final chunk and SHA-256 receipt.

```dart
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

void main() {
  final payload = const TextMessage('hello').toSctp();
  final message = DataChannelMessage.fromSctp(payload) as TextMessage;
  print(message.text);
}
```

## Verify the package

Run from this directory with Dart 3.13.1 or later in the 3.x series. The package lockfile pins the test and measurement dependencies. Flutter and Go are optional for these checks.

```powershell
dart pub get --enforce-lockfile
dart pub deps --no-dev --style=compact
dart format --output=none --set-exit-if-changed lib test tool
dart analyze --fatal-infos
# Optional. Exercise the full 30-second consent expiry on a lost path.
$env:ICE_LONG_TESTS = '1'
# Set PION_INTEROP and CHROME_EXECUTABLE as shown above.
# Optional. Use a private IPv4 interface on this PC for local mDNS.
$env:PION_MDNS_INTERFACE = 'auto'
dart test --concurrency=2
New-Item -ItemType Directory -Force build | Out-Null
dart compile exe tool/crypto_probe.dart -o build/crypto_probe.exe
.\build\crypto_probe.exe --profile
```

## Windows crypto measurements

The [probe](tool/crypto_probe.dart) exercises [NIST SHA-256](https://csrc.nist.gov/CSRC/media/Projects/Cryptographic-Standards-and-Guidelines/documents/examples/SHA256.pdf), [NIST GCM-AES128 example 4](https://csrc.nist.gov/CSRC/media/Projects/Cryptographic-Standards-and-Guidelines/documents/examples/AES_GCM.pdf#page=5), [P-256 ECDH](https://www.rfc-editor.org/rfc/rfc5903.html#section-8.1) and [deterministic P-256 ECDSA](https://www.rfc-editor.org/rfc/rfc6979.html#appendix-A.2.5). It checks a modified tag, a modified signed message and a signature made with a fresh key. Each GCM implementation authenticates and decrypts the other one's final record. The tests also vary record lengths and tamper with associated data.

Measured on December 17, 2026 with Dart 3.14.0 AOT, Windows x64 build 26300, Intel Core i7-14700F. Three consecutive executions of the same binary, first with `--profile`. Each run generates 16 P-256 key pairs. Each encryption workload uses one fresh AES key, a fresh salt, distinct 12-byte nonces, 13 bytes of associated data, 1,152 bytes of plaintext and a 16-byte tag. After 64 warm-up records, the timer covers sealing and per-record setup. The libraries use their own public interfaces. Cipherlib reuses its keyed AES object. Pointy Castle initializes a GCM cipher per record.

| Measurement | Run 1 | Run 2 | Run 3 | Median |
| --- | ---: | ---: | ---: | ---: |
| P-256 key generation, ms per pair | 7.12 | 8.04 | 8.04 | 8.04 |
| Pointy Castle 4.0.0, 4,096 records, Mbit/s | 6.82 | 6.43 | 6.61 | 6.61 |
| cipherlib 0.10.0, 65,536 records, Mbit/s | 492.15 | 497.65 | 487.41 | 492.15 |

With `--profile`, Pointy Castle took 70 ms for 4,096 empty records with 13 bytes of associated data and 4,620 ms with 1,165 bytes. The full workload took 5,537 ms. This points to authentication as a major cost.

**Prototype choice.** The DTLS server uses cipherlib for AES-GCM, Pointy Castle for P-256 and crypto for hashes and HMAC. Only cipherlib cleared the provisional 20 Mbit/s encryption target here. These measurements cover primitives. The live transfer measurement above includes the full loopback protocol stack.
