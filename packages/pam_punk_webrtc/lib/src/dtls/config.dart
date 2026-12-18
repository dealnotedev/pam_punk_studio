// Portions ported from pion/dtls v3.1.16.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'engine.dart';

enum DtlsClientAuth { none, request, require }

enum DtlsExtendedMasterSecret { require, request, disable }

/// CertificateRequest parameters provided to a client credential selector.
typedef DtlsCertificateRequest = ({
  List<int> types,
  List<int> signatureSchemes,
  List<Uint8List> authorities,
});

/// Outbound TLS handshake body, without the 12-byte fragmentation header.
/// The hook runs once per logical message. Retries reuse its output.
typedef DtlsMessageHook = Uint8List Function(Uint8List body);

typedef DtlsVerifier = bool Function(String serverName, List<Uint8List> chain);
typedef DtlsPsk = Uint8List Function(Uint8List hintOrIdentity);

/// Authentication and transport policy shared by a set of connections.
/// Reuse a config only within one trust domain. A nonzero [sessionCapacity]
/// opts into resumption across connections sharing this configuration.
final class DtlsConfig {
  DtlsConfig({
    this.credentials,
    this.selectCredentials,
    this.verifyPeer,
    this.verifyConnection,
    this.selectClientCredentials,
    List<Uint8List> certificateAuthorities = const [],
    List<int> certificateSignatureSchemes = const [],
    this.clientAuth = DtlsClientAuth.none,
    this.serverName = '',
    this.psk,
    List<int> pskIdentity = const [],
    List<DtlsSuite>? cipherSuites,
    List<int> curves = DtlsKeyExchange.supportedGroups,
    List<int> signatureSchemes = DtlsCredentials.supportedSchemes,
    this.extendedMasterSecret = DtlsExtendedMasterSecret.require,
    this.verifyCookie = true,
    this.clientHelloHook,
    this.serverHelloHook,
    this.certificateRequestHook,
    this.keyLogWriter,
    this.helloRandomBytesGenerator,
    List<String> supportedProtocols = const [],
    List<int> srtpProfiles = const [],
    List<int> srtpMasterKeyIdentifier = const [],
    this.connectionIdLength,
    this.connectionIdGenerator,
    this.padding,
    this.mtu = 1200,
    this.replayWindow = 64,
    this.handshakeTimeout = const Duration(seconds: 30),
    this.flightInterval = const Duration(seconds: 1),
    this.backoff = true,
    int? sessionCapacity,
    Map<String, DtlsSession>? sessionStore,
    this.sessionLifetime = const Duration(hours: 1),
  }) : sessionCapacity = sessionCapacity ?? (sessionStore == null ? 0 : 64),
       _sessions = sessionStore ?? <String, DtlsSession>{},
       cipherSuites = List.unmodifiable(
         cipherSuites ?? DtlsCipherSuite.defaults,
       ),
       pskIdentity = _freeze(pskIdentity),
       curves = List.unmodifiable(curves),
       signatureSchemes = List.unmodifiable(signatureSchemes),
       certificateSignatureSchemes = List.unmodifiable(
         certificateSignatureSchemes,
       ),
       certificateAuthorities = List.unmodifiable(
         certificateAuthorities.map(_freeze),
       ),
       supportedProtocols = List.unmodifiable(supportedProtocols),
       srtpProfiles = List.unmodifiable(srtpProfiles),
       srtpMasterKeyIdentifier = _freeze(srtpMasterKeyIdentifier) {
    RangeError.checkValueInInterval(mtu, 128, 65535, 'mtu');
    if (connectionIdLength != null) {
      RangeError.checkValueInInterval(
        connectionIdLength!,
        0,
        255,
        'connectionIdLength',
      );
    }
    if (this.cipherSuites.isEmpty ||
        this.cipherSuites.map((suite) => suite.id).toSet().length !=
            this.cipherSuites.length ||
        this.cipherSuites.any((s) => s.isPsk) && psk == null ||
        pskIdentity.length > 65535 ||
        srtpMasterKeyIdentifier.length > 255 ||
        handshakeTimeout <= Duration.zero ||
        flightInterval <= Duration.zero ||
        this.sessionCapacity < 0 ||
        sessionLifetime <= Duration.zero ||
        replayWindow <= 0 ||
        replayWindow > 65536 ||
        curves.any((g) => !DtlsKeyExchange.supportedGroups.contains(g)) ||
        signatureSchemes.any(
          (s) => !DtlsCredentials.supportedSchemes.contains(s),
        ) ||
        certificateSignatureSchemes.any(
          (s) => !DtlsCredentials.supportedSchemes.contains(s),
        ) ||
        certificateAuthorities.any((name) => name.isEmpty) ||
        certificateAuthorities.fold<int>(
              0,
              (sum, name) => sum + name.length + 2,
            ) >
            65535 ||
        connectionIdGenerator != null && connectionIdLength == null ||
        serverName.length > 253 ||
        serverName.contains('\x00') ||
        supportedProtocols.any(
          (p) => p.isEmpty || utf8.encode(p).length > 255,
        ) ||
        srtpProfiles.any((p) => p < 1 || p > 65535)) {
      throw ArgumentError('Invalid DTLS configuration');
    }
    ascii.encode(serverName);
  }

  final DtlsCredentials? credentials;

