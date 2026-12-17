// Portions ported from pion/dtls v3.1.16.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'engine.dart';

extension _Flights on DtlsConnection {
  void _accept(int type, Uint8List body, Uint8List raw) {
    final r = Reader(body);
    void expect(int expected) {
      if (type != expected) {
        throw FormatException('DTLS expected handshake $expected, got $type');
      }
    }

    switch (_phase) {
      case _Phase.hello:
        if (isClient && type == 3) {
          _verifyRequest(r);
        } else if (isClient) {
          expect(2);
          _readServerHello(r, raw);
        } else {
          expect(1);
          _readClientHello(r, raw);
        }
        return;
      case _Phase.clientCertificate:
      case _Phase.serverCertificate:
        expect(11);
        _readCertificate(r);
        _phase = isClient ? _Phase.serverKey : _Phase.clientKey;
      case _Phase.serverKey:
        if (type == 14 && _suite.isPsk && !_suite.isEcdhe) {
          r.finish();
          _history.add(raw);
          _clientFlight();
          return;
        }
        expect(12);
        _serverKey(r);
        _phase = _suite.isPsk ? _Phase.done : _Phase.requestOrDone;
      case _Phase.requestOrDone:
      case _Phase.done:
        if (_phase == _Phase.requestOrDone && type == 13) {
          _certificateRequest(r);
          _phase = _Phase.done;
        } else {
          expect(14);
          r.finish();
          _history.add(raw);
          _clientFlight();
          return;
        }
      case _Phase.clientKey:
        expect(16);
        if (_suite.isPsk) _hint = _freeze(r.vector16());
        if (_suite.isEcdhe) _peerKey = r.vector8();
        r.finish();
        _history.add(raw);
        _deriveKeys();
        _phase = _peer.isEmpty ? _Phase.finished : _Phase.verify;
        return;
      case _Phase.verify:
        expect(15);
        _verifySignature(r, _history.toBytes());
        _phase = _Phase.finished;
      case _Phase.finished:
        expect(20);
        if (!_changed || !_equal(body, _finished(!isClient))) {
          throw const HandshakeException('Incorrect DTLS Finished');
        }
        _lastFinished = body;
        _history.add(raw);
        _complete();
        return;
      case _Phase.ready:
      case _Phase.closed:
        return;
    }
    r.finish();
    _history.add(raw);
  }

  void _readCertificate(Reader r) {
    final certs = Reader(r.vector24());
    final chain = <Uint8List>[];
    while (!certs.done) {
      final cert = certs.vector24();
      if (cert.isEmpty ||
          cert.length > DtlsCredentials.maxCertificateSize ||
          chain.length >= DtlsCredentials.maxChainLength) {
        throw const FormatException('Invalid DTLS certificate chain');
      }
      chain.add(_freeze(cert));
    }
    if (chain.isEmpty) {
      if (isClient || config.clientAuth == DtlsClientAuth.require) {
        throw const HandshakeException('Peer certificate required');
      }
      return;
    }
    _checkCertificateSchemes(chain, config.certificateSignatureSchemes);
    _peer = List.unmodifiable(chain);
    if (!config.verifyPeer!(_name, _peer)) {
      throw const HandshakeException('Untrusted DTLS peer certificate');
    }
    if (isClient &&
        _suite.isRsa !=
            (DtlsCredentials.peerCertificateType(_peer.first) == 1)) {
      throw const HandshakeException('Unexpected DTLS certificate type');
    }
  }

  void _checkCertificateSchemes(List<Uint8List> chain, List<int> allowed) {
    if (allowed.isEmpty) return;
    for (final cert in chain) {
      if (!allowed.contains(DtlsCredentials.certificateSignatureScheme(cert))) {
        throw const HandshakeException('Disallowed DTLS certificate signature');
      }
    }
  }

  void _certificateRequest(Reader r) {
    _clientCertRequested = true;
    final types = r.vector8(), schemes = _parseIds(r.vector16());
    final ca = Reader(r.vector16());
    final names = <Uint8List>[];
    while (!ca.done) {
      final name = ca.vector16();
      if (name.isEmpty) {
        throw const FormatException('Empty DTLS certificate authority');
      }
      names.add(_freeze(name));
    }
    final local = config.selectClientCredentials == null
        ? config.credentials
        : config.selectClientCredentials!((
            types: _freeze(types),
            signatureSchemes: List.unmodifiable(schemes),
            authorities: List.unmodifiable(names),
          ));
    if (local != null && types.contains(local.certificateType)) {
      _signature = _selectSignature(local, schemes);
      if (_signature != null) _credentials = local;
    }
  }

  int? _selectSignature(DtlsCredentials local, List<int> offered) => config
      .signatureSchemes
      .where((s) => offered.contains(s) && local.signatureSchemes.contains(s))
      .firstOrNull;

  void _certificate() => _message(
    11,
    vector24([
      if (_credentials != null)
        for (final cert in _credentials!.chain) ...vector24(cert),
    ]),
  );

  Uint8List _signedParams(List<int> params) =>
      Uint8List.fromList([..._clientRandom, ..._serverRandom, ...params]);

  List<int> _sign(Uint8List input) => [
    ...u16(_signature!),
    ...vector16(_credentials!.sign(_signature!, input)),
  ];

  void _verifySignature(Reader r, Uint8List input) {
    final scheme = r.short(), sig = r.vector16();
    r.finish();
    if (!config.signatureSchemes.contains(scheme)) {
      throw const HandshakeException('Unadvertised DTLS signature scheme');
    }
    DtlsCredentials.verify(_peer.first, scheme, input, sig);
  }

