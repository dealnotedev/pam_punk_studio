# Send to Phone browser test

Use Node.js 22.4 or later and Chrome. Playwright Core uses the installed browser. Set `CHROME_EXECUTABLE` to select a specific Chrome executable.

## Local build

Run from the repository root with Go 1.26 or later.

```powershell
go -C backend build -o ../build/pam-signaling-check.exe ./cmd/pam-signaling
Set-Location tools/phone_transfer
npm.cmd ci --ignore-scripts
node browser-test.mjs ../../build/pam-signaling-check.exe
```

The script starts its own HTTP/WS signaling process on an ephemeral IPv4 loopback port, with no deployment credentials. Rebuild the binary after editing the embedded page. Set `$env:PHONE_SHOTS='1'` before running to save 375 × 740 mobile viewport captures under the ignored `screenshots/` directory.

## Deployed HTTPS origin

From `tools/phone_transfer/`, after `npm.cmd ci --ignore-scripts`, use the production origin or an authorized alternative. Omit paths, queries, credentials and fragments.

```powershell
node browser-test.mjs --origin https://dealnote.dev
```

This mode uses the deployed receiver and WSS endpoint directly. Both Node and Chrome must trust the certificate. Leave TLS verification enabled and unset `DEBUG`, `PWDEBUG` and `NODE_DEBUG`. Error messages identify the failed stage and omit raw exceptions, URLs and signaling data. A complete run creates six short-lived invitations and opens 13 WebSockets, including one duplicate scan. The deployment may supply STUN or TURN servers to both peers.

### Android Wi-Fi tip

The local suite exercises the **Nearby devices** tip during transfer and after receipt. It covers a direct path, iPhone, masked hosts, conflicting addresses, cancellation and a switch from TURN to direct ICE. The local tests simulate relay selection when needed. To check a deployment with a real TURN server, run this additional case from `tools/phone_transfer/`.

```powershell
node browser-test.mjs --origin https://dealnote.dev --android-turn
```

Chrome emulates Android and supplies matching LAN addresses to the page after negotiation. The test requires a real selected relay, confirms it independently with `getStats()`, and verifies the receipt and download. It does not change any device permissions.

## Coverage

The script runs two WebRTC peers in separate headless Chrome contexts. Node owns only the sender's WebSocket, matching the desktop client's lack of an Origin header. The receiver opens the embedded page and taps **Receive clip**. The test checks the response's Content Security Policy and the receiver's exact WebSocket endpoint. Transfer begins after the signaling socket closes.

The test checks missing tickets, removal of the URL fragment, a second scan during negotiation, the [Pion wire fixture](../../packages/pam_punk_webrtc/test/fixtures/pion/transfer.json), a Studio MP4 and a synthetic 1 MiB + 37 byte file. It verifies progress, final receipts and downloaded SHA-256 after closing the sender. It also checks cancellation, a wrong digest and a declared size one byte over 48 MiB. A browser can download a verified file even if its video decoder cannot preview it.

The local Studio demo test also simulates a dismissed Web Share sheet followed by a second tap after the download. Both taps must pass a single verified MP4 with the same export name as Download and no URL, without opening another signaling connection. The test covers Unicode, spaces, a duplicate suffix and unsafe filenames. The deployed test leaves the browser's share API untouched. Both peers run on one computer. Forced relay routing, real phones and native share sheets require separate validation.

## Stage C with Pion

The [Pion test sender](../webrtc_interop/README.md) uses the production origin by default. Build from the repository root. The first transfer uses the H.264/AAC demo. The second uses a matching HEVC/AAC export made by Studio's video engine with the bundled Windows release runtime.

```powershell
go -C tools/webrtc_interop build -o ../../build/webrtc-phone.exe .
dart run tools/phone_transfer/studio_export.dart
.\build\webrtc-phone.exe -send-file docs/images/studio-demo.mp4
.\build\webrtc-phone.exe -send-file build/phone-transfer/studio-demo-hevc.mp4
```

Open the temporary loopback URL on the PC and click **Show QR code** when ready. Keep the QR private. Scan within two minutes, then tap **Receive clip**. Repeat with a new invitation for each file. Test Wi-Fi and cellular separately. Record the phone model, OS and browser versions, codec, preview result, download and import into the target app. Check cancellation in the share sheet. No publication is required.

On iPhone, check the two actions separately while keeping the receiver open.