  /// Server SNI callback. Returning null declines this server name.
  final DtlsCredentials? Function(String serverName)? selectCredentials;

  /// The application must authenticate the supplied DER chain and name.
  final DtlsVerifier? verifyPeer;

  /// Invoked after validating the peer Finished, including on resumption.
  final bool Function(DtlsConnectionState state)? verifyConnection;
  final DtlsCredentials? Function(DtlsCertificateRequest request)?
  selectClientCredentials;
  final List<Uint8List> certificateAuthorities;
  final List<int> certificateSignatureSchemes;
  final DtlsClientAuth clientAuth;
  final String serverName;
  final DtlsPsk? psk;

  /// Client identity or server identity hint.
  final Uint8List pskIdentity;
  final List<DtlsSuite> cipherSuites;
  final List<int> curves, signatureSchemes;
  final DtlsExtendedMasterSecret extendedMasterSecret;
  final bool verifyCookie, backoff;

  /// For protocol extensions and diagnostics. Changes to cryptographic
  /// parameters must agree with the configured handshake state.
  final DtlsMessageHook? clientHelloHook,
      serverHelloHook,
      certificateRequestHook;

  /// A debugging sink for NSS CLIENT_RANDOM lines. Each line exposes the
  /// session secret. Never enable this in production or send it to telemetry.
  final void Function(String line)? keyLogWriter;

  /// Override only with a source of 28 fresh cryptographically random bytes.
  final Uint8List Function()? helloRandomBytesGenerator;
  final List<String> supportedProtocols;
  final List<int> srtpProfiles;
  final Uint8List srtpMasterKeyIdentifier;

  /// Null disables RFC 9146. Zero requests a CID for sending only.
  final int? connectionIdLength;

  /// Must generate exactly [connectionIdLength] fresh bytes per association.
  final Uint8List Function()? connectionIdGenerator;
  final int Function(int)? padding;
  final int mtu, replayWindow, sessionCapacity;
  final Duration handshakeTimeout, flightInterval, sessionLifetime;

  /// A caller may supply an ordered mutable map for one trust domain.
  /// Entries retain secrets and must stay private to the owning application.
  final Map<String, DtlsSession> _sessions;

  void validate({required bool isClient}) {
    if (cipherSuites.any((s) => !s.isPsk)) {
      if ((isClient || clientAuth != DtlsClientAuth.none) &&
          verifyPeer == null) {
        throw ArgumentError(
          'Certificate authentication requires a DTLS verifier',
        );
      }
      if (!isClient && credentials == null && selectCredentials == null) {
        throw ArgumentError('Missing DTLS server certificate');
      }
    }
    if (!isClient &&
        clientAuth == DtlsClientAuth.require &&
        cipherSuites.any((s) => s.isPsk)) {
      throw ArgumentError('PSK cannot require a client certificate');
    }
  }

  static DtlsVerifier pinnedSha256(List<int> digest) {
    if (digest.length != 32) throw ArgumentError('Expected SHA-256 digest');
    final pin = _freeze(digest);
    return (_, chain) =>
        chain.isNotEmpty && _equal(pin, sha256.convert(chain.first).bytes);
  }

  /// Invalidate cached sessions, for instance on a trust policy change.
  void clearSessions() {
    for (final entry in _sessions.values) {
      entry.erase();
    }
    _sessions.clear();
  }

  void _cache(String key, DtlsSession entry) {
    _sessions.remove(key)?.erase();
    while (_sessions.length >= sessionCapacity) {
      _sessions.remove(_sessions.keys.first)!.erase();
    }
    _sessions[key] = entry;
  }

  DtlsSession? _lookup(String key) {
    if (sessionCapacity == 0) return null;
    final entry = _sessions[key];
    if (entry != null &&
        (entry._erased ||
            !DateTime.now().isBefore(entry.expires) ||
            DateTime.now().difference(entry.created) >= sessionLifetime)) {
      _sessions.remove(key)!.erase();
      return null;
    }
    return entry;
  }
}

/// Opaque cache entry shared by configurations in one trust domain.
/// Use a dedicated mutable map as the sessionStore argument to DtlsConfig.
/// Key material stays private to the record and handshake implementation.
@pragma('vm:isolate-unsendable')
final class DtlsSession {
  DtlsSession._(DtlsConnection c)
    : id = c._sessionId,
      _master = Uint8List.fromList(c._master!),
      isClient = c.isClient,
      created = DateTime.now(),
      _localHint = c.config.pskIdentity,
      suite = c._suite,
      ems = c._ems,
      peer = c._peer,
      hint = c._hint,
      _pskHash = c._pskHash,
      name = c._name,
      serverCertificate = c.isClient || c._suite.isPsk
          ? null
          : _freeze(sha256.convert(c._credentials!.chain.first).bytes),
      expires = DateTime.now().add(c.config.sessionLifetime);
  final Uint8List id, hint;
  final Uint8List _master, _localHint;
  final Uint8List? _pskHash, serverCertificate;
  final DtlsSuite suite;
  final bool ems, isClient;
  final String name;
  final List<Uint8List> peer;
  final DateTime expires, created;
  bool _erased = false;

  /// Invalidate an entry evicted by a caller-managed store.
  void erase() {
    _erased = true;
    _master.fillRange(0, _master.length, 0);
  }
}
