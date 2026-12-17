# DataChannel compatibility with Pion

The reference is [pion/datachannel v1.6.4](https://github.com/pion/datachannel/tree/2562c643973d3ebc4762e5b5467bca7071f39aaf), pinned by the [Go harness](../../tools/webrtc_interop/go.mod). The [public Dart entry point](lib/datachannel.dart) uses the package's [pure Dart SCTP association](SCTP_PARITY.md). Both WebRTC and standalone tests use the same implementation.

## Open a channel through WebRTC

A browser offer must have an application section. It can create a channel before the offer with `pc.createDataChannel('transfer', {protocol: 'pam-punk/1'})`. Send SDP through the application's authenticated signaling path. An in-band channel opens over SCTP after DTLS authentication.

```dart
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

Future<void> exchange(
  WebRtcPeer peer,
  String offer,
  Future<void> Function(String answer) signal,
) async {
  try {
    await signal(await peer.answer(offer));
    final transfer = await peer.acceptDataChannel();
    final config = transfer.config;
    if (config.label != 'transfer' ||
        config.protocol != 'pam-punk/1' ||
        config.channelType != DataChannelType.reliable) {
      throw StateError('Unexpected transfer channel');
    }
    await transfer.sendText('ready');
    final reply = await transfer.messages.first.timeout(
      const Duration(seconds: 10),
    );
    if (reply is! TextMessage || reply.text != 'received') {
      throw StateError('Missing receipt');
    }
    await peer.shutdown();
  } finally {
    await peer.close();
  }
}
```

Dart can also initiate channels. Register the browser's `datachannel` handler before applying the answer. With the existing application section and answer signaled, the following opens an independent channel for short-lived updates.

```dart
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

Future<RtcDataChannel> openProgress(WebRtcPeer peer) =>
    peer.openDataChannel(const DataChannelConfig(
      label: 'progress',
      protocol: 'pam-punk/1',
      channelType: DataChannelType.partialReliableTimedUnordered,
      reliabilityParameter: 3000,
    ));
```

- `peer.answer(offer, negotiatedChannelId: 0)` preserves the original out-of-band file transfer. Both endpoints must agree on the same ID and options. Additional negotiated channels use `openDataChannel(config, id: n)` with `config.negotiated` set to true.
- `peer.dataChannels` resolves when the transport is ready. `peer.connected` returns the explicitly negotiated primary channel when requested, otherwise the first ready channel. `acceptDataChannel()` yields one incoming DCEP channel per call. `openDataChannel()` waits for ACK when using DCEP.
- [DataChannelTransport](lib/src/data_channel/transport.dart) checks ID range, ownership and DTLS role. The client opens even IDs and the server opens odd IDs. Dart answers as the DTLS server. Negotiated IDs can use either parity. Multiple concurrent channels share a single association.
- The WebRTC profile limits each application message to 16 KiB and respects smaller remote SDP limits. It allows up to 64 queued messages per stream and 16 unsolicited channels awaiting acceptance. Invalid opening attempts, unsupported PPIDs and per-channel overflow trigger a stream reset. Use `onChannelError` to observe failures. An association failure still affects every stream.
- The production file protocol needs ordered, reliable delivery and an application receipt. [Both interop senders](tool/transfer.dart) check the receipt before shutdown. Additional channels in the Chrome harness exercise independent settings and stream reset.

## Standalone API

| Pion operation | Dart equivalent | Behavior |
| --- | --- | --- |
| Dial, Client | `RtcDataChannel.dial`, `RtcDataChannel.client` | Open by ID or adopt an existing SCTP stream. Before ACK, outgoing messages are reliable and ordered. |
| Accept, Server | `RtcDataChannel.accept`, `RtcDataChannel.server` | Reuse a matching stream from `existingChannels` or validate OPEN, write ACK and commit the stream policy. |
| OnOpen, StreamIdentifier | `onOpen`, `opened`, `id` | The opener's callback fires once on ACK. The future also works for negotiated and incoming channels. |
| Read, ReadDataChannel | `read()`, `readDataChannel()` | Return a complete byte array or a record with bytes and a text flag. A null result means EOF. |
| Write, WriteDataChannel | `write(bytes)`, `writeDataChannel(bytes, isString)` | Return the application byte count. Empty messages carry a one-byte SCTP placeholder. |
| Read and write deadlines | `setReadDeadline`, `setWriteDeadline`, `setDeadline` | Accept a DateTime or null. Pending admission and read waits observe changes. An admitted write cannot be recalled. |
| BufferedAmount and low threshold | `bufferedAmount`, `bufferedAmountLowThreshold`, `onBufferedAmountLow` | Use the SCTP stream's queued payload bytes and threshold crossing events. |
| Message and byte counters | `messagesSent`, `messagesReceived`, `bytesSent`, `bytesReceived` | Count application write attempts and completed reads. Exclude control packets and placeholder bytes. |
| Close | `close()`, `done` | Request outgoing stream reset, respond to inbound reset, and wait for both directions via `done`. |
| TryMarshalUnmarshal | `DcepMessage.canRoundTrip` | Test wire structure including opaque channel types and label bytes. Typed decoding additionally validates supported types and UTF-8. |

The typed `messages` stream is single-subscription. Choose it or the pull reader for a channel. Pausing the stream leaves pending data in SCTP receive credit. Reading a raw message preserves the exact octets, including invalid UTF-8. The typed stream preserves a leading U+FEFF and rejects invalid UTF-8. Await writes to respect SCTP backpressure.

## Wire behavior

| DataChannelType | Value | Ordering | Reliability parameter |
| --- | --- | --- | --- |
| `reliable` | 0x00 | Ordered | Ignored |
| `reliableUnordered` | 0x80 | Unordered | Ignored |
| `partialReliableRexmit` | 0x01 | Ordered | Maximum retransmissions |
| `partialReliableRexmitUnordered` | 0x81 | Unordered | Maximum retransmissions |
| `partialReliableTimed` | 0x02 | Ordered | Lifetime in milliseconds |
| `partialReliableTimedUnordered` | 0x82 | Unordered | Lifetime in milliseconds |

The [DCEP codec](lib/src/data_channel/dcep.dart) carries an unsigned 16-bit priority, a 32-bit reliability parameter and two UTF-8 byte lengths of up to 65,535 each. OPEN and ACK use PPID 50. The [application codec](lib/src/data_channel/message.dart) handles 51, 53, 56 and 57. See [RFC 8832](https://www.rfc-editor.org/rfc/rfc8832.html) and [RFC 8831](https://www.rfc-editor.org/rfc/rfc8831.html).

## Implementation differences

- Go returns data in a caller-supplied buffer. Dart returns complete messages, uses futures and callbacks, and consumes DCEP independently of application reads. An ACK that arrives before the opener registers its handler is retained. The managed transport enforces role parity while the standalone stream API leaves ID assignment to the caller.
- Pion sends a four-byte ACK. Chrome can reply with a single-byte ACK and set the unordered flag on an unordered stream. Dart accepts both and always sends ordered, reliable DCEP. Application data uses the selected policy after the handshake or immediately for negotiated channels.
- Pion v1.6.4 uses an 8,192-byte server buffer for OPEN. Account for its 12-byte header when choosing label and protocol lengths for Pion. Dart's codec supports the complete field range. The active transport's SCTP and application limits still apply.
- The default standalone reader follows Pion when it encounters unknown user PPIDs and exposes them as binary. The strict WebRTC transport rejects them. Typed OPEN parsing rejects invalid UTF-8 and unsupported channel types before ACK. The standalone API exposes `onControlError` for unexpected control packets. Go logger factories and buffer-specific errors have no direct Dart equivalent.
- The default priority is 256. Priority zero is accepted on the wire. The Dart weighted scheduler uses a minimum weight of one. The SCTP layer falls back to reliable delivery when partial reliability was not negotiated.

## Verification

[Codec tests](test/dcep_test.dart) compare the pinned OPEN and ACK vectors, integer bounds, UTF-8 lengths and a seeded malformed-input corpus. [Shared fixtures](test/fixtures/pion/dcep.json) also run through [Pion's own wire parser](../../tools/webrtc_interop/payloads_test.go). [Lifecycle tests](test/datachannel_lifecycle_test.dart) cover deadlines, buffer thresholds, early messages, cancellation, stale handles and reset. [Transport tests](test/datachannel_transport_test.dart) cover simultaneous opens, parity, ID exhaustion, rejection and independent channels.

[Direct live tests](test/live_pion_datachannel_test.dart) use a [Pion endpoint](../../tools/webrtc_interop/datachannel_echo.go) over loopback UDP without DTLS, exclusively as a test harness. The suite covers all six channel types across both opening roles and negotiated mode, control loss, partial reliability, reassembly, counters, stream reuse and ABORT.

The December 17, 2026 Windows run passed 779 Dart package tests, including 28 direct DataChannel cases. All 32 top-level Go harness tests passed, along with the original `github.com/pion/datachannel` tests. The [Pion](test/live_pion_test.dart) and [Chrome](test/live_chrome_test.dart) WebRTC harnesses then transferred [studio-demo.mp4](../../docs/images/studio-demo.mp4) using Dart AOT, Pion WebRTC v4.2.30 and Chrome 159 on one PC.

| Opening mode | Pion paths | Chrome paths |
| --- | ---: | ---: |
| Prearranged stream 0 | 7/7 | 5/5 |
| Dart opens stream 1 with DCEP | 7/7 | 5/5 |
| Receiver opens stream 0 with DCEP | 7/7 | 5/5 |

All 36 receipts matched 617,823 bytes, 38 binary messages and SHA-256 `30e852d431650942765a14c87faaf153b1ceb2ca20d3078d6248ff5b6df53e7f`. All 15 Chrome runs decoded a 720 × 1280 frame from the 3.5-second clip. Each in-band Chrome run also exchanged four text and binary echoes, including both empty forms, and completed reset of the second channel. A separate 48 MiB synthetic transfer on a Dart-opened channel to Pion completed in 2,024 ms including connection setup and shutdown.

Both peers used direct UDP on loopback and a private IPv4 interface, direct ICE-TCP and TURN over UDP or TCP. Pion additionally tested TURN over TLS and DTLS. The tests used loopback TURN servers. The results do not cover phones, Safari, actual carrier NAT or deployment of the signaling service.

### Reproduce

From `tools/webrtc_interop` on Windows, use the pinned Go module and the Dart VM.

```powershell
go test -mod=readonly -count=1 github.com/pion/datachannel
go test -count=1 ./...
go build -trimpath -o build/webrtc-interop.exe .
$env:PION_INTEROP = (Resolve-Path '.\build\webrtc-interop.exe').Path
$env:CHROME_EXECUTABLE = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
Set-Location ..\..\packages\pam_punk_webrtc
dart pub get
dart analyze --fatal-infos
dart test -r expanded test/dcep_test.dart test/datachannel_lifecycle_test.dart test/datachannel_transport_test.dart test/live_pion_datachannel_test.dart
dart test -r expanded test/live_pion_test.dart test/live_chrome_test.dart
$env:PION_MDNS_INTERFACE = 'auto'
$env:ICE_LONG_TESTS = '1'
dart test --concurrency=2 -r expanded
```

To run the MP4 matrix from the package directory, keep the same environment variables. For a single route choose the corresponding mode and transport flags.

```powershell
dart compile exe tool/pion_interop.dart -o build/pion_interop.exe
dart compile exe tool/chrome_interop.dart -o build/chrome_interop.exe
$clip = '..\..\docs\images\studio-demo.mp4'
foreach ($mode in @('', '--dcep-dart', '--dcep-remote')) {
  $channel = @()
  if ($mode) { $channel = @($mode) }
  foreach ($route in @('', '--interface', '--tcp', '--relay', '--relay-tcp', '--relay-tls', '--relay-dtls')) {
    $network = @()
    if ($route) { $network = @($route) }
    if ($route -eq '--interface') { $network += 'auto' }
    .\build\pion_interop.exe $env:PION_INTEROP --file $clip @channel @network
    if ($LASTEXITCODE) { throw 'Pion transfer failed' }
    if ($route -in @('--relay-tls', '--relay-dtls')) { continue }
    .\build\chrome_interop.exe $env:CHROME_EXECUTABLE --file $clip @channel @network
    if ($LASTEXITCODE) { throw 'Chrome transfer failed' }
  }
}
.\build\pion_interop.exe $env:PION_INTEROP --size 50331648 --dcep-dart --interface auto
```
