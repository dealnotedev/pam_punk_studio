# SDP compatibility

[The standalone Dart library](lib/sdp.dart) targets [pion/sdp v3.0.20](https://github.com/pion/sdp/tree/8921edc83d51945017b2e1a987733a23bb9a9004), the revision used by the [Pion harness](../../tools/webrtc_interop/go.mod). It runs on the Dart VM using only Dart SDK libraries. The SDP API can describe multimedia sessions without opening a socket or loading a media engine. The WebRTC peer uses it for data channels.

## Source map

| Pion files | Dart implementation | Behavior |
| --- | --- | --- |
| `session_description.go`, `common_description.go`, `time_description.go`, `media_description.go`, `marshal.go` | [Model and serialization](lib/src/sdp/model.dart) | Session and media fields, multicast suffixes, bandwidth, schedules, repeat offsets, time zones, keys, ordered attributes and media sections, CRLF serialization and byte size estimate |
| `base_lexer.go`, `unmarshal.go`, `unmarshal_cache.go` | [Parser](lib/src/sdp/parser.dart) | Session field order, token and free-text lines, origin defaults, time units, port ranges, protocol checks, repeated attributes, out-of-order media fields and independent lists |
| `jsep.go` and session ID generation in `util.go` | [Builders and constants](lib/src/sdp/jsep.dart) and [constructors](lib/src/sdp/model.dart) | Random 63-bit session IDs, Unix time versions, identity, ICE options, credentials, fingerprints, candidates, sources, codec and extension attributes |
| `direction.go`, `extmap.go` | [Directions and mappings](lib/src/sdp/extmap.dart) and [URI handling](lib/src/sdp/uri.dart) | Direction tokens, IDs, URI and extension attributes, cloning, serialization and default extension constants |
| `util.go` | [Codec lookup](lib/src/sdp/codec.dart) and [connection roles](lib/src/sdp/jsep.dart) | Static payloads, rtpmap, fmtp, wildcard and explicit RTCP feedback, ordered payload selection, codec matching and role names |

## API and compatibility details

Import `package:pam_punk_webrtc/sdp.dart` with a prefix. The [package example](README.md#session-descriptions) uses `sdp`. Lists preserve insertion order. JSEP methods mutate their receiver and return it for chaining.

| Go operation | Dart operation |
| --- | --- |
| `UnmarshalString`, `Unmarshal` | `SessionDescription.parse(text)`, `SessionDescription.fromBytes(bytes, raw: true)` |
| `Marshal`, `MarshalSize` | `marshalBytes()`, `marshalSize()` and the text convenience method `marshal()` |
| `Attribute(key)` | `attribute(key)` returns the first matching value, an empty string for a flag, or null when absent |
| `NewPropertyAttribute`, `NewAttribute`, `IsICECandidate` | `Attribute(key)`, `Attribute(key, value)`, `isIceCandidate` |
| `NewJSEPSessionDescription`, `NewJSEPMediaDescription` | `SessionDescription.jsep(identity: true)`, `MediaDescription.jsep('audio')` |
| `With*` methods | `withIceTrickleAdvertised()`, `withIceRenomination()`, `withIceSped()`, `withMedia(...)`, `withCodec(...)` and the other [builder methods](lib/src/sdp/jsep.dart) |
| `NewDirection`, `ExtMap.Unmarshal`, `Clone`, `Name`, `Marshal` | `Direction.parse(...)`, `ExtMap.parse(...)`, `clone()`, `name`, `marshal()` |
| Codec queries | `getCodecMap()`, `getCodecForPayloadType(...)`, `getCodecsForPayloadTypes(...)`, `getPayloadTypeForCodec(...)` |

- Text uses UTF-8. The default byte decoder rejects malformed UTF-8. In raw mode each code unit maps to one byte, including non-UTF-8 values. Keep fields in the 0–255 range when editing such sessions. Use `marshalBytes()` to recover bytes.
- The Go unsigned 64-bit fields use Dart `BigInt`. The token reader reproduces Pion’s unsigned wraparound, while bandwidth parsing rejects overflow. Repeat and zone offsets are signed seconds.
- Pion accepts some incomplete documents, including EOF between fields. It can default missing origin addresses and reorder media fields. It keeps the last media connection, title and key. The parser preserves repeated attributes, splits only at the first non-leading colon and canonicalizes an empty value to a flag. A parsed multicast suffix stays in the address string.
- The Pion size estimate omits a separator for an empty protocol or format list and counts negative manually supplied address suffixes as unsigned. Use `marshalBytes().length` for the actual wire length.
- JSEP appends ICE options to the first matching line. The media constructor ignores the legacy protocol list argument. The transport-wide congestion control helper emits ID 3. The generic extension default for transport-wide feedback is 2. The Pion extension parser accepts IDs 1 through 246.
- The codec map is session-wide. It starts with PCMU, PCMA and G722 and reads media-level attributes. Single missing lookups throw `StateError`. Batch selection skips unknown IDs and preserves duplicates. Ambiguous reverse lookups use Dart insertion order. Go map iteration has no fixed order.
- Parsing constructs fresh objects and throws `FormatException`. Go cache pooling, partial mutation on error, pointer identity and exact error strings are outside the Dart API. URI fields store their serialized form. The implementation handles SDP URL spelling and escaping without network access. The tests cover specific URI forms and do not establish equivalence to every behavior of Go's general-purpose URL library.

## WebRTC profile

[DataOffer](lib/src/ice/description.dart) and [LoopbackOffer](lib/src/ice/loopback_offer.dart) use the [same profile](lib/src/ice/sdp_profile.dart) to bound the input, check wire syntax, read the session and generate a new passive answer. Send the original offer to the peer. Rewriting it first could erase fields the profile rejects.

The profile limits offers to 32 KiB and 128 lines, checks a single active `UDP/DTLS/SCTP webrtc-datachannel` section, and validates MID, BUNDLE, ICE credentials, the SHA-256 fingerprint, setup, SCTP port and message limits. Session `c=` precedes `t=` as in Pion. The former manual parser also accepted it after `t=`. Profiles accept a missing final newline by adding it before parsing. The standalone parser retains Pion’s EOF behavior.

The full peer accepts remote and trickled candidates, honors media-level overrides and uses ICE to select the actual path. The dedicated loopback peer keeps its tighter address and candidate restrictions. The general SDP model can represent several media sections. Neither peer negotiates audio or video.

## Verification

- [Go vectors](../../tools/webrtc_interop/sdp_vectors_test.go) reproduce the [shared JSON](test/fixtures/pion/sdp.json). The [Dart comparison](test/pion_sdp_vectors_test.dart) covers 122 sessions including all 29 upstream round-trip inputs, 19 extension mappings, eight direction strings, a fixed JSEP construction and codec queries. The 69 accepted and 53 rejected sessions are checked separately.
- [Model](test/sdp_model_test.dart), [helper](test/sdp_helpers_test.dart) and [offer](test/sdp_offer_test.dart) tests check field contents, mutation, ambiguous inputs, boundaries and rejection by each peer profile.
- [Live differential tests](test/live_pion_sdp_test.dart) send 12,000 seeded mutations and 128 additional non-UTF-8 cases to the [Pion parser](../../tools/webrtc_interop/sdp.go). They compare acceptance, canonical bytes, size estimates and codec maps. Only synthetic or sanitized inputs go through this pipe.
- The December 17, 2026 Windows run passed 943 Dart tests, all 34 Go harness tests, 185 upstream SDP tests and the upstream fuzz seeds. The AOT [MP4 matrix](DATACHANNEL_PARITY.md#reproduce) used Dart 3.14.0, Pion WebRTC v4.2.30 and Chrome 159.0.8154.58.

| DataChannel | Pion | Chrome |
| --- | ---: | ---: |
| Negotiated stream 0 | 7/7 | 5/5 |
| Dart opens stream 1 | 7/7 | 5/5 |
| Receiver opens stream 0 | 7/7 | 5/5 |

All 36 runs matched [studio-demo.mp4](../../docs/images/studio-demo.mp4) at 617,823 bytes in 38 messages with SHA-256 `30e852d431650942765a14c87faaf153b1ceb2ca20d3078d6248ff5b6df53e7f`. Chrome decoded a 720 × 1280 frame and reported 3.5 seconds in all 15 runs. Both receivers exercised direct UDP on loopback and a private interface, direct ICE-TCP and TURN over UDP and TCP. Pion also exercised TURN over TLS and DTLS. All peers ran on one computer. The runs do not cover phones, Safari, carrier NAT or the production signaling service.

## Reproduce

From `tools/webrtc_interop` with Go 1.26 and Dart on PATH, run the following commands on Windows. The [fixture instructions](../../tools/webrtc_interop/README.md#reproduce-the-fixtures) describe how to regenerate the JSON for review.

```powershell
go vet ./...
go test -mod=readonly -count=1 github.com/pion/sdp/v3 ./...
go build -trimpath -o build/webrtc-interop.exe .
$env:PION_INTEROP = (Resolve-Path '.\build\webrtc-interop.exe').Path
$env:CHROME_EXECUTABLE = 'C:\Program Files\Google\Chrome\Application\chrome.exe'
Set-Location ..\..\packages\pam_punk_webrtc
dart pub get
dart analyze --fatal-infos lib test tool
dart test -r expanded test/sdp_model_test.dart test/sdp_helpers_test.dart test/pion_sdp_vectors_test.dart test/sdp_offer_test.dart test/live_pion_sdp_test.dart
$env:PION_MDNS_INTERFACE = 'auto'
$env:ICE_LONG_TESTS = '1'
dart test -r expanded --concurrency=2
```