- **Share** opens the system share sheet when file sharing is supported. Swipe up, choose **Save Video** if available and confirm the clip appears in Photos.
- **Download** uses the browser’s file picker or download folder. If offered Files or Drive, choose Files for the local test. Check that the suggested name matches the MP4 on the PC. Play the file and record this result separately from saving to Photos.

To automate the receiver in Chrome, run the following commands from the repository root after installing the browser test dependencies. The first command uses the local server built above and also checks that clicking **Show QR code** displays a QR image and starts the countdown. The next two commands exercise production. For each file transfer the invitation stays in a private pipe. The test verifies its origin, waits for the Pion receipt and independently checks the downloaded file's SHA-256 after the sender exits.

```powershell
node tools/phone_transfer/browser-test.mjs build/pam-signaling-check.exe --pion build/webrtc-phone.exe
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --pion build/webrtc-phone.exe
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --pion build/webrtc-phone.exe build/phone-transfer/studio-demo-hevc.mp4
```

## Stage G with Dart

The [standalone sender](dart_sender/bin/send.dart) and Studio share the [file transfer protocol and signaling](../../packages/pam_punk_phone_transfer/lib/pam_punk_phone_transfer.dart) on top of the [pure Dart WebRTC transport](../../packages/pam_punk_webrtc/README.md). The CLI runs independently of Flutter and the Pion executable. From the repository root on Windows, use the same clips as stage C.

```powershell
Push-Location packages/pam_punk_phone_transfer
dart pub get --enforce-lockfile
dart analyze
dart test
Pop-Location
Push-Location tools/phone_transfer/dart_sender
dart pub get --enforce-lockfile
dart analyze
dart test
dart compile exe bin/send.dart -o ../../../build/dart-phone.exe
Pop-Location
.\build\dart-phone.exe --send-file docs/images/studio-demo.mp4
.\build\dart-phone.exe --send-file build/phone-transfer/studio-demo-hevc.mp4
```

Run one command per attempt. Open the loopback URL printed on the PC. Click **Show QR code** only when ready. Anyone who claims the invitation first can receive the file. Use a private PC and keep the code off shared screens. The code disappears when the offer arrives or the two minutes expire. Press Ctrl+C to cancel. The default overall timeout is 300 seconds including the wait for the button. Use `--timeout 900` for a longer preparation window.

The default production origin is `https://dealnote.dev`. Override it at compile time with `PAM_TRANSFER_ORIGIN` or pass `--origin` for a trusted test server. Only `http://127.0.0.1:<port>` permits HTTP. The sender uses UDP ICE candidates and the paired service's ICE settings. Signaling closes before file transmission. Only the matching receipt completes the command. If the receipt was lost, check the phone before retrying. Each retry needs a new invitation.

