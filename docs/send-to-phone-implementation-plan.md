# Send to Phone implementation plan

December 17, 2026 · Proposed design for Pam Punk Studio on Windows

A user exports a clip, scans a QR code with a phone and receives the finished MP4 in Safari or Chrome. The phone can share the file or download it. The computer and phone can use different networks. Neither device needs a Studio account. The phone needs no installed Studio app.

**Decisions.** Port the data transport from Pion into a separate, pure Dart package. Host the receiver and signaling on our existing HTTPS server. Prefer a direct WebRTC DataChannel. Configure STUN for address discovery and TURN for networks that require a relay. Signaling handles setup only. TURN forwards encrypted packets and consumes bandwidth without storing a clip.

**Product promise.** “Your clip is encrypted in transit. If a direct connection fails, a relay can forward it. We do not store your clip.” A successful transfer means the browser verified the file. Saving it to Photos or posting it requires a user action. The phone's own backup and download settings still apply.

**Stage A results.** The [standalone Dart package and crypto measurements](../packages/pam_punk_webrtc/README.md), [source inventory](../packages/pam_punk_webrtc/PORTING.md) and [Pion reference harness](../tools/webrtc_interop/README.md) are available. The reference mode runs two Pion peers.

**Early interoperability result.** The [Dart sender and Pion receiver](../packages/pam_punk_webrtc/README.md#live-dart-to-pion-transfer) and the [Chrome receiver](../packages/pam_punk_webrtc/README.md#live-dart-to-chrome-transfer) transferred the Studio MP4 with matching SHA-256 over direct UDP, direct ICE-TCP and via an isolated Pion TURN server. Chrome also decoded the first video frame. These runs used one PC. The [port mapping tests](../packages/pam_punk_webrtc/test/ice_path_test.dart) simulate NAT and a lost path. Real carrier NAT, phone delivery, Safari, sustained packet loss and production infrastructure still need testing.

The [standalone DTLS 1.2 port](../packages/pam_punk_webrtc/DTLS_PARITY.md) now drives WebRTC and TURN over DTLS. Its interop matrix exercises the Dart client and server against Pion v3.1.16 across 18 cipher suites, ten signature schemes and eight SRTP negotiation profiles. The production WebRTC integration keeps the passive role and SDP fingerprint checks. Phone testing and independent cryptographic review remain open.

The [standalone SCTP port](../packages/pam_punk_webrtc/SCTP_PARITY.md) drives the negotiated WebRTC channel. Direct tests with Pion v1.12.3 exercise both opening roles, multiple streams, partial reliability, reset, restart, slow readers and injected packet loss. The WebRTC harness records the negotiated DATA format and finishes SCTP shutdown after checking the application receipt.

The [DataChannel port](../packages/pam_punk_webrtc/DATACHANNEL_PARITY.md) supports the original negotiated transfer channel and in-band opening by either endpoint. The Chrome tests open a second channel on the same association, exchange empty and nonempty text and binary messages, close that channel and finish the MP4 on the surviving stream.

The [standalone SDP port](../packages/pam_punk_webrtc/SDP_PARITY.md) parses and writes complete session descriptions. Both Dart peers use it with a bounded data-only profile. The Go harness compares canonical bytes, size estimates and codec metadata with Pion. The WebRTC harness checks the resulting offers and answers in direct and relayed MP4 transfers.

All limits, names and estimates below are proposed starting values. Validate them against the device tests before release.

## 1. First usable flow

1. After a successful local export, choose **Send to Phone** beside **Show in File Explorer**. Keep the existing MP4 and preview available. Start with this action to test the whole flow before adding a third export destination.
2. Studio checks the file and network, opens a temporary session and displays a QR code with a two-minute countdown. Suggest Wi-Fi for large clips and explain that cellular data may be used.
3. The system camera opens **Receive clip** over HTTPS. A tap starts pairing. This keeps link previews from claiming a session. The page never asks for camera, microphone or storage access to connect.
4. Both screens show connection status, then progress based on bytes received. The phone verifies the file, displays a local preview when supported and offers **Share** and **Download**. The PC shows **Received on phone** only after the receipt arrives.
5. A cancelled or failed attempt leaves the export intact. **Try again** creates a fresh QR code and sends from the beginning. Closing the PC dialog after receipt must leave the phone's file usable.
6. Once this works with real exports, add **Export → Send to Phone**. This path renders the edited clip with a phone-specific size and compatibility policy. It does not require a Discord export or a TikTok login.

### Connections and ownership

```text
Studio (Windows)                   Existing host                      Phone
                                  Caddy over TLS
  create session ─── WSS ───────► pam-signaling
  show QR ───────────────────────────── camera scan ───────────────► open link
                                  /receive/ ───────── HTTPS ──────► load page
  accept offer ◄────────────────── relay one SDP offer ◄──────────── create offer
  create answer ─────────────────► relay one SDP answer ───────────► apply answer
  close signaling ◄─────────────── release session ────────────────► close signaling

  UDP or TCP   ◄────────── direct or via TURN, DTLS / SCTP ────────► browser WebRTC
  frozen MP4 ────────────────────► ordered DataChannel ────────────► verify, share or save
  received ◄────────────────────── final receipt ◄────────────────── browser
```

| Module and proposed location | Interface and responsibilities |
| --- | --- |
| `packages/pam_punk_webrtc/` | Answer a data-only SDP offer on a permitted network, expose one ordered reliable channel, enforce transport limits and close cleanly. Independent of Flutter, Studio, the server, QR codes and MP4. |
| `lib/src/phone_transfer/` | Own one transfer attempt, network selection, worker isolate, WSS, QR, file reading, hashing, progress, cancellation and UI state. Depend on the package by path. |
| `backend/cmd/pam-signaling/` and `backend/internal/signaling/` | Serve the receiver and pair two connections in memory. Run as a separate loopback process behind [Caddy](../backend/deploy/Caddyfile). No TikTok credentials or SQLite access. |
| `backend/internal/signaling/web/` | Embed HTML, CSS and JavaScript in the Go binary. Use the browser's WebRTC and file interfaces. Publish assets with the matching signaling version. |
| `tools/webrtc_interop/` | Separate Go module with pinned Pion peers, fixture generator and a command-line test sender. Development and CI only. Keep Pion out of [the production Go module](../backend/go.mod) and the Windows distribution. |

## 2. Deliver in reviewable steps

Effort is in person-days for one engineer familiar with network protocols and this repository. Each row includes its local tests. Estimates exclude waiting for hardware, an independent security review and a possible new H.264 encoder. Re-estimate after C, E and G.

| Step | Depends on | Work and evidence required to finish | Days |
| --- | --- | --- | ---: |
| A. Freeze the interfaces | — | Pin upstream, record port scope and licenses, create isolated package and harness, define wire fixtures. Run Dart AOT crypto vectors and a throughput benchmark on Windows. | 3–5 |
| B. Pairing and receiver | A | Implement the Go process, WSS protocol and page in staging. Two browser peers exchange a synthetic file. Expiry, cancellation, duplicate claims and TikTok isolation pass. | 4–7 |
| C. Prove phone delivery | B | Use the Pion **test sender** on a PC. Scan from real iPhone and Android devices, receive a Studio MP4, verify its digest, test sharing, downloading and importing into a target app. Record results before committing to the export codec. | 3–5 |
| D. Network and SDP | A | Port binary readers, UDP, TCP, STUN, ICE, TURN and SDP. Test direct and relayed pairs with Pion and browsers. Verify that transfer stops when consent expires. | 6–10 |
| E. DTLS | A, D | Complete a mutually authenticated handshake against Pion, verify fingerprints and protected records, exercise loss and rejection cases. Measure AOT cost. | 10–18 |
| F. SCTP | A | Port reliable ordered delivery and flow control over a test datagram interface. Exchange messages with Pion under loss, reordering and slow reads. Pass wraparound and reset tests. | 12–20 |
| G. Dart DataChannel | C, E, F | Compose the stack. Replace the test sender with a Dart CLI using the package. Repeat C with identical fixtures and the same deployed page. Verify the direct transfer survives loss of signaling. | 4–8 |
| H. Studio preview build | G | Wire the result sheet, QR, progress, cancel, retry and exit. Verify a finished MP4 can be sent twice without encoding again. Inspect the release archive for native WebRTC dependencies. | 3–5 |
| I. Phone export | C, H | Add the third destination using the tested codec, a separate size budget, fallback and export regression tests. | 4–7 |
| J. Release verification | I | Finish device, network, memory and lifecycle checks, resolve security findings, document operations, exercise rollback and stage an opt-in release. | 5–10 |

**Checkpoints.** A–C take 10–17 days to test the product idea with original Pion. The Dart port work in A and D–G totals 35–61 days, overlapping the first estimate at A. A–H take 45–78 days for the integrated preview. A–J total 54–95 days. B–C, D–E and F can proceed in parallel after A. Hardware or security findings can extend the schedule.

**Decisions after testing**

- **A and E, performance.** On a recorded reference PC, measure key generation, handshake time, CPU and sustained authenticated encryption with realistic packet sizes in a release build. Use 20 Mbit/s of useful data as an initial target, roughly 20 seconds for 48 MiB. If crypto alone cannot sustain that, profile the Dart implementation before building the full sender.
- **C, codec.** Try the same edited clip as Studio HEVC and as an H.264 control sample. If a target phone can import only H.264, schedule the compatibility work in I before promising that device support. If both fail, isolate the browser save flow first.
- **G, network and memory.** Require repeated transfers on each supported phone with correct hashes and stable memory after cleanup. Verify direct and relayed paths, interface changes, bounded relay traffic and consent expiry. If a phone cannot reliably process the cap, reduce it for the preview and repeat the tests.

## 3. Port Pion into a pure Dart package

### Upstream baseline and rules

Start from [pion/webrtc v4.2.30](https://github.com/pion/webrtc/releases/tag/v4.2.30) and its [module manifest](https://github.com/pion/webrtc/blob/v4.2.30/go.mod). Record resolved commits, checksums, original files, corresponding Dart files, imported tests and intentional deviations in `PORTING.md`. Preserve the [Pion notice](https://github.com/pion/webrtc/blob/v4.2.30/LICENSE) and each dependency's applicable notices in the package and distributed application. Review upstream security fixes against this inventory. Refresh pins in dedicated changes with interoperability results.

| Upstream | Dart implementation under `lib/src/` | Port first |
| --- | --- | --- |
| [stun v4.0.1](https://github.com/pion/stun/tree/v4.0.1) | `stun/` | Binding requests and responses, attributes, integrity and fingerprints |
| [ice v4.4.10](https://github.com/pion/ice/tree/v4.4.10) | `ice/` | Host candidates, pair checks, role handling, nomination, peer-reflexive discovery and consent |
| [sdp v3.0.20](https://github.com/pion/sdp/tree/v3.0.20) | `sdp/`, `ice/sdp_profile.dart` | Session and media model, parser, serializer, JSEP, codec metadata, bounded offer validation and data-only answers |
| [dtls v3.1.16](https://github.com/pion/dtls/tree/v3.1.16) | `dtls/` | Records, handshake flights, certificates, protected application data, alerts and close |
| [sctp v1.12.3](https://github.com/pion/sctp/tree/v1.12.3) | `sctp/` | Association, chunks, windows, retransmission, reassembly, stream reset and shutdown |
| [datachannel v1.6.4](https://github.com/pion/datachannel/tree/v1.6.4) and [webrtc](https://github.com/pion/webrtc/tree/v4.2.30) | `data_channel/`, `web_rtc_peer.dart` | DCEP and negotiated channels, reliability policies, messages, bounded writes, state transitions and teardown |

Translate the selected Pion implementations and their tests. Keep protocol fields, invariants and state transitions traceable to upstream. Replace goroutines, blocking reads and locks with one serialized event loop per peer. Port wire behavior using `Uint8List`, `ByteData` and [RawDatagramSocket](https://api.dart.dev/dart-io/RawDatagramSocket-class.html). Inject datagram delivery and a monotonic clock internally so tests can advance timers and drop, delay, duplicate or reorder packets deterministically.

Build and test in a standalone Dart VM environment at the [project SDK floor](../pubspec.yaml) and the release SDK. Check the package's runtime dependency graph independently from Flutter. Exclude FFI bindings, native plugins, Go processes, libwebrtc, other WebRTC implementations and media libraries. Use reviewed pure Dart cryptographic primitives with secure randomness. Evaluate [Pointy Castle](https://pub.dev/packages/pointycastle) and [crypto](https://pub.dev/packages/crypto) against known vectors, timing risks and release performance before selecting dependencies. A failed feasibility test triggers a design review. Keep the pure Dart requirement intact.

### Public interface

Use `lib/pam_punk_webrtc.dart` for the peer and the standalone `lib/ice.dart` and `lib/stun.dart` APIs for transport tests. The worker owns the peer, the signaling connection and the open file. Flutter receives small state updates and sends cancellation requests. The package can also run in a Dart CLI.

```dart
final peer = WebRtcPeer(
  configuration: WebRtcConfiguration(iceServers: session.iceServers),
);
try {
  final answer = await peer.answer(offer, negotiatedChannelId: 0);
  await signaling.sendAnswer(answer);
  final channel = await peer.connected;
  await exchangeFile(channel, file);
} finally {
  await peer.close();
}
```

- `answer` accepts one validated offer, gathers candidates and returns a complete answer without waiting for connectivity. A second WebRTC negotiation needs a new peer. The standalone ICE agent can restart with new credentials and sockets.
- `connected` resolves once ICE, certificate verification, SCTP and the agreed channel are ready. Buffer early messages within a small bound until the single consumer subscribes. Provide a state stream and typed failures for invalid SDP, policy rejection, timeouts, failed authentication, transport failure and local closure.
- `channel.messages` preserves text and binary message boundaries. Expose the effective send limit. `sendText` and `sendBytes` wait for bounded queue capacity. Define input ownership through completion. A completed write means accepted into the transport queue. The receiver confirms delivery separately.
- `close` is idempotent at every stage. Settle pending reads, writes and connection futures, stop timers and close sockets once. A bounded graceful shutdown may fall back to immediate disposal. Never require a remote response for local cancellation.

### Protocol milestones

**D · SDP and ICE.** The phone offers one `m=application` section using `UDP/DTLS/SCTP webrtc-datachannel`, `setup:actpass` and complete ICE gathering. Preserve MID and any valid single-entry BUNDLE group. Parse session and media attributes with correct precedence, ICE credentials, SHA-256 fingerprint, SCTP port and [message limits](https://www.rfc-editor.org/rfc/rfc8841.html#section-6). Default an absent limit to 65,536 bytes. A zero value still obeys local memory limits. Reject conflicting attributes, unsupported sections and oversized inputs. Test against captured, sanitized Chrome, Safari and Pion offers.

- Supply both peers with the configured STUN and TURN endpoints and short-lived TURN credentials. Use [STUN](https://www.rfc-editor.org/rfc/rfc8489.html) Binding with transaction matching, short-term credentials, MESSAGE-INTEGRITY, FINGERPRINT, PRIORITY, role attributes and USE-CANDIDATE. The phone starts controlling, Studio controlled. Support triggered checks, nomination, duplicates, timeouts and role conflict handling. Use [packet demultiplexing](https://www.rfc-editor.org/rfc/rfc7983.html) for STUN and DTLS on the same socket.
- Gather UDP host candidates on usable IPv4 and IPv6 interfaces, including routable addresses. Allow direct ICE-TCP with active and passive roles. See [ICE compatibility](../packages/pam_punk_webrtc/ICE_PARITY.md) and [STUN compatibility](../packages/pam_punk_webrtc/STUN_PARITY.md) for tested options and differences from Pion. Optional bind addresses narrow the selection. STUN discovery uses the same socket as connectivity checks. TURN allocations use separate sockets. Test multiple adapters and VPNs.
- Enforce transport policy, address family, candidate limits and authentication. Permit peers beyond the local prefix. Use the nominated pair for application data. Test direct and forced relay policies, expired credentials, blocked UDP and changes of network.
- A browser may hide its IP behind a `.local` candidate. Try bounded mDNS queries or learn its peer-reflexive address from a valid inbound check via [ICE §7.3.1.3](https://www.rfc-editor.org/rfc/rfc8445.html#section-7.3.1.3). Never resolve arbitrary SDP hostnames through unicast DNS. Maintain [consent freshness](https://www.rfc-editor.org/rfc/rfc7675.html#section-5.1) and stop sending when consent expires.

**E · DTLS.** Answer with `setup:passive` and configure the reference sender the same way. Implement the [WebRTC DTLS 1.2 baseline](https://www.rfc-editor.org/rfc/rfc8827.html#section-6.5) with P-256, `TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256`, ephemeral self-signed certificates and [extended master secret](https://www.rfc-editor.org/rfc/rfc7627.html). Validate offered extensions in the phone tests. Negotiate the `use_srtp` profile required by [Pion](https://github.com/pion/webrtc/blob/v4.2.30/dtlstransport.go#L644-L701) without creating media sessions.

Implement [record and flight handling](https://www.rfc-editor.org/rfc/rfc6347.html), bounded fragment reassembly, transcript validation, epochs, sequence numbers, nonce uniqueness, replay protection, alerts and retransmissions. Verify certificate possession, the exact signaled fingerprint and Finished before delivering application data. Test stale records, lost flights, bad signatures, tags and fingerprints. Never weaken verification to pass a device test. Require an independent review of the crypto integration and state machine before general release.

**F · SCTP.** Start the association on both sides as [RFC 8841 §9.3](https://www.rfc-editor.org/rfc/rfc8841.html#section-9.3) requires, even when Dart is the passive DTLS endpoint. Port the [SCTP state machine](https://www.rfc-editor.org/rfc/rfc9260.html) over [DTLS](https://www.rfc-editor.org/rfc/rfc8261.html). Include simultaneous INIT, cookies, verification tags, CRC32c, DATA/SACK, TSN and stream sequence arithmetic, fragmentation, duplicate suppression, retransmission timers, fast recovery, congestion and receiver windows, heartbeats, [stream resets](https://www.rfc-editor.org/rfc/rfc6525.html), shutdown and abort. Account for DTLS overhead in the UDP packet budget. Bound queued and incomplete messages. Test a stalled reader, zero window, packet loss, wraparound and repeated teardown.

**G · DataChannel.** Both sides create [the same manually negotiated channel](https://www.w3.org/TR/webrtc/#rtcdatachannel) with label `transfer`, ID 0, ordered delivery and full reliability. Verify the [WebRTC payload identifiers](https://www.rfc-editor.org/rfc/rfc8831.html#section-6.6) for text, binary and empty messages. Test with Pion and real browsers, including receipt of the first message immediately after open.

This is a data-only interoperability profile. The package also supports dynamic DCEP opening, multiple channels, partial reliability, unordered delivery and interleaving. Keep the file channel reliable and ordered. Defer WebRTC renegotiation. TURN over DTLS currently requires a trusted certificate pin or a custom authenticated dialer. Negotiate only implemented extensions. Track gaps against [RFC 8835](https://www.rfc-editor.org/rfc/rfc8835.html#section-3.4) before claiming general WebRTC support. No RTP, RTCP, encoders, decoders or media tracks belong in the package.

## 4. Signaling and the HTTPS page

Keep the existing [Go desktop request checks](../backend/internal/service/api.go) and [deployment](../backend/README.md#hosted-production) intact. They deliberately exclude browser requests. Route only `/receive/` and its assets plus `/v1/transfers/connect` to a new Go process on `127.0.0.1:18081` before Caddy's final 404. Use a separate systemd user unit and an independent Studio setting, `PAM_TRANSFER_ORIGIN`. An empty setting disables this feature. Allow only the configured HTTPS origin and corresponding WSS endpoint in released builds.

### One connection per role

Use a secure WebSocket for [signaling](https://webrtc.org/getting-started/peer-connections#signaling). The sender owns the socket that created the invitation. The receiver proves possession of its single-use QR ticket. Keep state in memory. Exchange one complete offer and one complete answer without trickle ICE.

Provision the STUN and TURN service separately from HTTPS and WSS. It needs publicly reachable listeners and a UDP relay port range. Offer TURN over UDP, TCP and TLS for clients on different networks. Issue time-limited credentials to paired clients before gathering. Keep the signing secret server-side. Limit allocations, bandwidth and allowed destinations. Measure relay traffic and cost. The current Pion helpers run only in the test harness.

| Order | Message and direction | Required behavior |
| --- | --- | --- |
| 1 | Studio → server · `create` | Require protocol version 1. Return `created` with a 256-bit random base64url ticket and 120-second lifetime. Bind sender authority to this socket. Keep only a ticket digest for matching. |
| 2 | Studio → camera · QR | Encode `https://<origin-host>/receive/#<ticket>` locally. The [fragment](https://developer.mozilla.org/en-US/docs/Web/URI/Reference/Fragment) stays out of the initial HTTP request. The page reads it once, clears it with `history.replaceState` and holds it in memory. A GET never consumes an invitation. |
| 3 | Browser → server · `join` | After the tap, gather candidates and send version, ticket and complete SDP offer. Atomically claim an unexpired invitation for one receiver. Erase the ticket digest, start a 30-second negotiation deadline and forward only `offer` to Studio. |
| 4 | Studio → server → browser · `answer` | Relay one answer for the claimed session. Reject out-of-order frames. The receiver applies the answer and sends `applied`. |
| 5 | Server → both · `paired` | Notify both, delete state and close both WSS connections. Continue ICE, DTLS, SCTP and all file activity independently. Establishment has its own bounded deadline. |
| Any pending step | Either peer → server · `cancel` or disconnect | Invalidate the session, notify the remaining peer and free sockets and timers. Expiry, server restart and a lost reply require a new QR. Never interrupt an already working direct channel on signaling loss. |

**Trust and limits.** The first valid holder of the QR can receive the file. Keep the QR visible only while waiting. Warn users against sharing it or showing it on a livestream. The host serves executable JavaScript and sees connection addresses, ticket and SDP during pairing. Treat it as trusted. A fragment alone does not authenticate the host or conceal the ticket once the browser sends it through WSS.

Validate the Host and require the exact HTTPS Origin on browser joins. Enforce the role on every message. Treat session creation as anonymous and rate-limit it. Ignore cookies. Cap concurrent sockets, sessions, attempts per source IP, message count, read time and outbound queue size. Reject binary frames, unknown messages and **reassembled** UTF-8 JSON messages larger than 32 KiB. Enforce the limit inside Go after upgrade. Exercise [Caddy reloads](https://caddyserver.com/docs/caddyfile/directives/reverse_proxy), idle timeouts and ping/pong across the full QR lifetime.

Serve only bundled assets with a restrictive Content Security Policy permitting the configured WSS endpoint and local blob previews. Disable framing, external scripts, analytics, caching and referrer disclosure. Keep secrets, IP addresses, SDP, filenames and frame bodies out of application logs and crash reports. Record aggregate stage counts, durations and reason codes. Test the same restrictions in the proxy.

## 5. File protocol and receiver

Keep this protocol in Studio and the web page. Version it separately from signaling. Run the same fixtures through the Go test sender, Dart and JavaScript. Use a single ordered channel so file boundaries and control messages cannot overtake each other. Encode controls as UTF-8 JSON objects up to 1 KiB with a `type` field. Send raw file chunks without base64. Reject unexpected messages in each state.

| Direction | Message | Receiver rule |
| --- | --- | --- |
| PC → phone | Text `begin` with version, byte length, MIME `video/mp4` and chunk size | Require one file, a positive bounded integer length and supported version. Use a generated name such as `Pam-Punk-Clip.mp4`. No local paths or source names. |
| Phone → PC | Text `ready` | Start reading only after the phone accepts the announced size. |
| PC → phone | Binary messages | Append in order. Limit each to the smaller of 16 KiB and the negotiated outbound limit. Reject overflow, unexpected types and invalid chunk lengths. |
| Phone → PC | Text `progress` with cumulative bytes | Throttle UI updates to at most ten per second. Validate monotonic counts. Separate bytes received from bytes queued. |
| PC → phone | Text `end` with length and SHA-256 of the streamed bytes | Require an exact byte count. Compute the receiver digest independently and compare before exposing the file. |
| Phone → PC | Text `received` with matching length and digest | Only this receipt completes the PC transfer. On a lost receipt show **Could not confirm receipt**. Let the user check the phone before retrying. |
| Either direction | Text `cancel` or `error` with a bounded reason code | Stop reading, release partial buffers, tear down the peer and keep the PC export. Never accept further payloads after a terminal state. |

- Read a stable file handle in the worker and hash incrementally. Check size and modification metadata at both ends of the read. Abort if the export disappears or changes. Bound application writes and unacknowledged SCTP buffers using [Pion flow control](https://github.com/pion/webrtc/tree/v4.2.30/examples/data-channels-flow-control) as the reference. Start with a 1 MiB sender queue and resume below 256 KiB. Cap outstanding work even if the network stops. Use a 30-second no-progress timeout during transfer and a separate verification timeout. Test cancellation in every phase.
- Start with a **48 MiB** browser file cap. Allocate only after validating `begin`. Use one bounded buffer with an offset, check SHA-256 with [Web Crypto](https://developer.mozilla.org/en-US/docs/Web/API/SubtleCrypto/digest), then build a `File`. Measure peak memory including hashing, preview and file copies on low-memory phones. Revoke object URLs on replacement or page exit. Revisit larger files only after measuring a viable storage strategy.
- Use [Web Share](https://www.w3.org/TR/web-share/) only after a fresh tap with `navigator.canShare({files: [file]})`. Handle actual share failure and dismissal. Always offer a local download. [Chromium checks a 50 MiB total](https://chromium.googlesource.com/chromium/src/+/main/third_party/blink/renderer/modules/webshare/navigator_share.cc) at share time. This limit applies to sharing, independently of WebRTC.
- Explain [iPhone Downloads](https://support.apple.com/en-us/102440) and [Android Downloads](https://support.google.com/chrome/answer/95759?co=GENIE.Platform%3DAndroid&hl=en) if sharing is unavailable. Verify the path from the downloaded video to the device's gallery and the supported posting apps. Never report a successful save or post from a transfer receipt.

## 6. Studio integration

**Step H.** Add a path dependency in [pubspec.yaml](../pubspec.yaml) only once G passes. Start from [ExportSession.output](../lib/src/export/export_session.dart) after `ExportStatus.succeeded`. Add the action to [the completed local actions](../lib/src/export/export_result_sheet.dart) and keep the TikTok `postBuilder` branch unchanged. Do not start a network session on export completion or widget rebuild.

- Let [the editor](../lib/src/editor/editor.dart) own at most one `PhoneTransferSession`. Its interface exposes start, cancel, retry and immutable progress snapshots. Keep the export sheet mounted while the transfer view is open. Route Escape, close, app exit and disposal through the same cleanup. Invalidate old attempt IDs before retrying. Return to the preview without deleting the MP4.
- Use `preparing → waitingForScan → connecting → sending → verifying → received`. Include `expired`, `cancelled`, `unconfirmed` and `failed` outcomes. Explain missing files, expired QR, handshake failure, interrupted transfer and integrity failure. Distinguish a failed relay allocation from a blocked direct route. Do not automatically change firewall settings or upload a fallback copy.
- Follow the [UI guide](ui-components.md). Use `CustomButton`, `PunkProgressBar`, shared themes, original `PunkGlyph` drawings via `PunkIcon`, `Gap` and [English localization entries](../lib/l10n/app_en.arb). Generate the QR matrix offline with a reviewed [Dart QR encoder](https://pub.dev/packages/qr). Preserve contrast, integer module sizing and a four-module quiet zone across theme and scaling changes. Test real scans, keyboard focus, reduced motion, text scaling and the narrow layout.

**Step I.** Add `ExportProfile.phone` in [the drawer](../lib/src/export/export_drawer.dart) and a distinct destination policy in [ExportPlan](../lib/src/export/encoding_plan.dart). Audit every `isTikTok` branch, summary, retry, encoder switch and submission check. Preserve Discord's strict 20,000,000-byte upper bound and all TikTok limits and approval steps. Keep the source aspect ratio, edits, speed, rotation and audio choices. Target up to 1080p and 60 fps where the budget permits. Lower bitrate, resolution or frame rate explicitly when needed. Check the actual output size before pairing.

[VideoEngine](../lib/src/media/video_engine.dart) produces HEVC (`hvc1`) with optional AAC. The [bundled encoder list](../windows/ffmpeg/build-runtime.sh) excludes H.264. Test actual HEVC exports for playback and import in C. If required for target phones, add an H.264 compatibility path in the exporter, including a tested software fallback. Review [toolchain preparation](../windows/ffmpeg/prepare-runtime.cmake), [staging](../windows/ffmpeg/stage-runtime.sh), [release packaging](../tools/build_release.ps1), licensing, hardware fallback and clean-machine playback. Estimate this separately after C. Keep codec work outside the Dart WebRTC package.

## 7. Verification and rollout

| Check | Required evidence |
| --- | --- |
| Package isolation | Run `dart pub get`, `dart analyze`, `dart test` and compile a CLI with `dart compile exe` from the package without Flutter or a Go installation. Inspect runtime dependencies and run the executable on clean Windows x64. |
| Protocol correctness | Upstream vectors, deterministic packet traces, malformed input and controlled loss at 0%, 1% and 5%. Include reorder, duplicate and dropped handshake packets, delayed SACKs, over 65,536 ordered messages, reset, wrong fingerprint and exhausted buffers. Every successful run must match the input bytes exactly. |
| Interoperability | Pion ↔ Dart, Pion ↔ browser and Dart ↔ browser using the same negotiated channel. Run the standalone Go harness separately. Capture stage timings, throughput and peak memory for 1, 20 and 48 MiB, including a final short chunk. Reject 48 MiB plus one byte before allocation. |
| Server | Run `go test ./...` and `go test -race ./...` in the backend. Test two simultaneous scans, hostile origins, replay, bad JSON, oversized frames, expiry, disconnect, restart and resource cleanup. Validate the staged Caddy config and regression-test existing TikTok browser rejection. |
| Routing and privacy | Test Ethernet, Wi-Fi, guest isolation, cellular, carrier NAT, VPNs, multiple adapters, UDP blocking and firewall denial. Inspect selected pairs and relay byte counts. A direct LAN transfer should survive loss of internet access. A relayed transfer should stop when consent expires. Check that no HTTP file upload or storage fallback exists. |
| Phones | Record actual iOS/Safari and Android/Chrome versions, permissions and app versions. Test QR, mDNS, screen lock, backgrounding, low memory, preview, Share cancellation, Download and import into Reels, Shorts and Telegram. Record unsupported combinations and fallback steps. No live posts required. |
| Studio | Run `flutter analyze` and `flutter test`. Extend [sheet](../test/export_result_sheet_test.dart), [session](../test/export_session_test.dart), [drawer](../test/export_drawer_test.dart), [encoding](../test/encoding_plan_test.dart) and [TikTok](../test/tiktok_post_panel_test.dart) coverage. Run a Windows release smoke test with cancel, retry, file mutation, exit and repeated transfers. Check socket, timer, isolate and memory use returns to baseline. |

Add separate CI jobs for the package, Go harness, backend and Flutter checks. Keep phone tests as a recorded release checklist. Use synthetic clips and temporary test credentials. Publish only sanitized results. The first acceptance record should include platform, browser, codec, bytes, connect time, transfer time, verification result, peak memory, share targets and recovery behavior.

1. Deploy the page and signaling to staging first. Check the current and previous supported client versions, rejected version handling and cleanup on server restart. Ship the desktop feature disabled by default until G passes.
2. Distribute an opt-in H build. Measure real device results before enabling the new export profile. Resolve security review findings and document supported networks, codec choices, size limits, user actions and privacy in the user guide and backend runbook.
3. Roll out the compatible server before enabling the release client. To roll back, disable new invitations, let active channels finish, restore the prior signaling binary and page together, then disable the client entry point in the next build if needed. Keep local exports and TikTok operational.

**Next validation.** Reuse the recorded control messages and paired descriptions in B. Exercise D–G with separate devices, real networks and temporary TURN credentials. Keep the reference harness separate from the released application.
