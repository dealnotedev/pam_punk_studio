// Portions ported from pion/dtls v3.1.16.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'engine.dart';

List<int> _v8(List<int> data) {
  if (data.length > 255) throw const FormatException('DTLS vector overflow');
  return [data.length, ...data];
}

List<int> _ids(Iterable<int> ids) => vector16(ids.expand(u16).toList());
List<int> _parseIds(Uint8List data) {
  final r = Reader(data);
  if (data.isEmpty) throw const FormatException('Empty DTLS parameter list');
  return [for (; !r.done;) r.short()];
}

List<int> _extension(int type, List<int> payload) => [
  ...u16(type),
  ...vector16(payload),
];
List<int> _alpn(List<String> protocols) => _extension(
  16,
  vector16([for (final p in protocols) ..._v8(utf8.encode(p))]),
);

final class _Options {
  List<int> groups = const [], signatures = const [], profiles = const [];
  List<int> certificateSignatures = const [];
  final protocols = <String>[];
  String name = '';
  bool ems = false, renegotiation = false, formats = false;
  Uint8List? cid;
  Uint8List mki = _freeze([]);

  _Options(Reader hello, {required bool server}) {
    if (hello.done) return;
    final extensions = Reader(hello.vector16());
    hello.finish();
    final seen = <int>{};
    while (!extensions.done) {
      final id = extensions.short();
      final v = Reader(extensions.vector16());
      if (!seen.add(id)) {
        throw const FormatException('Duplicate DTLS extension');
      }
      switch (id) {
        case 0:
          if (!server) {
            final names = Reader(v.vector16());
            while (!names.done) {
              final type = names.byte(), bytes = names.vector16();
              if (type != 0) continue;
              if (name.isNotEmpty ||
                  bytes.isEmpty ||
                  bytes.contains(0) ||
                  bytes.length > 253) {
                throw const FormatException('Invalid server name');
              }
              name = ascii.decode(bytes);
            }
          }
        case 10:
          groups = _parseIds(v.vector16());
        case 11:
          if (!v.vector8().contains(0)) {
            throw const FormatException('Expected uncompressed points');
          }
          formats = true;
        case 13:
          signatures = _parseIds(v.vector16());
        case 14:
          profiles = _parseIds(v.vector16());
          mki = _freeze(v.vector8());
        case 16:
          final names = Reader(v.vector16());
          while (!names.done) {
            final p = utf8.decode(names.vector8());
            if (p.isEmpty) throw const FormatException('Empty ALPN protocol');
            protocols.add(p);
          }
          if (protocols.isEmpty) throw const FormatException('Empty ALPN list');
        case 23:
          ems = true;
        case 50:
          if (server) {
            throw const FormatException(
              'Unexpected certificate signature schemes',
            );
          }
          certificateSignatures = _parseIds(v.vector16());
        case 54:
          cid = _freeze(v.vector8());
        case 0xff01:
          if (v.vector8().isNotEmpty) {
            throw const FormatException('Renegotiation unsupported');
          }
          renegotiation = true;
        default:
          if (server) throw const FormatException('Unsolicited DTLS extension');
          continue;
      }
      v.finish();
    }
  }
}

extension _Hello on DtlsConnection {
  Uint8List? _newCid() {
    final n = config.connectionIdLength;
    if (n == null) return null;
    final bytes = config.connectionIdGenerator?.call() ?? _random(n);
    if (bytes.length != n) {
      throw StateError('Invalid DTLS connection ID length');
    }
    return _freeze(bytes);
  }

  void _clientHello() {
    _history.clear();
    _begin();
    _message(1, [
      ...u16(dtls12),
      ..._clientRandom,
      ..._v8(_sessionId),
      ..._v8(_cookie),
      ..._ids(config.cipherSuites.map((s) => s.id)),
      1,
      0,
      ...vector16([
        if (_name.isNotEmpty && InternetAddress.tryParse(_name) == null)
          ..._extension(0, vector16([0, ...vector16(ascii.encode(_name))])),
        if (config.curves.isNotEmpty) ...[
          ..._extension(10, _ids(config.curves)),
          ..._extension(11, [1, 0]),
        ],
        if (config.signatureSchemes.isNotEmpty)
          ..._extension(13, _ids(config.signatureSchemes)),
        if (config.certificateSignatureSchemes.isNotEmpty)
          ..._extension(50, _ids(config.certificateSignatureSchemes)),
        if (config.srtpProfiles.isNotEmpty)
          ..._extension(14, [
            ..._ids(config.srtpProfiles),
            ..._v8(config.srtpMasterKeyIdentifier),
          ]),
        if (config.supportedProtocols.isNotEmpty)
          ..._alpn(config.supportedProtocols),
        if (config.extendedMasterSecret != DtlsExtendedMasterSecret.disable)
          ..._extension(23, []),
        if (_localCid != null) ..._extension(54, _v8(_localCid!)),
        ..._extension(0xff01, [0]),
      ]),
    ]);
    _sendFlight();
  }

