// Portions ported from pion/dtls v3.1.16.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'engine.dart';

/// Package-specific binary state, versioned separately from the wire protocol.
/// An authenticated transfer ID is also the nonce under the wrapping key.
abstract final class _StateCodec {
  static final _domain = ascii.encode('pam_punk_webrtc/dtls12/state/1');
  static Uint8List _counter(int value) =>
      (ByteData(8)..setUint64(0, value)).buffer.asUint8List();

  static Uint8List seal(DtlsHandover h, Uint8List key) {
    if (key.length != 32) {
      throw ArgumentError('Expected a 32-byte DTLS wrapping key');
    }
    if (h._secret == null) throw StateError('DTLS handover already consumed');
    final s = h.state;
    final flags =
        (s.isClient ? 1 : 0) |
        (s.resumed ? 2 : 0) |
        (s.extendedMasterSecret ? 4 : 0) |
        (s.localConnectionId != null ? 8 : 0);
    final meta = Uint8List.fromList([
      flags,
      ...u16(s.cipherSuite.id),
      ...u16(s.namedGroup ?? 0),
      ...u16(s.selectedSrtpProfile ?? 0),
      ..._v8(ascii.encode(s.serverName)),
      ..._v8(utf8.encode(s.negotiatedProtocol)),
      ..._v8(s.sessionId),
      ..._v8(s.remoteSrtpMasterKeyIdentifier),
      ..._v8(s.localConnectionId ?? []),
      ..._v8(s.remoteConnectionId ?? []),
      ..._v8(h._pskHash ?? []),
      ..._v8(h._localLeaf ?? []),
      ...vector16(s.peerIdentity),
      s.peerCertificates.length,
      for (final c in s.peerCertificates) ...vector16(c),
      ...h._clientRandom,
      ...h._serverRandom,
      ..._counter(h._nextSequence),
      ..._counter(h._plainSequence),
      ...u16(h._nextHandshake),
      ...u24(h._config.replayWindow),
      ..._counter(h._replay.highest),
      ...vector16(ascii.encode(h._replay.bitmap.toRadixString(16))),
      ..._v8(h._lastFinished ?? []),
      ..._v8(h._flight.isEmpty ? [] : h._flight.last.payload),
    ]);
    final bytes = Uint8List(meta.length + 48)
      ..setAll(0, meta)
      ..setAll(meta.length, h._secret!);
    final id = _random(12);
    final aes = AES(key);
    try {
      final encrypted = aes.gcm().encrypt(bytes, nonce: id, aad: _domain);
      return Uint8List.fromList([...id, ...encrypted]);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
      aes.dispose();
      h.dispose();
    }
  }

  static DtlsHandover open(
    Uint8List data,
    Uint8List key,
    DtlsConfig config,
    bool Function(String) claim,
  ) {
    if (key.length != 32) {
      throw ArgumentError('Expected a 32-byte DTLS wrapping key');
    }
    if (data.length < 28 || data.length > 196608) {
      throw const FormatException('Invalid DTLS state size');
    }
    final id = data.sublist(0, 12);
    final aes = AES(key);
    late Uint8List bytes;
    try {
      bytes = aes.gcm().decrypt(
        Uint8List.sublistView(data, 12),
        nonce: id,
        aad: _domain,
      );
    } on AuthenticationException {
      throw const FormatException('Unauthenticated DTLS state');
    } finally {
      aes.dispose();
    }
    try {
      final r = Reader(bytes);
      int counter() => ByteData.sublistView(r.take(8)).getUint64(0);
      final flags = r.byte(),
          suiteId = r.short(),
          group = r.short(),
          profile = r.short();
      final suite = config.cipherSuites
          .where((s) => s.id == suiteId)
          .firstOrNull;
      if (suite == null) {
        throw const FormatException('Disallowed DTLS state suite');
      }
      final c =
          DtlsConnection(
              isClient: flags & 1 != 0,
              config: config,
              transmit: (_) {},
            )
            .._phase = _Phase.ready
            .._resumed = flags & 2 != 0
            .._ems = flags & 4 != 0
            .._suite = suite
            .._group = group == 0 ? null : group
            .._profile = profile == 0 ? null : profile
            .._name = ascii.decode(r.vector8())
            .._protocol = utf8.decode(r.vector8())
            .._sessionId = _freeze(r.vector8())
            .._mki = _freeze(r.vector8());
      final local = r.vector8(), remote = r.vector8();
      if (flags & 8 != 0) {
        c._localCid = _freeze(local);
        c._remoteCid = _freeze(remote);
      }
      final pskHash = r.vector8(), localLeaf = r.vector8();
      c._hint = _freeze(r.vector16());
      if (suite.isPsk) c._pskHash = _freeze(pskHash);
      final count = r.byte();
      c._peer = List.unmodifiable([
        for (var i = 0; i < count; i++) _freeze(r.vector16()),
      ]);
      c._clientRandom = r.take(32);
      c._serverRandom = r.take(32);
      final next = counter();
      c._sequence = counter();
      c._rx.next = r.short();
      final window = r.uint24(), highest = counter();
      final bitmap = BigInt.parse(ascii.decode(r.vector16()), radix: 16);
      final last = r.vector8(), finished = r.vector8();
      if (last.isNotEmpty) c._lastFinished = _freeze(last);
      if (finished.isNotEmpty) {
        c._flight.add((
          type: 20,
          encrypted: false,
          payload: Uint8List.fromList([1]),
        ));
        c._flight.add((type: 22, encrypted: true, payload: _freeze(finished)));
      }
      c._master = r.take(48);
      r.finish();
      if (window != config.replayWindow || next >= 1 << 48) {
        throw const HandshakeException('Invalid DTLS handover counters');
      }
      c._validateHandover(localLeaf);
      if (!claim(base64Url.encode(id))) {
        throw StateError('DTLS transfer already claimed');
      }
      return DtlsHandover._(
        c,
        nextSequence: next,
        replay: (highest: highest, bitmap: bitmap),
      );
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }
}
