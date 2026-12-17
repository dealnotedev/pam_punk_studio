// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'association.dart';

final _random = Random.secure();
int _random32() => _random.nextInt(1 << 32);
int _newTag() => 1 + _random.nextInt(0xffffffff);
Uint8List _uint32(int value) =>
    (ByteData(4)..setUint32(0, value)).buffer.asUint8List();

final class _Init {
  _Init(
    this.tag,
    this.tsn,
    this.credit,
    this.inbound,
    this.outbound,
    this.extensions,
    this.zeroChecksum, {
    this.cookie,
    this.addresses = false,
    this.unknown = const [],
  });

  factory _Init.local(
    SctpConfig config,
    int tag,
    int tsn, {
    _Init? peer,
    Uint8List? cookie,
  }) => _Init(
    tag,
    tsn,
    config.maxReceiveBufferSize,
    min(config.inboundStreams, peer?.outbound ?? 65535),
    min(config.outboundStreams, peer?.inbound ?? 65535),
    {
      if (config.enableStreamReset) Chunk.reconfig,
      if (config.enablePartialReliability) Chunk.forwardTsn,
      if (config.enableInterleaving) Chunk.iData,
      if (config.enableInterleaving && config.enablePartialReliability)
        Chunk.iForwardTsn,
    },
    config.enableZeroChecksum,
    cookie: cookie,
    unknown: peer?.unknown ?? [],
  );

  final int tag, tsn, credit, inbound, outbound;
  final Set<int> extensions;
  final bool zeroChecksum, addresses;
  final Uint8List? cookie;
  final List<SctpParameter> unknown;

  Chunk chunk() {
    final options = SctpParameter.pack([
      if (cookie != null) SctpParameter(7, cookie!),
      if (extensions.isNotEmpty)
        SctpParameter(0x8008, Uint8List.fromList(extensions.toList())),
      if (zeroChecksum) SctpParameter(0x8001, _uint32(1)),
      for (final p in unknown) SctpParameter(8, p.encode()),
    ]);
    final result = Chunk(
      cookie == null ? Chunk.init : Chunk.initAck,
      16 + options.length,
    );
    result.fields
      ..setUint32(0, tag)
      ..setUint32(4, credit)
      ..setUint16(8, outbound)
      ..setUint16(10, inbound)
      ..setUint32(12, tsn);
    result.bytes.setAll(16, options);
    return result;
  }

  static _Init token(Uint8List bytes) {
    if (bytes.length < 20 ||
        bytes[0] != Chunk.init ||
        ByteData.sublistView(bytes).getUint16(2) != bytes.length) {
      throw const FormatException('Invalid SCTP out-of-band token');
    }
    return parse(
      Chunk(Chunk.init, bytes.length - 4)
        ..bytes.setRange(0, bytes.length - 4, bytes, 4),
    );
  }

  static _Init parse(Chunk chunk) {
    if (chunk.bytes.length < 16) throw const FormatException('Short SCTP INIT');
    final f = chunk.fields;
    final tag = f.getUint32(0),
        credit = f.getUint32(4),
        outbound = f.getUint16(8),
        inbound = f.getUint16(10);
    if (tag == 0 || credit < 1500 || inbound == 0 || outbound == 0) {
      throw const FormatException('Invalid SCTP INIT fields');
    }
    Uint8List? cookie;
    var zero = false, addresses = false;
    final extensions = <int>{};
    final unknown = <SctpParameter>[];
    for (final param in SctpParameter.parse(chunk.bytes, offset: 16)) {
      final bytes = param.value;
      switch (param.type) {
        case 7:
          if (chunk.type != Chunk.initAck ||
              cookie != null ||
              bytes.isEmpty ||
              bytes.length > 65512) {
            throw const FormatException('Invalid state cookie');
          }
          cookie = Uint8List.fromList(bytes);
        case 0x8008:
          extensions.addAll(bytes);
        case 0xc000:
          extensions.add(Chunk.forwardTsn);
        case 0x8001:
          if (bytes.length != 4) {
            throw const FormatException('Invalid zero checksum parameter');
          }
          zero = ByteData.sublistView(bytes).getUint32(0) == 1;
        case 5 || 6 || 11:
          addresses = true;
        case 8 ||
            9 ||
            12 ||
            0x8000 ||
            0x8002 ||
            0x8003 ||
            0x8004 ||
            0x8005 ||
            0xc006:
          continue;
        default:
          if (param.type & 0x4000 != 0) unknown.add(param);
          if (param.type & 0x8000 == 0) {
            throw const FormatException('Unsupported mandatory INIT parameter');
          }
      }
    }
    if (chunk.type == Chunk.initAck && cookie == null) {
      throw const FormatException('Missing SCTP state cookie');
    }
    return _Init(
      tag,
      f.getUint32(12),
      credit,
      inbound,
      outbound,
      extensions,
      zero,
      cookie: cookie,
      addresses: addresses,
      unknown: unknown,
    );
  }