  void _serverFlight(_Options options) {
    if (!_suite.isPsk) {
      _checkCertificateSchemes(
        _credentials!.chain,
        options.certificateSignatures,
      );
      _signature = _selectSignature(_credentials!, options.signatures);
      if (_signature == null) {
        throw const HandshakeException('No matching DTLS signature scheme');
      }
      _certificate();
    }
    if (_suite.isEcdhe) {
      _group = options.groups.isEmpty
          ? config.curves.firstOrNull
          : options.groups.where(config.curves.contains).firstOrNull;
      if (_group == null) {
        throw const HandshakeException('No matching DTLS curve');
      }
      _key = DtlsKeyExchange(_group!);
    }
    if (_suite.isEcdhe || config.pskIdentity.isNotEmpty) {
      final params = <int>[
        if (_suite.isEcdhe) ...[3, ...u16(_group!), ..._v8(_key!.publicKey)],
      ];
      _message(12, [
        if (_suite.isPsk) ...vector16(config.pskIdentity),
        ...params,
        if (!_suite.isPsk) ..._sign(_signedParams(params)),
      ]);
    }
    _clientCertRequested =
        !_suite.isPsk && config.clientAuth != DtlsClientAuth.none;
    if (_clientCertRequested) {
      _message(13, [
        2,
        1,
        64,
        ..._ids(config.signatureSchemes),
        ...vector16([
          for (final ca in config.certificateAuthorities) ...vector16(ca),
        ]),
      ]);
    }
    _message(14, []);
    _phase = _clientCertRequested ? _Phase.clientCertificate : _Phase.clientKey;
  }

  void _serverKey(Reader r) {
    if (_suite.isPsk) _hint = _freeze(r.vector16());
    if (_suite.isEcdhe) {
      if (r.byte() != 3) {
        throw const FormatException('Expected DTLS named group');
      }
      _group = r.short();
      if (!config.curves.contains(_group)) {
        throw const HandshakeException('Unadvertised DTLS group');
      }
      _peerKey = r.vector8();
      if (!_suite.isPsk) {
        _verifySignature(
          r,
          _signedParams([3, ...u16(_group!), ..._v8(_peerKey!)]),
        );
      }
      _key = DtlsKeyExchange(_group!);
    }
  }

  void _clientFlight() {
    _begin();
    if (_clientCertRequested) _certificate();
    _message(16, [
      if (_suite.isPsk) ...vector16(config.pskIdentity),
      if (_suite.isEcdhe) ..._v8(_key!.publicKey),
    ]);
    _deriveKeys();
    if (_credentials != null) _message(15, _sign(_history.toBytes()));
    _addFinished();
    _phase = _Phase.finished;
    _sendFlight();
  }

  List<int> _hash() => _suite.hash.convert(_history.toBytes()).bytes;

  void _deriveKeys() {
    final secret = _key?.sharedSecret(_peerKey!);
    _key?.dispose();
    _key = null;
    Uint8List? preMaster;
    try {
      if (_suite.isPsk) {
        final psk = config.psk!(_hint);
        if (psk.isEmpty) {
          throw const HandshakeException('Unknown DTLS PSK identity');
        }
        _pskHash = _freeze(sha256.convert(psk).bytes);
        preMaster = pskPreMasterSecret(psk, otherSecret: secret);
      } else {
        preMaster = secret!;
      }
      _master = prf(
        preMaster,
        _ems ? 'extended master secret' : 'master secret',
        _ems ? _hash() : [..._clientRandom, ..._serverRandom],
        48,
        hash: _suite.hash,
      );
    } finally {
      secret?.fillRange(0, secret.length, 0);
      preMaster?.fillRange(0, preMaster.length, 0);
    }
    _installKeys();
  }

  void _installKeys({int initialSequence = 0, DtlsReplayState? replayState}) {
    final keys = deriveRecordCiphers(
      _suite,
      _master!,
      _clientRandom,
      _serverRandom,
      client: isClient,
      localConnectionId: _localCid,
      remoteConnectionId: _remoteCid,
      replayWindow: config.replayWindow,
      padding: config.padding,
      initialSequence: initialSequence,
      replayState: replayState,
    );
    _outgoing = keys.outgoing;
    _incoming = keys.incoming;
  }

  Uint8List _finished(bool client) => prf(
    _master!,
    client ? 'client finished' : 'server finished',
    _hash(),
    12,
    hash: _suite.hash,
  );

  void _addFinished() {
    _flight.add((type: 20, encrypted: false, payload: Uint8List.fromList([1])));
    _message(20, _finished(isClient));
  }

  void _complete() {
    if (config.verifyConnection != null &&
        !config.verifyConnection!(DtlsConnectionState._(this))) {
      throw const HandshakeException(
        'DTLS connection policy rejected the peer',
      );
    }
    _deadline?.cancel();
    _retry?.cancel();
    _lastSender = isClient == _resumed;
    _begin();
    if (_lastSender) {
      _addFinished();
      _sendFlight();
    }
    final sink = config.keyLogWriter;
    if (sink != null) {
      String hex(Uint8List value) =>
          value.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
      sink('CLIENT_RANDOM ${hex(_clientRandom)} ${hex(_master!)}\n');
    }
    if (isClosed) return;
    _phase = _Phase.ready;
    if (!_resumed &&
        config.sessionCapacity > 0 &&
        _sessionId.isNotEmpty &&
        !_clientCertRequested) {
      config._cache(
        isClient ? 'client' : base64.encode(_sessionId),
        DtlsSession._(this),
      );
    }
    _history.clear();
    _rx.clear();
    _connected.complete();
    onConnected?.call();
    for (final bytes in _early.toList()) {
      if (!isClosed) onData?.call(bytes);
    }
    _early.clear();
  }
}
