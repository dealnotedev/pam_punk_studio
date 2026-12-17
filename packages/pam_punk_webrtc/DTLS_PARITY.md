# DTLS 1.2 compatibility

The reference is [pion/dtls v3.1.16](https://github.com/pion/dtls/tree/83eed8638b5bd09fb566dd7c7b6c81fe06410713), pinned in the [Go interop module](../../tools/webrtc_interop/go.mod). The [public library](lib/dtls.dart) runs on the Dart VM using crypto, cipherlib, Pointy Castle and PineNaCl. Go and Chrome are test peers only.

## Entry points

- Use `DtlsConnection` for an existing datagram path. Pass a complete UDP payload to `receive`. Each call to `transmit` supplies one datagram. Call `start()` and await `connected` before sending application data. The server can also start on its first packet.
- Use `DtlsSocket.connect` and `DtlsListener.bind` for UDP. The listener bounds pending handshakes and total connections. Its single-subscription stream yields authenticated sockets. `shutdown()` stops acceptance and leaves delivered sockets open. `close()` ends all associations.
- [WebRTC](lib/src/dtls/server.dart) supplies a fresh ECDSA identity, authenticates the peer's SHA-256 leaf digest from SDP and requires a client certificate. The ICE pair has already been nominated, so this adapter disables the cookie challenge. The high-level peer remains the passive DTLS endpoint.
- [STUN and TURN](lib/src/stun/pinned_dtls.dart) use the same client over UDP. The configured host and the server's selected IP have separate roles. Authentication failure stops the connection before a TURN request is sent.

A minimal client for an independently provisioned SHA-256 leaf digest follows.

```dart
import 'dart:io';
import 'dart:typed_data';
import 'package:pam_punk_webrtc/dtls.dart';

Future<Uint8List> exchange(
  InternetAddress address,
  int port,
  Uint8List trustedPin,
  Uint8List message,
) async {
  final peer = await DtlsSocket.connect(
    address,
    port,
    config: DtlsConfig(verifyPeer: DtlsConfig.pinnedSha256(trustedPin)),
  );
  try {
    final reply = peer.packets.first.timeout(const Duration(seconds: 5));
    peer.send(message);
    return await reply;
  } finally {
    await peer.close();
  }
}
```

## Protocol coverage

| Pion behavior | Dart implementation and checks |
| --- | --- |
| Full client and server handshakes | [Engine](lib/src/dtls/engine.dart), [hello negotiation](lib/src/dtls/hello.dart) and [flights](lib/src/dtls/flights.dart). Optional HelloVerifyRequest, transcript through ClientKeyExchange, CertificateVerify, ChangeCipherSpec, Finished, fatal alerts and close_notify. |
| Loss and reordering | [Reassembly](lib/src/dtls/fragments.dart) handles messages across records, out-of-order delivery and consistent overlaps. A maximum of 16 future sequence numbers and 256 KiB of message bodies bound pending reassembly. Retries preserve the handshake sequence, allocate fresh record numbers and back off to 60 seconds. [Engine tests](test/dtls_engine_test.dart) lose the first and last flights and reverse fragmented flights. |
| Key agreement and authentication | [Curves](lib/src/dtls/curves.dart) support X25519, P-256 and P-384. [Credentials](lib/src/dtls/credentials.dart) support ECDSA, RSA PKCS#1 v1.5, RSA-PSS with RSAE keys and Ed25519. Authentication can use certificates, PSK or ECDHE-PSK. [Tests](test/dtls_auth_test.dart) check both roles, wrong or missing credentials, SNI, empty secrets and transcript tampering. |
| Cipher suites | All 18 built-in TLS 1.2 [suite IDs](lib/src/dtls/cipher_suites.dart), including both explicitly selectable PSK CBC suites. [Key schedule](lib/src/dtls/key_schedule.dart) supports SHA-256 and SHA-384. [Record protection](lib/src/dtls/record_protection.dart) covers AES-GCM, AES-CCM, CCM-8, AES-CBC and ChaCha20-Poly1305. Applications can register private-use suite IDs with independent send and receive protection instances. |
| Extensions | SNI, ALPN, signature_algorithms, signature_algorithms_cert, named groups, EC point formats, extended master secret, use_srtp with MKI, connection ID and initial secure renegotiation signaling. SRTP negotiation provides the selected profile and key exporter. There is no media processing. |
| Connection ID | Negotiated per direction, including empty IDs and padding. The [UDP router](lib/src/dtls/socket.dart) requires an authenticated record above the current receive high-water mark before changing a peer address. [Socket tests](test/dtls_socket_test.dart) cover migration, forgery, replay and simultaneous clients. |
| Session ID resumption | Opt in with a nonzero `sessionCapacity` and reuse the config for one peer or trust domain. To share sessions across configs, supply a dedicated mutable `Map<String, DtlsSession>` as `sessionStore`. The default limit for a supplied map is 64 entries. Use separate maps for unrelated identities. Call `erase()` when evicting an entry manually. The bounded cache checks lifetime, EMS, suite, server name, PSK digest or peer certificate policy. Client-authenticated sessions do not resume. Call `clearSessions()` when changing trust. |
| State and export | [State](lib/src/dtls/state.dart) exposes the selected parameters and remote random bytes. `exportKeyingMaterial` accepts the empty context and rejects reserved labels, matching Pion. `detach()` retires the old engine without emitting an alert. The one-use handover retains keys, both counters, final-flight recovery and the replay window. |
| Policy and testing hooks | Server credential selection, client certificate selection with CA names, certificate and final connection verification, connection admission, CID, padding and random generators, outgoing hello and certificate-request hooks. Key logging is disabled by default. Its opt-in callback receives the master secret in NSS format and must stay out of production builds and telemetry. |

## Authentication and deployment boundaries

Certificate clients and servers requesting client certificates require an explicit verifier. For a private CA, use `DtlsTrustStore(roots: trustedDerRoots)` and pass `verifyServer` with the expected `serverName`, or `verifyClient` for the opposite role. The [private PKI profile](lib/src/dtls/trust_store.dart) checks ordered v3 paths, signatures, validity, issuer links, basic constraints, key usage, extended key usage and server DNS/IP SANs. It accepts up to eight certificates including the root, each at most 8 KiB. It excludes cross-signing, system roots, general path building, network fetching and revocation. The application can supply a different verifier.

The default policy requires [extended master secret](https://www.rfc-editor.org/rfc/rfc7627.html). A different policy must be selected explicitly. Prefer AEAD suites. For compatibility with v3.1.16, the CBC plus CID MAC incorporates the inner plaintext twice, matching [Pion CBC](https://github.com/pion/dtls/blob/83eed8638b5bd09fb566dd7c7b6c81fe06410713/pkg/crypto/ciphersuite/cbc.go) and differing from [RFC 9146 section 5.1](https://www.rfc-editor.org/rfc/rfc9146.html#section-5.1). Dart does not guarantee constant-time execution. The implementation has not had an independent security audit.

The [sealed handover](lib/src/dtls/state_codec.dart) uses a versioned Dart format and a dedicated 32-byte AES-GCM wrapping key. Cross-process restoration requires an atomic, durable, single-use claim for each authenticated transfer ID. Reusing an exported state can reuse record nonces. Use a new handshake when exclusive ownership cannot be enforced. The Dart state encoding cannot import Go binary snapshots. The session store holds opaque in-memory entries. Streams, handshake timeouts and cancellation replace Go socket deadline methods.

## Reproduce the live tests

From the repository root with the pinned Go toolchain and Dart SDK on PATH, run the following in PowerShell.

```powershell
Set-Location tools/webrtc_interop
go mod verify
go vet ./...
go test -count=1 ./...
go build -trimpath -o build/webrtc-interop.exe .
$env:PION_INTEROP = (Resolve-Path build/webrtc-interop.exe).Path
Set-Location ../../packages/pam_punk_webrtc
dart pub get --enforce-lockfile
dart analyze --fatal-infos
dart test test/live_pion_dtls_test.dart test/live_dtls_ice_test.dart
```

[The live matrix](test/live_pion_dtls_test.dart) starts the original Go implementation on loopback for each test. Each round verifies an exact binary echo, negotiated parameters and the 32-byte exporter on both sides. The helper exchanges ephemeral pins and test credentials through private process pipes.

| Cases | Count |
| --- | ---: |
| 18 suites × 2 roles × full, CID and resumed handshakes | 108 |
| 10 signature schemes × 2 roles | 20 |
| 8 SRTP profiles with MKI × 2 roles | 16 |
| P-384, X25519 with Ed25519 and no EMS or cookie × 2 roles | 6 |
| Total | 150 |

Pion v3.1.16 verifies RSA-PSS but skips it when choosing a DTLS 1.2 signer. Dart produces these signatures in both roles. The harness checks the actual client CertificateVerify scheme for the PSS cases. CID and resumption are separate Pion cases because its abbreviated ServerHello omits the CID extension. A combined Pion-to-Pion echo timed out. Dart-to-Dart tests verify that resumption negotiates fresh CIDs and new exporter material.

The upstream suite runs separately with `go test -mod=readonly -count=1 github.com/pion/dtls/v3/...`. With [Go 1.26](https://go.dev/doc/go1.26), the upstream `TestGenerateKeypair_RandFailure` needs `GODEBUG=cryptocustomrand=1` for its injected failing reader. Scope this setting to the upstream tests only. The ordinary interop binary uses the Go defaults.

See [WebRTC results](README.md#windows-interoperability-results) for the real MP4 runs. All peers ran on one Windows machine. Real phone browsers, separate networks and public TURN services remain untested.
