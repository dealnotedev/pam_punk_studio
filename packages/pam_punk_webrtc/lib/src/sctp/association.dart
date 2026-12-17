// Portions ported from pion/sctp.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../data_channel/message.dart';
import 'packet.dart';
import 'receive_window.dart';
import 'send_window.dart';

enum _State { idle, cookieWait, cookieEchoed, established, closed }

/// One active SCTP association over an authenticated, connected DTLS session.
/// The loopback profile uses port 5000 on both sides and one ordered stream.
/// It negotiates no extensions and cannot restart or reset a stream.
final class SctpAssociation {
  SctpAssociation({
    required this.transmit,
    required this.onConnected,
    required this.onMessage,
    required this.onError,
    required this.streamId,
  }) {
    RangeError.checkValueInInterval(streamId, 0, 65534, 'streamId');
  }

  static const maxMessageSize = sctpMessageLimit;
  final void Function(Uint8List) transmit;
  final void Function() onConnected;
  final void Function(SctpPayload) onMessage;
  final void Function(Object) onError;
  final int streamId;

  final _random = Random.secure();
  late final _tag = 1 + _random.nextInt(0xffffffff);
  late final _firstTsn = _random.nextInt(1 << 32);
  _State _state = _State.idle;
  int _remoteTag = 0;
  int? _remoteTsn;
  Uint8List? _cookie;
  Timer? _timer;
  SendWindow? _sender;
  ReceiveWindow? _receiver;

  void start() {
    if (_state != _State.idle) throw StateError('SCTP already started');
    _state = _State.cookieWait;
    _handshake(_init());
  }

  // Simultaneous open uses the same tag, first TSN and stream counts in
  // both INIT and INIT ACK (RFC 9260 section 5.2.1).
  Chunk _init([Uint8List? cookie]) {
    final chunk = cookie == null
        ? Chunk(Chunk.init, 16)
        : Chunk(Chunk.initAck, 20 + cookie.length);
    chunk.fields
      ..setUint32(0, _tag)
      ..setUint32(4, ReceiveWindow.capacity)
      ..setUint16(8, streamId + 1)
      ..setUint16(10, streamId + 1)
      ..setUint32(12, _firstTsn);
    if (cookie != null) {
      chunk.fields
        ..setUint16(16, 7)
        ..setUint16(18, 4 + cookie.length);
      chunk.bytes.setAll(20, cookie);
    }
    return chunk;
  }

  void _handshake(Chunk chunk, [int retries = 0]) {
    _timer?.cancel();
    if (retries > 5) {
      _fail(TimeoutException('SCTP association handshake timed out'));
      return;
    }
    _timer = Timer(
      Duration(milliseconds: 250 << min(3, retries)),
      () => _handshake(chunk, retries + 1),
    );
    _emit(chunk);
  }

  void _emit(Chunk chunk) {
    if (_state == _State.closed) return;
    try {
      transmit(chunk.packet(chunk.type == Chunk.init ? 0 : _remoteTag));
    } catch (error) {
      _fail(error);
    }
  }