For browser checks use the dependencies and local signaling binary from [Local build](#local-build). The CLI's `--invitation-json` option passes the private ticket to the runner through a pipe. Never log that output or publish a ticket.

```powershell
node tools/phone_transfer/browser-test.mjs build/pam-signaling-check.exe --dart build/dart-phone.exe --sizes
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe build/phone-transfer/studio-demo-hevc.mp4
```

Local Dart tests bind the sender to IPv4 loopback and hold the receiver's `ready` response until their own isolated signaling process has exited. The `--sizes` option is local only. It pads copies of the playable demo with an MP4 free space box to 1, 20 and 48 MiB. Setup starts at offer receipt. Transfer time includes the local server shutdown and ends at the verified receipt. Peak RSS covers the compiled sender process. The production checks use the deployed page unchanged and leave the service running.

## Stage H with Studio

The [Windows build](../../docs/windows-releases.md#send-to-phone) offers **Send to Phone** on a finished local export. Studio creates its QR locally in Flutter. Only the CLI starts a temporary HTTP server.

The opt-in test uses the production receiver on the same Windows PC. Install the browser test dependencies and create the HEVC demo as above. From the repository root run

```powershell
flutter test --no-pub --dart-define=PAM_STUDIO_PHONE_TEST=true tools/phone_transfer/studio_session_test.dart
```

The first test cancels during the QR countdown and checks that the worker exits before the fallback timeout. The second starts Studio's real worker twice on one MP4. It simulates a direct transfer interruption between sends and verifies the manual retry requires TURN. It passes each private invitation through a pipe to Chrome. It checks progress, both receipts, both downloads after worker exit and the file's modification time and hash. Widget tests cover button interactions separately. A real camera scan and the system share menu still need a phone.

## Stage I phone profile

Build the Windows release first. From the repository root run `dart run tools/phone_transfer/phone_export_check.dart`. This creates a synthetic motion chart and tone with the bundled tools, requests hardware encoding on a CPU-only configuration, and checks the resulting HEVC/AAC MP4 with ffprobe. The output must exceed the default Discord limit and fit within 48 MiB. A second encode checks a muted square crop.

Use the printed path to the synthetic MP4 in the opt-in Chrome test above. Replace `<fixture>` with the generated file path.

```powershell
flutter test --no-pub --dart-define=PAM_STUDIO_PHONE_TEST=true --dart-define=PAM_STUDIO_PHONE_FIXTURE="<fixture>" tools/phone_transfer/studio_session_test.dart
```

With a full FFmpeg installation on PATH for independent fixture generation and decoding, run the Windows tests for rotation, crop, overlays, effects and audio through a speed ramp.

```powershell
flutter test --no-pub --dart-define=PAM_TEST_CAPTION_EXPORT=true --dart-define=PAM_TEST_EFFECT_EXPORT=true --dart-define=PAM_TEST_TIME_EXPORT=true test/caption_export_test.dart test/time_export_test.dart --name "all profiles retain|phone export composites|Phone export with linear"
```

## Stage J production TURN

Build the Dart sender as in [stage G](#stage-g-with-dart) and use the synthetic HEVC export. Run from the repository root. These opt-in checks send the clip through the [production relay](../../backend/turn/README.md).

```powershell
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe --relay-only build/phone-transfer/studio-demo-hevc.mp4
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe --relay-tcp build/phone-transfer/studio-demo-hevc.mp4
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe --sender-relay build/phone-transfer/studio-demo-hevc.mp4
.\build\dart-phone.exe --relay-only --send-file build/phone-transfer/studio-demo-hevc.mp4
```

The first two Chrome checks require relay candidates on both peers and inspect browser statistics during transfer. The second also requires TCP between Chrome and TURN. The third leaves the browser's ICE settings unchanged. All check the sender receipt and downloaded file against the original. Repeat without any relay flag to exercise automatic selection.

For the last command, disable Wi-Fi on the phone, confirm mobile data, open the printed local page on the PC and scan the QR. Record only the candidate types, timings, receipt, memory and playback result. A candidate type of `srflx` on both sides indicates a direct path through NAT. The CLI's `udp` label describes the ICE candidate protocol even when the TURN connection uses TCP. Confirm delivery with the SHA-256 receipt. Repeat in Studio with normal route selection. After a direct transfer interruption, **Try again** uses a new invitation and requires a relay. Never retry automatically when receipt status is uncertain.

## Direct transfer diagnostics

Rebuild the [Dart sender](#stage-g-with-dart) first. The Chrome check verifies a direct pair, the diagnostic events, a receipt and the downloaded file. The next two commands are separate phone runs. Keep the phone on the same mobile network and the receiver in the foreground for both.

```powershell
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe --direct-only build/phone-transfer/studio-demo-hevc.mp4
.\build\dart-phone.exe --direct-only --sctp-diagnostics --send-file build/phone-transfer/studio-demo-hevc.mp4
.\build\dart-phone.exe --direct-only --sctp-diagnostics --sctp-mtu 900 --send-file build/phone-transfer/studio-demo-hevc.mp4
```

`--direct-only` excludes local TURN candidates and rejects browser nominations of known relay candidates, including after the channel opens. It conflicts with `--relay-only`. The optional `--sctp-mtu` sets the outbound SCTP DATA packet limit (576–1152 bytes, default 1152). This changes fragmentation and congestion control. It does not change the 16 KiB application chunk limit. A run that never reaches `ready` cannot measure video throughput at either size.

Each `[SCTP]` line on stderr contains a JSON snapshot taken at a transition or once per second. The trace excludes tickets, addresses, file paths, message bodies and credentials. Keep invitation output private. Normal Studio transfers do not enable tracing.

- Before `begin`, check ICE connectivity, candidate pair counts and the first SCTP packets. The event `begin` means the channel opened. The event `ready` means the phone accepted the clip metadata.
- `switches` counts selected pair changes observed between snapshots. A short-lived change can go unobserved. `altChecksIn`, `altChecksOut`, `altRepliesIn`, `altDatagramsIn` and `altValid` summarize all other pairs at that instant. The set changes when selection changes. `unvalidatedDatagrams` counts non-STUN packets discarded after selection because their path had no fresh validation. They can include unrelated traffic.
- `translated` indicates that the selected pair's authenticated STUN mapping has a different IP family from its socket. `translatedPairs` counts such mappings across the checklist. `rejectedMappings` counts missing or unusable mappings in successful check replies. When present, `checkError` gives a STUN error code from the first pair in checklist order with a recorded error.
- For a Wi-Fi comparison, omit both route flags and use `--receiver-stats --sctp-diagnostics`. This keeps Studio's automatic route policy. Compare the time from channel open to verified receipt on the same file and phone. Check the selected pair types on both sides. `relayProtocol` describes the local connection to TURN when available.
- On Android 17, check **Settings → Apps → Chrome → Permissions → Nearby devices** if a local host candidate is present but all LAN checks go unanswered. This [Android permission group](https://developer.android.com/privacy-and-security/local-network-permission) applies to the whole browser. On an authorized USB test device, `adb -d shell cmd appops get com.android.chrome ACCESS_LOCAL_NETWORK` shows the effective UID override and recent access or rejection times when available. Compare the timestamps with the transfer. An old rejection can remain visible after a successful attempt. If the user grants access, repeat the same transfer and verify the selected pair and receipt.
- `udpHosts` and `maskedHosts` count remote UDP hosts and the subset advertised through mDNS. `hostPairs`, `hostChecksOut`, `hostRepliesIn` and `hostChecksIn` describe non-relayed pairs with a remote host. `sharedIPv4Prefix24` only indicates that two host addresses share the first 24 bits. It cannot establish reachability or the actual subnet mask. `directValid` counts successful pairs without a relay.
- `acked` counts cumulatively acknowledged SCTP payload including control messages. `gapAcked` counts current selective acknowledgments beyond a gap. `phoneBytes` counts application progress confirmations at MiB boundaries or end of file. Only `received` verifies the receipt and hash.
- Compare `sacks`, `retransmits`, `t3`, `outstanding` and `rwnd` with `iceRepliesIn` and `datagramsIn`. ICE checks can still succeed after encrypted traffic stops. A sender trace alone cannot distinguish loss in the forward direction from loss of the replies.

## Receiver statistics

Rebuild the sender and use a signaling service that supports [diagnostic invitations](../../backend/signaling.md#optional-receiver-diagnostics). The automated test holds the Chrome ready response briefly so it can check the counters even on a fast connection. The second command uses the real phone without this delay.

```powershell
node tools/phone_transfer/browser-test.mjs --origin https://dealnote.dev --dart build/dart-phone.exe --receiver-stats build/phone-transfer/studio-demo-hevc.mp4
.\build\dart-phone.exe --direct-only --sctp-diagnostics --receiver-stats --send-file build/phone-transfer/studio-demo-hevc.mp4
```

Each `[PHONE]` sample on stderr describes the browser side. Compare changes within each trace. Sender and receiver clocks start at different points. The page reports approximately once per second and at transfer milestones. No raw reports, addresses, candidate IDs, ticket or file contents are included.

| Fields | Interpretation |
| --- | --- |
| `ms`, `available` | Milliseconds after pairing. A successful stats read is 1 and an unavailable read is 0. The final application snapshot has no stats fields. Missing values are unknown. |
| `phase`, `ready`, `clipBytes` | Phases 1–5 are connecting, waiting, receiving, verifying and done. Ready is 1 once the page has sent its reply. Clip bytes count complete video messages accepted by the page. |
| `ice`, `dtls`, `sctp`, `channel` | ICE states 1–7 are new, checking, connected, completed, disconnected, failed and closed. DTLS states 1–5 are new, connecting, connected, failed and closed. SCTP 2 means connected. Channel 2 means open. Zero means unknown. |
| `selected`, `switches`, `local`, `remote`, `protocol` | Selection 1 comes from the transport. Selection 2 is inferred from a single nominated successful pair. Zero means unknown. Candidate types 1–4 are host, srflx, prflx and relay. Protocol 1 is UDP and 2 is TCP. |
| `pairIn/Out`, `packetsIn/Out`, `transportIn/Out` | Byte and packet counters from the selected pair and byte counters from the transport. Check for a pair change before comparing deltas. |
| `messagesIn/Out`, `dataIn/Out`, `buffered` | DataChannel messages, payload bytes and pending outbound bytes. These counters do not expose individual SCTP acknowledgments. |
| `checksIn/Out`, `repliesIn/Out`, `rttMs`, `visibility` | ICE traffic and round-trip time. Visibility is 1 while the document is visible. |
