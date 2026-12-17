# ICE compatibility

The reference is [pion/ice v4.4.10](https://github.com/pion/ice/tree/8d07d4a52c623e7edc04f697d274bc113588ead3). Import [ice.dart](lib/ice.dart) for standalone ICE. For a WebRTC DataChannel use [WebRtcPeer](README.md#connect-from-dart), which also runs DTLS and SCTP. Raw ICE packets have no application-layer encryption.

## Standalone lifecycle

1. Create an `IceAgent` and subscribe to `candidates`, `states` and `selectedPairs` as needed. Call `gather()` once. The returned list contains the initial local candidates. The stream emits each candidate as it becomes available and a null at the end of each round.
2. Exchange `ufrag`, `password`, ICE-lite status and candidates through authenticated signaling. Pass remote candidates to `addRemoteCandidate` before or after starting the checklist. Send each password only to the intended peer.
3. After gathering, call `dial(remoteUfrag, remotePassword)` on one peer and `accept(remoteUfrag, remotePassword)` on the other. Start both without waiting for one to finish first. Alternatively call `start(...)` and await `connected`. The full agent controls a full-to-lite connection.
4. Use `connection.write`, `read` or `readWithAttributes` for whole packets. One read may wait at a time. The receive queue drops excess packets above 1,000,000 bytes or 4,096 entries and counts them in `droppedPackets`. Providing an `onDatagram` callback transfers receive ownership to that callback. Read and write deadlines can be reset with null.
5. Call `restart(configuration: ...)` for a new generation. Resignal credentials and candidates. Old reads fail and old connection handles cannot write into the new session. Call `close()` when done, or `gracefulClose()` to await stream delivery. Close shared muxes separately after the last agent.

## Source map

| Pion area | Dart behavior and evidence |
| --- | --- |
| Agent, transport and options | [Agent](lib/src/ice/agent.dart), [connection](lib/src/ice/connection.dart) and [options](lib/src/ice/configuration.dart). Early and late trickle, explicit credentials, roles, deadlines, generation isolation and route counters. [Connection tests](test/ice_connection_test.dart). |
| Candidate encoding and priority | [Candidate](lib/src/ice/candidate.dart) parses UDP and TCP, extensions and related addresses. [Wire tests](test/pion_ice_vectors_test.dart) compare seven Pion candidates, a signed nomination and a signed IPv6 reply with the [Go generator](../../tools/webrtc_interop/ice_vectors_test.go). The STUN codec also supports the DTLS payload and up to four acknowledgements from `sped.go`. |
| Gathering, external mapping and mDNS | [Gatherer](lib/src/ice/gather.dart), [address rules](lib/src/ice/rewrite.dart) and [mDNS](lib/src/ice/mdns.dart). IPv4 and IPv6, interface filters, port ranges, policy and type filters, optional interface polling, address replacement or addition, query-only and publication modes. [Configuration tests](test/ice_options_test.dart) and [mDNS tests](test/mdns_test.dart). |
| Selection, keepalives and consent | [Checks](lib/src/ice/checks.dart) handle role conflicts, triggered checks, padded checks, type-dependent nomination delays, peer-reflexive discovery, timeout states and consent. [Path tests](test/ice_path_test.dart) simulate two port mappings and a lost path. |
| Renomination and statistics | [Renomination](lib/src/ice/renomination.dart) supports explicit nomination, serial ordering, a configurable attribute and optional timed evaluation of alternatives. [Route tests](test/ice_route_test.dart) check virtual transport ownership, relay-to-host switching and stale serials. |
| Shared ports and direct TCP | [UDP mux](lib/src/ice/udp_mux.dart) routes requests by username fragment, responses by endpoint and transaction, and data by endpoint. [TCP](lib/src/ice/tcp.dart) supports active and passive connections, framing and shared listeners. [TCP tests](test/tcp_test.dart) cover fragmentation, rejected initial checks and cleanup. |
| Relay gathering | [TURN](lib/src/ice/turn.dart) supports UDP relays over UDP, TCP, TLS or pinned DTLS server connections. A [proxy dialer](lib/src/ice/turn_stream.dart) can establish the TCP tunnel before TLS. [STUN compatibility](STUN_PARITY.md) describes certificate and framing requirements. |

## Differences and verification limits

- This port handles component 1. Host discovery defaults to UDP. An active TCP route can connect to a remote passive candidate unless disabled. Explicit TCP network types or a TCP mux enable TCP advertisement. Simultaneous open is not implemented.
- The Dart VM socket layer supplies no per-packet ECN field here. `readWithAttributes` reports the candidate pair. Virtual transports and a proxy hook cover selected use cases of Pion’s replaceable Go network stack. Muxes bind concrete addresses and share ports without the full universal mux mapping cache.
- Configuration changes take effect at restart. Monitoring adds newly eligible addresses. It does not remove obsolete sockets or guarantee a seamless handover after a hard transport failure. Candidate limits, retry timing, consent cutoffs and automatic path scoring differ from Pion.
- Discovery of a UDP server-reflexive candidate uses STUN on the same UDP socket. The standalone STUN client also supports stream and DTLS connections. DTLS to a server requires a pinned P-256 leaf certificate or an authenticated provider. The port has no general DTLS chain verifier or TURN redirect handling.
- The [Pion ICE tests](test/live_pion_ice_test.dart) cover active and passive TCP, both ICE-lite combinations, role conflict in either direction and an explicit UDP route switch. See the [harness](../../tools/webrtc_interop/README.md) for the peer modes and [MP4 results](README.md#windows-interoperability-results) for end-to-end DataChannel checks. These tests run on one Windows computer. Real network handovers, a phone behind carrier NAT and cross-device multicast still need validation.