  void receive(Uint8List packet) {
    if (_state == _State.idle || _state == _State.closed) return;
    try {
      var acknowledge = false;
      for (final chunk in Chunk.parse(packet, _tag)) {
        if (_state == _State.closed) return;
        switch (chunk.type) {
          case Chunk.init || Chunk.initAck:
            _handleInit(chunk);
          case Chunk.cookieEcho:
            if (_matchesCookie(chunk.bytes)) _establish(reply: true);
          case Chunk.cookieAck:
            if (_state == _State.cookieEchoed && chunk.bytes.isEmpty) {
              _establish(reply: false);
            }
          case Chunk.abort:
            throw StateError('Peer aborted the SCTP association');
          case Chunk.data:
            if (_state == _State.established) {
              _receiver!.add(chunk);
              acknowledge = true;
            }
          case Chunk.sack:
            if (_state == _State.established) _sender!.acknowledge(chunk);
          case Chunk.heartbeat:
            if (_state == _State.established &&
                chunk.bytes.length >= 4 &&
                chunk.bytes.length <= sctpMtu - 16 &&
                chunk.fields.getUint16(0) == 1 &&
                chunk.fields.getUint16(2) == chunk.bytes.length) {
              _emit(
                Chunk(Chunk.heartbeatAck, chunk.bytes.length)
                  ..bytes.setAll(0, chunk.bytes),
              );
            }
          case Chunk.shutdown:
            if (_state == _State.established && chunk.bytes.length == 4) {
              _emit(Chunk(Chunk.shutdownAck));
              throw StateError('Peer shut down the SCTP association');
            }
          default:
            // Unknown chunks with the high bit clear stop packet processing.
            if (chunk.type & 0x80 == 0) return;
        }
      }
      if (acknowledge && _state == _State.established) {
        _emit(_receiver!.acknowledgement());
      }
    } catch (error) {
      _fail(error);
    }
  }

  void _handleInit(Chunk chunk) {
    final ack = chunk.type == Chunk.initAck;
    if (_state == _State.established ||
        (ack && _state != _State.cookieWait) ||
        chunk.bytes.length < 16) {
      return;
    }
    final fields = chunk.fields;
    final tag = fields.getUint32(0);
    final credit = fields.getUint32(4);
    final tsn = fields.getUint32(12);
    if (tag == 0 ||
        credit < 1500 ||
        fields.getUint16(8) <= streamId ||
        fields.getUint16(10) <= streamId ||
        (_remoteTag != 0 && (_remoteTag != tag || _remoteTsn != tsn))) {
      return;
    }
    Uint8List? cookie;
    for (var offset = 16; offset < chunk.bytes.length;) {
      if (offset + 4 > chunk.bytes.length) return;
      final type = fields.getUint16(offset);
      final size = fields.getUint16(offset + 2);
      if (size < 4 || offset + size > chunk.bytes.length) return;
      if (type == 7) {
        if (!ack || cookie != null || size == 4 || size > sctpMtu - 12) return;
        cookie = Uint8List.sublistView(chunk.bytes, offset + 4, offset + size);
      }
      offset += (size + 3) & ~3;
    }
    if (ack && cookie == null) return;
    _remoteTag = tag;
    _remoteTsn = tsn;
    _sender ??= SendWindow(streamId, _firstTsn, credit, _emit, _fail);
    _receiver ??= ReceiveWindow(streamId, tsn, onMessage);
    if (cookie != null) {
      _state = _State.cookieEchoed;
      _handshake(
        Chunk(Chunk.cookieEcho, cookie.length)..bytes.setAll(0, cookie),
      );
    } else {
      // Like Pion, retain a random cookie for this single in-memory association.
      final token = _cookie ??= Uint8List.fromList(
        List.generate(32, (_) => _random.nextInt(256)),
      );
      _emit(_init(token));
    }
  }

  bool _matchesCookie(Uint8List echo) {
    final cookie = _cookie;
    if (cookie == null || echo.length != cookie.length) return false;
    var different = 0;
    for (var i = 0; i < echo.length; i++) {
      different |= echo[i] ^ cookie[i];
    }
    return different == 0;
  }

  void _establish({required bool reply}) {
    final first = _state != _State.established;
    _state = _State.established;
    _timer?.cancel();
    if (reply) _emit(Chunk(Chunk.cookieAck));
    if (first && _state == _State.established) onConnected();
  }

  Future<void> send(SctpPayload payload) {
    if (_state != _State.established) {
      return Future.error(StateError('SCTP is not established'));
    }
    return _sender!.send(payload);
  }

  void _fail(Object error) {
    if (_state == _State.closed) return;
    _close(error);
    onError(error);
  }

  void close() => _close(null);

  void _close(Object? error) {
    _state = _State.closed;
    _timer?.cancel();
    _sender?.close(error);
    _sender = null;
    _receiver = null;
    _cookie = null;
  }
}