  SctpMetadata negotiate(_Init remote) {
    bool supports(int type) =>
        extensions.contains(type) && remote.extensions.contains(type);
    final interleaving = supports(Chunk.iData);
    final partial = interleaving
        ? (supports(Chunk.iForwardTsn)
              ? SctpPartialReliability.iForwardTsn
              : SctpPartialReliability.none)
        : (supports(Chunk.forwardTsn)
              ? SctpPartialReliability.forwardTsn
              : SctpPartialReliability.none);
    return SctpMetadata._(
      min(inbound, remote.outbound),
      min(outbound, remote.inbound),
      interleaving,
      partial,
      supports(Chunk.reconfig),
      remote.zeroChecksum,
      zeroChecksum,
    );
  }
}

Uint8List _randomBytes(int count) =>
    Uint8List.fromList(List.generate(count, (_) => _random.nextInt(256)));

bool _equal(Uint8List a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

final class _Challenge {
  _Challenge(this.peer, this.tag, this.firstTsn, this.cookie, this.issuedAt);
  final int tag, firstTsn, issuedAt;
  final _Init peer;
  final Uint8List cookie;

  bool matches(int receivedTag, Uint8List token) =>
      receivedTag == tag && _equal(token, cookie);
}

extension _Handshake on SctpAssociation {
  // Pion restartCookie. Sign both tie-tags, the replacement tag and TSN,
  // the monotonic issue time and the original peer INIT body. This allows
  // competing offers without keeping any unconfirmed association state.
  _Challenge _offerRestart(_Init peer, Uint8List init) {
    final key = _restartKey ??= Hmac(sha256, _randomBytes(32));
    var tag = _newTag();
    while (tag == _tag) {
      tag = _newTag();
    }
    final tsn = (_sender!.lastTsn + 1).toUnsigned(32);
    final issuedAt = _clock.elapsedMicroseconds;
    final raw = Uint8List(24 + init.length);
    ByteData.sublistView(raw)
      ..setUint64(0, issuedAt * 1000)
      ..setUint32(8, _tag)
      ..setUint32(12, _remote!.tag)
      ..setUint32(16, tag)
      ..setUint32(20, tsn);
    raw.setAll(24, init);
    final token = Uint8List.fromList([...raw, ...key.convert(raw).bytes]);
    return _Challenge(peer, tag, tsn, token, issuedAt);
  }

  _Challenge? _verifyRestart(int tag, Uint8List token) {
    final key = _restartKey;
    if (key == null ||
        _metadata == null ||
        tag == _tag ||
        token.length < 24 + 16 + 32) {
      return null;
    }
    final raw = Uint8List.sublistView(token, 0, token.length - 32);
    final mac = Uint8List.sublistView(token, raw.length);
    if (!_equal(mac, key.convert(raw).bytes)) return null;
    final fields = ByteData.sublistView(raw);
    if (fields.getUint32(8) != _tag ||
        fields.getUint32(12) != _remote!.tag ||
        fields.getUint32(16) != tag) {
      return null;
    }
    final init = Chunk(Chunk.init, raw.length - 24)
      ..bytes.setRange(0, raw.length - 24, raw, 24);
    final peer = _Init.parse(init);
    if (peer.tag == _remote!.tag) return null;
    return _Challenge(
      peer,
      tag,
      fields.getUint32(20),
      Uint8List.fromList(token),
      fields.getUint64(0) ~/ 1000,
    );
  }

  void _handleInit(Chunk chunk) {
    final ack = chunk.type == Chunk.initAck;
    if (ack && _state != SctpState.cookieWait) return;
    final _Init peer;
    try {
      peer = _Init.parse(chunk);
    } on FormatException {
      _invalidPackets++;
      return;
    }
    if (ack) {
      if (_remote != null &&
          (_remote!.tag != peer.tag || _remote!.tsn != peer.tsn)) {
        return;
      }
      _remote = peer;
      _state = SctpState.cookieEchoed;
      _handshake(
        Chunk(Chunk.cookieEcho, peer.cookie!.length)
          ..bytes.setAll(0, peer.cookie!),
      );
      return;
    }
    if (_state == SctpState.shutdownAckSent) {
      _sendShutdown();
      return;
    }
    final _Challenge challenge;
    if (_metadata != null) {
      if (_remote!.tag == peer.tag) return;
      if (peer.addresses) {
        _emit(_cause(Chunk.abort, 11, []), tag: peer.tag);
        return;
      }
      if (chunk.bytes.length + 56 > config.mtu) return;
      challenge = _offerRestart(peer, chunk.bytes);
    } else {
      if (_state != SctpState.listening &&
          _remote != null &&
          (_remote!.tag != peer.tag || _remote!.tsn != peer.tsn)) {
        return;
      }
      final pending = _challenge;
      if (pending != null &&
          pending.peer.tag == peer.tag &&
          pending.peer.tsn == peer.tsn &&
          _clock.elapsedMicroseconds - pending.issuedAt <
              config.cookieLifetime.inMicroseconds) {
        challenge = pending;
      } else {
        challenge = _challenge = _Challenge(
          peer,
          _tag,
          _firstTsn,
          _randomBytes(32),
          _clock.elapsedMicroseconds,
        );
      }
      if (_state == SctpState.listening || _remote == null) {
        _remote = challenge.peer;
      }
    }
    // The parameter report can be larger than the inbound INIT. Keep the
    // response within the datagram MTU and the 16-bit chunk size limit.
    if (challenge.peer.unknown.fold<int>(0, (n, p) => n + 8 + p.value.length) +
            challenge.cookie.length +
            36 >
        config.mtu) {
      return;
    }
    final reply = _Init.local(
      config,
      challenge.tag,
      challenge.firstTsn,
      peer: challenge.peer,
      cookie: challenge.cookie,
    ).chunk();
    if (reply.paddedSize + 12 > config.mtu) return;
    _emit(reply, tag: peer.tag);
  }

  bool _handleEcho(int tag, Chunk chunk) {
    final pending = _challenge;
    final challenge = pending != null && pending.matches(tag, chunk.bytes)
        ? pending
        : _verifyRestart(tag, chunk.bytes);
    if (challenge == null) return false;
    if (_metadata != null && tag == _tag) {
      _emit(Chunk(Chunk.cookieAck));
      return true;
    }
    final age = _clock.elapsedMicroseconds - challenge.issuedAt;
    if (age < 0 || age >= config.cookieLifetime.inMicroseconds) {
      final stale = (age - config.cookieLifetime.inMicroseconds).clamp(
        0,
        0xffffffff,
      );
      _emit(_cause(Chunk.error, 3, _uint32(stale)), tag: challenge.peer.tag);
      if (identical(challenge, pending)) _challenge = null;
      if (_state == SctpState.listening) _remote = null;
      return false;
    }
    if (_state == SctpState.shutdownAckSent) {
      _sendShutdown();
      _emit(_cause(Chunk.error, 10, []), tag: challenge.peer.tag);
      return false;
    }
    final restart = _metadata != null;
    if (restart) {
      _release(StateError('SCTP association restarted'), restart: true);
      _restarts++;
      _tag = challenge.tag;
      _firstTsn = challenge.firstTsn;
      _challenge = challenge;
      _restartKey = null;
    }
    _remote = challenge.peer;
    _establish(reply: true, restart: restart);
    return true;
  }

  void _handshake(Chunk chunk, [int retries = 0]) {
    _control?.cancel();
    if (retries > config.maxControlRetransmissions) {
      _fail(TimeoutException('SCTP handshake retries exhausted'));
      return;
    }
    if (retries > 0) _controlRetries++;
    _control = Timer(_backoff(retries), () => _handshake(chunk, retries + 1));
    _emit(chunk);
  }
}
