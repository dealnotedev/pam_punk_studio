// Portions ported from pion/ice v4.4.10 transport.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'agent.dart';

typedef IcePacket = ({Uint8List bytes, IceCandidatePair pair, IceEcn? ecn});

/// A connection belongs to one generation. The agent retires its connection
/// on restart, so late reads or writes cannot cross into a new session.
final class IceConnection {
  IceConnection._(this._generation);
  final _IceGeneration _generation;
  final _queue = Queue<IcePacket>();
  int _buffered = 0;
  int _dropped = 0;
  Object? _ended;
  Completer<IcePacket>? _pending;
  DateTime? _readDeadline, _writeDeadline;
  Timer? _timeout;

  int get bytesSent => _generation._sent;
  int get bytesReceived => _generation._received;
  int get droppedPackets => _dropped;
  IceCandidate? get localAddress => _generation._selected?.local;
  IceCandidate? get remoteAddress => _generation._selected?.remote;
  IceCandidatePair? get selectedPair => _generation.selectedPair;
  List<IceCandidatePair> get pairs => [
    for (final pair in _generation._pairs)
      IceCandidatePair._(pair, _generation._role),
  ];

  void setDeadline(DateTime? deadline) {
    setReadDeadline(deadline);
    setWriteDeadline(deadline);
  }

  void setReadDeadline(DateTime? deadline) {
    _readDeadline = deadline;
    _timeout?.cancel();
    if (deadline == null || _pending == null) return;
    // VM timers use whole milliseconds. Recheck the absolute deadline before
    // failing a read so it cannot expire ahead of a write with the same limit.
    final remaining = deadline.difference(DateTime.now()).inMicroseconds;
    final delay = Duration(milliseconds: (remaining + 999) ~/ 1000);
    _timeout = Timer(delay, () {
      if (deadline.isAfter(DateTime.now())) {
        setReadDeadline(deadline);
        return;
      }
      final read = _pending;
      _pending = null;
      read?.completeError(TimeoutException('ICE read deadline'));
    });
  }

  void setWriteDeadline(DateTime? deadline) => _writeDeadline = deadline;

  /// Read one datagram. For callback-based agents, the callback owns the data.
  Future<Uint8List> read() async => (await readWithAttributes()).bytes;

  Future<IcePacket> readWithAttributes() async {
    if (_ended != null) throw _ended!;
    if (_generation._agent.onDatagram != null) {
      throw StateError('This agent delivers packets to its callback');
    }
    if (_pending != null) throw StateError('An ICE read is already pending');
    if (_readDeadline?.isAfter(DateTime.now()) == false) {
      throw TimeoutException('ICE read deadline');
    }
    if (_queue.isNotEmpty) {
      final packet = _queue.removeFirst();
      _buffered -= packet.bytes.length;
      return packet;
    }
    final pending = _pending = Completer<IcePacket>();
    setReadDeadline(_readDeadline);
    return pending.future;
  }

  void _push(Uint8List bytes, _Pair pair) {
    if (_ended != null) return;
    final packet = (
      bytes: bytes,
      pair: IceCandidatePair._(pair, _generation._role),
      ecn: switch (pair.route.transport) {
        IcePacketMetadata info => info.currentEcn,
        _ => null,
      },
    );
    final read = _pending;
    if (read != null) {
      _timeout?.cancel();
      _pending = null;
      read.complete(packet);
    } else if (_buffered + bytes.length <= 1000000 && _queue.length < 4096) {
      _buffered += bytes.length;
      _queue.add(packet);
    } else {
      _dropped++;
    }
  }

  int write(Uint8List bytes, {IceCandidatePair? pair}) {
    if (_ended != null) throw _ended!;
    if (_writeDeadline?.isAfter(DateTime.now()) == false) {
      throw TimeoutException('ICE write deadline');
    }
    if (pair == null) {
      _generation.send(bytes);
    } else {
      _generation._sendToPair(pair, bytes);
    }
    return bytes.length;
  }

  void _stop(Object error) {
    if (_ended != null) return;
    _ended = error;
    _timeout?.cancel();
    _queue.clear();
    _buffered = 0;
    _pending?.completeError(error);
    _pending = null;
  }

  Future<void> close() => _generation._agent._current == _generation
      ? _generation._agent.close()
      : Future.value();
}