  void _verifyRequest(Reader r) {
    final version = r.short();
    if (version != dtls12 && version != 0xfeff || _tx > 2) {
      throw const FormatException('Invalid DTLS HelloVerifyRequest');
    }
    _cookie = r.vector8();
    r.finish();
    _clientHello();
  }

  void _negotiate(_Options options) {
    _ems =
        options.ems &&
        config.extendedMasterSecret != DtlsExtendedMasterSecret.disable;
    if (!_ems &&
        (config.extendedMasterSecret == DtlsExtendedMasterSecret.require ||
            isClient && options.ems)) {
      throw const HandshakeException('Extended master secret policy mismatch');
    }
    if (options.cid != null && config.connectionIdLength != null) {
      _remoteCid = options.cid;
      _localCid ??= _newCid();
    } else {
      if (isClient && options.cid != null) {
        throw const FormatException('Unsolicited CID');
      }
      _localCid = null;
    }
    if (options.protocols.isNotEmpty &&
        (isClient || config.supportedProtocols.isNotEmpty)) {
      final selected = config.supportedProtocols
          .where(options.protocols.contains)
          .firstOrNull;
      if (selected == null || isClient && options.protocols.length != 1) {
        throw const HandshakeException('No matching ALPN protocol');
      }
      _protocol = selected;
    }
    if (options.profiles.isNotEmpty) {
      _profile = config.srtpProfiles
          .where(options.profiles.contains)
          .firstOrNull;
      if (_profile == null ||
          isClient &&
              (options.profiles.length != 1 ||
                  options.mki.isNotEmpty &&
                      !_equal(options.mki, config.srtpMasterKeyIdentifier))) {
        throw const HandshakeException('No matching SRTP parameters');
      }
      _mki = options.mki;
    } else if (isClient && config.srtpProfiles.isNotEmpty) {
      throw const HandshakeException('Missing SRTP profile');
    }
  }

  void _readClientHello(Reader r, Uint8List raw) {
    if (r.short() != dtls12) throw const FormatException('Expected DTLS 1.2');
    _clientRandom = r.take(32);
    final id = r.vector8(), cookie = r.vector8();
    if (id.length > 32) throw const FormatException('Invalid session ID');
    final offered = _parseIds(r.vector16());
    if (!r.vector8().contains(0)) {
      throw const FormatException('DTLS compression unsupported');
    }
    final options = _Options(r, server: false);
    if (config.verifyCookie) {
      if (_cookie.isEmpty) {
        _cookie = _random(20);
        _begin();
        _message(3, [...u16(dtls12), ..._v8(_cookie)]);
        _sendFlight();
        return;
      }
      if (!_equal(_cookie, cookie)) {
        throw const HandshakeException('Invalid DTLS cookie');
      }
    }
    _history.add(raw);
    _name = options.name;
    _credentials = config.selectCredentials == null
        ? config.credentials
        : config.selectCredentials!(_name);
    if (config.selectCredentials != null && _credentials == null) {
      throw const HandshakeException(
        'No matching DTLS cipher suite for the requested server name',
      );
    }
    final haveGroup = options.groups.isEmpty
        ? config.curves.isNotEmpty
        : options.groups.any(config.curves.contains);
    final chosen = config.cipherSuites
        .where(
          (s) =>
              offered.contains(s.id) &&
              (!s.isEcdhe || haveGroup) &&
              (s.isPsk ||
                  _credentials != null &&
                      s.isRsa == (_credentials!.certificateType == 1)),
        )
        .firstOrNull;
    if (chosen == null) {
      throw const HandshakeException('No matching DTLS cipher suite');
    }
    _suite = chosen;
    _negotiate(options);
    _serverRandom = _helloRandom(config);
    final session = id.isEmpty ? null : config._lookup(base64.encode(id));
    if (session != null && session.name == _name && session.ems && !_ems) {
      throw const HandshakeException('Resumed session requires EMS');
    }
    if (session != null && _equal(id, session.id) && _canResume(session)) {
      _resume(session);
    } else if (config.sessionCapacity > 0 &&
        config.clientAuth == DtlsClientAuth.none) {
      _sessionId = _freeze(_random(32));
    }
    _begin();
    _message(2, [
      ...u16(dtls12),
      ..._serverRandom,
      ..._v8(_sessionId),
      ...u16(_suite.id),
      0,
      ...vector16([
        if (_ems) ..._extension(23, []),
        if (_profile != null)
          ..._extension(14, [
            ..._ids([_profile!]),
            ..._v8(_equal(_mki, config.srtpMasterKeyIdentifier) ? _mki : []),
          ]),
        if (options.renegotiation || offered.contains(0xff))
          ..._extension(0xff01, [0]),
        if (options.formats && !_suite.isPsk) ..._extension(11, [1, 0]),
        if (_protocol.isNotEmpty) ..._alpn([_protocol]),
        if (_localCid != null) ..._extension(54, _v8(_localCid!)),
      ]),
    ]);
    if (_resumed) {
      _phase = _Phase.finished;
      _addFinished();
    } else {
      _serverFlight(options);
    }
    _sendFlight();
  }

