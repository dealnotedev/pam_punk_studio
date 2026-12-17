# Pion port inventory

The Dart package implements the data-only WebRTC transport for [Send to phone](../../docs/send-to-phone-implementation-plan.md). It supports remote peers over UDP and TCP, STUN discovery and TURN relays. The [reference harness](../../tools/webrtc_interop/) runs upstream Pion on the same computer for repeatable tests. The Dart package has no Go runtime dependency.

## DataChannel framing

[message.dart](lib/src/data_channel/message.dart) ports the user-message framing rules in [WriteDataChannel](https://github.com/pion/datachannel/blob/2562c643973d3ebc4762e5b5467bca7071f39aaf/datachannel.go#L345-L375) and [ReadDataChannel](https://github.com/pion/datachannel/blob/2562c643973d3ebc4762e5b5467bca7071f39aaf/datachannel.go#L225-L256). The [SCTP payload protocol identifiers](https://github.com/pion/sctp/blob/4e38171763d953acec55808fb0e52da7bc479ce1/chunk_payload_data.go#L108-L112) distinguish text (51), binary (53), empty text (56) and empty binary (57). Send one zero byte for either empty type and ignore the payload on receipt, as specified by [RFC 8831 §6.6](https://www.rfc-editor.org/rfc/rfc8831.html#section-6.6).

- Dart strings use strict UTF-8 decoding. The Go layer passes a byte slice and a string flag to its caller.
- The negotiated channel only accepts the four user-message identifiers. DCEP (50) and unknown identifiers are rejected. Pion handles DCEP internally.
- [message_test.dart](test/message_test.dart) contains independent Dart cases. [TestDataChannelAcceptWrite](https://github.com/pion/datachannel/blob/2562c643973d3ebc4762e5b5467bca7071f39aaf/datachannel_test.go#L659-L702) is the upstream reference for the text round trip. Its Go transport setup and tests have not been copied.

## Reference versions

Each module link points to the commit resolved for the listed tag. The harness [go.mod](../../tools/webrtc_interop/go.mod) selects the reference implementation and [go.sum](../../tools/webrtc_interop/go.sum) records the module archive and manifest checksums. The Dart column lists the features implemented for this package. The [MIT notice](THIRD_PARTY_NOTICES.md) covers all eight Pion revisions.

| Pinned source | Upstream files and tests | Dart scope under `lib/src/` |
| --- | --- | --- |
| [datachannel v1.6.4](https://github.com/pion/datachannel/tree/2562c643973d3ebc4762e5b5467bca7071f39aaf) | `datachannel.go`, `datachannel_test.go` | `data_channel/message.dart` · user messages only |
| [sctp v1.12.3](https://github.com/pion/sctp/tree/4e38171763d953acec55808fb0e52da7bc479ce1) | `chunk_payload_data.go`, `association.go`, `association_test.go`, `reassembly_queue_test.go` | `sctp/` · CRC-32C, simultaneous open, DATA, SACKs, retransmission and bounded reassembly |
| [stun v4.0.1](https://github.com/pion/stun/tree/45d610324d90b26e95024a7febcaa86fdc7f83d7) | `message.go`, `integrity.go`, `fingerprint.go`, `client.go`, `uri.go`, `rfc5769_test.go` | `stun/` · message codec, attributes, authentication, fingerprints, server URIs, transactions, UDP, TCP, TLS and pinned DTLS |
| [ice v4.4.10](https://github.com/pion/ice/tree/8d07d4a52c623e7edc04f697d274bc113588ead3) | `agent.go`, `gather.go`, `selection.go`, `selection_test.go`, `connectivity_vnet_test.go` | `ice/agent.dart`, `ice/gather.dart`, `ice/candidate.dart`, `ice/checks.dart` · UDP and TCP gathering, connectivity checks, role conflicts, nomination, renomination and consent |
| [turn v5.1.4](https://github.com/pion/turn/tree/bc5cb6ceb399661dbaab95867ce290cc309386b2) | `client.go`, `internal/client/udp_conn.go`, `internal/client/udp_conn_test.go`, `server_test.go` | `ice/turn.dart`, `ice/turn_stream.dart` · authenticated UDP, TCP, TLS and DTLS client, permissions, indications, channel bindings and allocation refresh |
| [sdp v3.0.20](https://github.com/pion/sdp/tree/8921edc83d51945017b2e1a987733a23bb9a9004) | `marshal.go`, `unmarshal.go`, `marshal_test.go`, `unmarshal_test.go` | `ice/description.dart` · Pion and Chrome offer subsets and passive answer |
| [dtls v3.1.16](https://github.com/pion/dtls/tree/83eed8638b5bd09fb566dd7c7b6c81fe06410713) | `handshaker.go`, `conn.go`, `handshake_test.go`, `replayprotection_test.go` | `dtls/` · P-256, DTLS 1.2 server flights, PRF and AES-GCM records |
| [webrtc v4.2.30](https://github.com/pion/webrtc/tree/f96e3a1e0146d3eaee1cf54385b1cb97e38e088f) | `peerconnection.go`, `dtlstransport.go`, `datachannel.go`, `datachannel_go_test.go` | `web_rtc_peer.dart`, `ice/peer_ice.dart` · one negotiated ordered channel, answerer lifecycle |

## STUN, ICE and TURN

See the [STUN source map](STUN_PARITY.md) and [ICE source map](ICE_PARITY.md) for component coverage, test entry points and the differences from Pion.

- [STUN](lib/stun.dart) covers raw and validated messages, typed attributes, authentication, an independent transaction agent and a connection client. [The wire fixtures](test/pion_ice_vectors_test.dart) compare ICE nomination and an IPv6 response with Pion, including the attribute order, HMAC and fingerprint.
- [ICE](lib/ice.dart) handles one component, active and passive TCP and UDP. Standalone agents support trickle, shared ports, virtual transports, mDNS resolution and publication, connection reads and writes, restarts and optional path changes. The host policy defaults to eligible IPv4 and IPv6 addresses. There are no built-in public servers.
- [TURN](lib/src/ice/turn.dart) handles long-term authentication, stale nonces, allocation refresh, permissions, Send and Data indications and ChannelData after ChannelBind. The client can use UDP, TCP, TLS or DTLS to reach the server. The relay endpoint uses UDP. [Stream framing](lib/src/ice/turn_stream.dart) handles partial reads and ChannelData padding. TLS uses a SecurityContext. The [built-in DTLS client](lib/src/stun/pinned_dtls.dart) requires a preconfigured leaf pin or an application verifier for the named host. It reassembles fragmented, reordered server handshake messages before updating the transcript.
- [Live server tests](test/live_ice_servers_test.dart) and [DTLS tests](test/live_dtls_ice_test.dart) exercise Pion endpoints, including negative credential and certificate checks, direct path preference, relay fallback and relay-only traffic. A mapped address identical to a host candidate produces no duplicate.

## WebRTC interoperability

- [WebRtcPeer](lib/src/web_rtc_peer.dart) accepts one data-only SDP offer with initial or trickled remote candidates, gathers candidates and returns a passive DTLS answer. It starts in the controlled role for a full ICE offer and the controlling role for an ICE-lite offer. The high-level peer accepts one offer and answer. Renegotiation requires a new peer. The original [loopback ICE-lite implementation](lib/src/ice/loopback_ice.dart) remains available through `LoopbackDataPeer` for regression tests.
- [DTLS](lib/src/dtls/server.dart) follows Pion’s server flight 4 and 6 transcript order with [DTLS 1.2](https://www.rfc-editor.org/rfc/rfc6347), the [TLS 1.2 PRF](https://www.rfc-editor.org/rfc/rfc5246#section-5), [extended master secret](https://www.rfc-editor.org/rfc/rfc7627) and [AES-GCM records](https://www.rfc-editor.org/rfc/rfc5288). It expects a single self-signed P-256 certificate pinned by SDP. It checks the peer’s signature and Finished before starting SCTP. Pion requests the `use_srtp` extension even for data-only sessions. The answer selects its AES-128-GCM profile and creates no media streams.
- The DTLS server omits the cookie exchange after ICE nomination. It handles duplicate hellos and Finished messages. Chrome 159 sends a fragmented ClientHello with the legacy record version `0xfeff`. The [record layer](lib/src/dtls/records.dart) accepts that envelope only for the initial ClientHello. [Reassembly](lib/src/dtls/handshake.dart) handles out-of-order and overlapping fragments up to 16 KiB and rejects conflicting bytes. The inner hello still requires DTLS 1.2. Other handshake messages must be complete and ordered. Independent flight timers, renegotiation and resumption are unsupported. A 64-record window rejects encrypted replays after authentication.
- [SCTP](lib/src/sctp/association.dart) uses one negotiated ordered stream without partial reliability, stream reconfiguration or interleaving. It uses a simplified send window and retry timer. Each outgoing SCTP packet fits in 1,152 bytes. [Transport tests](test/sctp_test.dart) exercise simulated loss, duplicate packets, reordering and counter wrap. The [Pion](test/live_pion_test.dart) and [Chrome](test/live_chrome_test.dart) tests use real sockets without injected loss.
- The test CLI owns file handling and child process signaling. The application supplies ICE configuration, the offer, a negotiated channel ID and application messages.

## Updating the reference

1. Review upstream fixes, security advisories, test changes and licenses for the affected modules. Compare the pinned files with the proposed revisions.
2. In `tools/webrtc_interop`, update the selected versions, run `go mod tidy` and `go mod verify`, then compare `go list -m all` with this inventory. Check each `go mod download -json <module>@<version>` result against the tag commit and checksums.
3. Update these links, [notices](THIRD_PARTY_NOTICES.md), the Dart implementation and its tests together. Record any behavioral differences. Keep applicable notices with distributions containing the port.
4. Run the Go harness and its tests, inspect regenerated fixtures for intentional wire changes and run the Dart tests. Keep fixture changes and the matching module pins in the same review.
