# SCTP compatibility with Pion

The reference is [pion/sctp v1.12.3](https://github.com/pion/sctp/tree/4e38171763d953acec55808fb0e52da7bc479ce1), pinned by the [Go harness](../../tools/webrtc_interop/go.mod). The [Dart entry point](lib/sctp.dart) implements a single SCTP association over a supplied datagram transport. It runs on the Dart VM. The Go binary is required only by the reference tests.

## Two integration levels

[WebRtcPeer](lib/src/web_rtc_peer.dart) supports [in-band DCEP and negotiated DataChannels](DATACHANNEL_PARITY.md). The original file-transfer profile uses one reliable, ordered channel on stream 0. It starts SCTP after the DTLS handshake, limits messages to 16 KiB or the smaller SDP limit and sets the SCTP MTU to 1,152 bytes. The peer exposes `sctpMetadata` and `sctpStats`. After verifying the file receipt, call `shutdown()` for bounded graceful shutdown or `close()` for immediate cancellation.

Use [SctpAssociation](lib/src/sctp/association.dart) directly for multiple streams, custom scheduling, or a different datagram transport. Deliver each received packet exactly once to the same association. A synchronous transmit callback must either accept the whole packet or throw. The application owns the underlying transport and its lifetime.

```dart
import 'dart:async';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/sctp.dart';

Future<void> sendAndVerifyEcho(
  Stream<Uint8List> incoming,
  void Function(Uint8List) transmit,
  Uint8List payload,
) async {
  final association = SctpAssociation(transmit: transmit);
  final subscription = incoming.listen(
    association.receive,
    onDone: association.close,
    onError: (Object _) => association.close(),
  );
  try {
    association.start();
    await association.connected;
    final stream = association.openStream(7, defaultPayloadType: 53);
    stream.setReadDeadline(DateTime.now().add(const Duration(seconds: 10)));
    await stream.write(payload);
    final echo = await stream.read();
    if (echo == null || echo.ppid != 53 || echo.bytes.length != payload.length) {
      throw StateError('Missing or invalid SCTP echo');
    }
    for (var i = 0; i < payload.length; i++) {
      if (payload[i] != echo.bytes[i]) throw StateError('SCTP echo mismatch');
    }
    await association.shutdown();
  } finally {
    association.close();
    await subscription.cancel();
  }
}
```

- Both endpoints can call `start()` for simultaneous open. A passive endpoint calls `start(passive: true)`. For SNAP, exchange the two fresh `localInit` values over authenticated signaling before passing `remoteInit` to `start`. Explicit local tokens must match the configured capabilities and buffer size.
- Use `acceptStream()` or `onStream` for peer-created streams. A full accept queue leaves the new TSN unacknowledged for retransmission. An application can have one pending accept and one pending read per stream. `read()` returns a whole message with PPID, bytes and ordering. It returns null after an inbound reset and any queued messages.
- `write()` copies admitted bytes. Await each write. Completion signals local capacity. Use an application receipt to confirm content and integrity. Deadlines apply to reads and admission of blocked writes. Changing a deadline updates its pending wait. A deadline cannot retract a message already admitted to the transport.
- `setReliabilityParams` selects unordered delivery and either a retransmission limit or a lifetime. The association falls back to reliable delivery when the peer lacks the matching FORWARD-TSN capability. PPID 50 (DCEP) always uses ordered, reliable delivery.
- `stream.close()` requests an outgoing reset and waits for its response. A peer that also wants to close should reciprocate after reading EOF. A stream can drain complete messages after reset and after graceful shutdown. Immediate local cancellation and ABORT discard queued data. The association protects reused IDs from late duplicate requests.
- Standalone defaults are port 5000, 65,535 advertised streams per direction, a 1,191-byte MTU, a 65,536-byte send limit, 1 MiB of receive credit and a 1 MiB sender high watermark. The compatibility callback `onMessage` without explicit configuration selects the earlier fixed-channel test profile. Pass `SctpConfig()` to use the standalone defaults with that callback.

## Coverage

| Pion behavior | Dart implementation | Evidence |
| --- | --- | --- |
| Ports, verification tags, padding, chunk bundling, CRC-32C and directional zero checksums | [Packet and TLV codecs](lib/src/sctp/packet.dart) | [Pion INIT vector](test/sctp_test.dart), [control tests](test/sctp_control_test.dart) |
| Client, server, simultaneous open, T1, cookie replay, restart, signed tie-tags and SNAP | [Handshake](lib/src/sctp/init.dart) | [Association tests](test/sctp_association_test.dart), [live Pion](test/live_pion_sctp_test.dart) |
| Stream acceptance, PPIDs, mutable deadlines, buffer thresholds and priority | [Stream](lib/src/sctp/stream.dart) | [Association tests](test/sctp_association_test.dart) |
| DATA, I-DATA, SSN, TSN and MID wraparound, ordered and unordered reassembly, gap reports and duplicate suppression | [Receive window](lib/src/sctp/receive_window.dart), [reassembly](lib/src/sctp/reassembly.dart) | [Receiver tests](test/sctp_receive_test.dart), [lossy path](test/sctp_path_test.dart) |
| Slow start, congestion avoidance, SRTT, RTO, T3, fast recovery, RACK, tail loss probes, zero-window probes | [Sender](lib/src/sctp/send_window.dart), [congestion](lib/src/sctp/congestion.dart), [recovery](lib/src/sctp/send_recovery.dart) | [Virtual clock tests](test/sctp_sender_test.dart), [lossy path](test/sctp_path_test.dart) |
| Weighted fair and round-robin scheduling, custom I-DATA selection, partial reliability, FORWARD-TSN and I-FORWARD-TSN | [Scheduler](lib/src/sctp/send_scheduler.dart), [options](lib/src/sctp/sender_options.dart), [recovery](lib/src/sctp/send_recovery.dart) | [Sender tests](test/sctp_sender_test.dart), [live Pion](test/live_pion_sctp_test.dart) |
| Outgoing SSN reset, deferred responses, retry, stream reuse | [RE-CONFIG](lib/src/sctp/reconfig.dart) | [Association tests](test/sctp_association_test.dart), [live Pion](test/live_pion_sctp_test.dart) |
| HEARTBEAT, ERROR, ABORT, SHUTDOWN, T2 and reflected COMPLETE | [Control](lib/src/sctp/control.dart) | [Control tests](test/sctp_control_test.dart), [live Pion](test/live_pion_sctp_test.dart) |

The wire references are [SCTP](https://www.rfc-editor.org/rfc/rfc9260.html), [partial reliability](https://www.rfc-editor.org/rfc/rfc3758.html), [interleaving](https://www.rfc-editor.org/rfc/rfc8260.html), [stream reconfiguration](https://www.rfc-editor.org/rfc/rfc6525.html), [WebRTC DataChannels](https://www.rfc-editor.org/rfc/rfc8831.html) and [zero checksums](https://www.rfc-editor.org/rfc/rfc9653.html).

## Differences and limits

- Dart uses callbacks, futures, monotonic timers and an externally owned transport. The scheduler callback receives immutable heads and returns a stream ID. Go connection ownership, goroutines, logger factories and mutable scheduler queues have no identical Dart API.
- The sender retains gap-acknowledged fragments until cumulative progress so it can handle SACK reneging. A timed message can expire before a retransmission attempt. Exact congestion trajectories and retransmission times can differ from Go.
- Receive credit includes unread application data. When credit is exhausted, hole filling can exceed it by at most one message. The receiver reports duplicate TSNs and checks fragment boundaries, tags, port pairs and mandatory checksums strictly. Malformed or conflicting fragments can produce different error handling from Pion.
- An authenticated restart cookie binds the preceding association's tags, the replacement tag, the next TSN, issue time and peer INIT with HMAC-SHA256. Competing offers expire once one succeeds. The initial handshake uses an opaque random state cookie for a single peer on one transport.
- Enable reception of zero checksums only on a transport providing equivalent integrity protection such as DTLS. As in Pion, the peer's offer controls outgoing zero checksums independently. INIT, COOKIE ECHO and reflected SHUTDOWN COMPLETE always include CRC-32C. The bare UDP tests are confined to loopback.
- The pinned Pion helper can answer a Dart heartbeat with a Heartbeat Info parameter. Pion’s own active heartbeat and ACK parser have [limitations](../../tools/webrtc_interop/README.md). The Dart tests check both directions with an opaque probe and verify timeout behavior.
- The association supports the outgoing SSN reset used by Pion and WebRTC. General stream-count renegotiation, multihoming, address management and a kernel SCTP socket API are outside this transport. The tests demonstrate feature interoperability. They do not prove behavior identical to every upstream test, packet trace or timing edge.

## Reproduce

From `tools/webrtc_interop` on Windows with the pinned Go toolchain installed, run the following commands.

```powershell
go test -mod=readonly -count=1 github.com/pion/sctp
go test -count=1 ./...
go build -trimpath -o build/webrtc-interop.exe .
$env:PION_INTEROP = (Resolve-Path '.\build\webrtc-interop.exe').Path
$env:CHROME_EXECUTABLE = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
Set-Location ..\..\packages\pam_punk_webrtc
dart pub get
dart analyze --fatal-infos
dart test -r expanded test/sctp_test.dart test/sctp_association_test.dart test/sctp_control_test.dart test/sctp_sender_test.dart test/sctp_receive_test.dart test/sctp_path_test.dart test/live_pion_sctp_test.dart
dart test -r expanded test/live_pion_test.dart test/live_chrome_test.dart
$env:PION_MDNS_INTERFACE = 'auto'
$env:ICE_LONG_TESTS = '1'
dart test --concurrency=2 -r expanded
```

On December 17, 2026, the Windows run passed 165 SCTP tests, including 29 with upstream Pion. The original SCTP integration run passed 696 package tests with the live peers, mDNS and long ICE checks enabled. The Go harness and the pinned upstream SCTP test suite passed separately.

The direct harness tests both roles and wire formats with real Pion processes. They include 256 KiB over two streams with bidirectional loss, duplicates and reordering, a 4 KiB receiver window, timed and retransmission-limited delivery, three restarts and stream reuse. The in-memory path tests also transfer 1 MiB across two streams per format and verify SHA-256. [WebRTC results](README.md#windows-interoperability-results) cover the real MP4 over direct and relayed ICE paths on one Windows host.