  void _readServerHello(Reader r, Uint8List raw) {
    if (r.short() != dtls12) throw const FormatException('Expected DTLS 1.2');
    _serverRandom = r.take(32);
    final id = r.vector8(), code = r.short();
    final chosen = config.cipherSuites.where((s) => s.id == code).firstOrNull;
    if (id.length > 32 || chosen == null || r.byte() != 0) {
      throw const HandshakeException('Invalid DTLS ServerHello');
    }
    _suite = chosen;
    _negotiate(_Options(r, server: true));
    _history.add(raw);
    if (id.isNotEmpty && _equal(id, _sessionId)) {
      final session = config._lookup('client');
      if (session == null || !_equal(session.id, id) || !_canResume(session)) {
        throw const HandshakeException('Invalid resumed DTLS parameters');
      }
      _resume(session);
      _phase = _Phase.finished;
    } else {
      _sessionId = _freeze(id);
      _phase = _suite.isPsk ? _Phase.serverKey : _Phase.serverCertificate;
    }
  }

  bool _trusted(DtlsSession s) {
    if (s.name != _name ||
        s.isClient != isClient ||
        s._erased ||
        !config.cipherSuites.contains(s.suite) ||
        !s.ems &&
            config.extendedMasterSecret == DtlsExtendedMasterSecret.require ||
        s.ems &&
            config.extendedMasterSecret == DtlsExtendedMasterSecret.disable) {
      return false;
    }
    try {
      if (s.suite.isPsk) {
        if (!_equal(config.pskIdentity, s._localHint)) return false;
        final psk = config.psk!(s.hint);
        return psk.isNotEmpty && _equal(s._pskHash!, sha256.convert(psk).bytes);
      }
      _checkCertificateSchemes(s.peer, config.certificateSignatureSchemes);
      return isClient
          ? s.peer.isNotEmpty && config.verifyPeer!(_name, s.peer)
          : config.clientAuth == DtlsClientAuth.none &&
                _credentials != null &&
                _equal(
                  s.serverCertificate!,
                  sha256.convert(_credentials!.chain.first).bytes,
                );
    } catch (_) {
      return false;
    }
  }

  bool _canResume(DtlsSession s) =>
      s.suite == _suite &&
      s.ems == _ems &&
      _trusted(s) &&
      identical(config._lookup(isClient ? 'client' : base64.encode(s.id)), s) &&
      !s._erased;

  void _resume(DtlsSession s) {
    _pskHash = s._pskHash;
    _sessionId = s.id;
    _peer = s.peer;
    _hint = s.hint;
    _master = Uint8List.fromList(s._master);
    _resumed = true;
    _installKeys();
  }
}
