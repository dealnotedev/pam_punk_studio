# STUN compatibility

The reference is [pion/stun v4.0.1](https://github.com/pion/stun/tree/v4.0.1). Import `package:pam_punk_webrtc/stun.dart` for the standalone API.

| Pion source | Dart implementation |
| --- | --- |
| `message.go`, `attributes.go`, `helpers.go`, `stun.go` | `StunMessageType` encodes all four classes and 12 method bits. `StunRawMessage` preserves framed bytes, repeated and unknown TLVs, padding and the legacy XOR address alias. `StunMessage` validates fields and provides builders, replies, first/all lookup and immutable byte views. |
| `addr.go`, `xoraddr.go`, `textattrs.go`, `uattrs.go`, `errorcode.go` | `StunAttribute` and typed message getters cover IPv4/IPv6 mapped and XOR addresses, alternate server, response origin, other address, username, realm, nonce, software, unknown attributes and STUN/TURN error codes. All attribute numbers declared by Pion are exposed. |
| `integrity.go`, `fingerprint.go`, `checks.go`, `errors.go` | Short- and long-term keys, HMAC-SHA1, CRC-32 fingerprint, length and ordering checks, structured decode errors. SHA-256 is available by explicit selection. Credential preparation belongs to the caller. |
| `agent.go` | `StunAgent` synchronously registers, processes, stops, expires and closes transactions. The caller drives collection with explicit timestamps. |
| `client.go`, `uri.go` | `StunUri` parses all four schemes. `StunConnection` owns UDP, TCP and verified TLS connections. It handles concurrent requests, cancellation, indications, unsolicited packets and stream fragmentation. UDP defaults to Pion’s 300 ms linear retry schedule with eight sends. `StunClient` shares a caller-owned socket and defaults to exponential backoff. Reliable streams send once. |

## Differences and boundaries

- For `turns:…?transport=udp`, pass `PinnedStunDtls(host: host, sha256Hex: pin).connect` to `StunConnection.connect` as `dtls` or to `IceServer` as `dtlsDialer`. The built-in client supports DTLS 1.2 with extended master secret, ECDHE/ECDSA P-256, AES-128-GCM and a single server certificate. Provision the exact leaf certificate’s SHA-256 pin through a trusted channel for that host. Other trust profiles require an authenticated `StunDtlsDialer`. A missing or mismatched dialer fails without a plaintext fallback.
- The strict client matches the endpoint, transaction ID and method and checks fingerprints and configured integrity. Strict decoding rejects malformed fields, conflicting or repeated ICE controls, trailing bytes and invalid integrity ordering. Raw mode can read one frame from a longer buffer and hides unauthorized post-integrity attributes. It must pass `validate()` before use by the client.
- The URI tests include all eight successes and thirteen failures in Pion’s `uri_test.go`. Dart normalizes the scheme, hostname and transport query to lowercase. It restricts ports to 1–65535 and hosts to ASCII DNS labels, dotted-decimal IPv4 or bracketed IPv6. It rejects userinfo, fragments, empty or repeated query keys and percent escapes. Supply credentials separately.
- Standalone UDP uses the first resolved endpoint matching the requested family. STUN stream framing does not demultiplex TURN ChannelData or application payloads.
- Dart uses immutable messages, futures, timers, streams and exceptions. Go-specific buffer mutation, gob serialization, logger/debug build variants, pluggable client collectors, goroutine scheduling and command-line utilities are outside this API.

## Verification

The `test/stun_*_test.dart` suites cover RFC 5769 vectors, message types, transaction lifecycles, malformed input, UDP loss, TCP fragmentation and a stalled TLS handshake. Set `PION_INTEROP` to the built `webrtc-interop` executable to run `test/stun_live_test.dart` against Pion on loopback. It exercises concurrent Binding requests over UDP, TCP and TLS and rejects an untrusted test CA.

`test/live_dtls_ice_test.dart` uses the same helper to exercise a real pinned DTLS handshake, Binding replies, rejection of an incorrect pin and bidirectional relay-only ICE traffic through Pion TURN over DTLS. `test/turn_dtls_test.dart` separately checks the provider boundary, endpoint mismatches, cancellation, ChannelData and release with an in-memory transport.
