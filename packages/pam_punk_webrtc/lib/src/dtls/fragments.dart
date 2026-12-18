// Portions ported from pion/dtls v3.1.16.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'engine.dart';

/// Hold a bounded window of handshake messages. Count a byte only once even
/// when a retransmission splits the message at different MTU boundaries.
final class _Reassembly {
  int next = 0;
  int _allocated = 0;
  final _pending = <int, _Partial>{};

  void clear() {
    _pending.clear();
    _allocated = 0;
  }

  void add(int type, int seq, int length, int offset, Uint8List fragment) {
    if (seq > next + 16) return;
    var partial = _pending[seq];
    if (partial == null) {
      if (length + _allocated > 262144) {
        throw const FormatException('DTLS handshake buffer limit exceeded');
      }
      _allocated += length;
      partial = _pending[seq] = _Partial(type, length);
    }
    if (partial.type != type || length != partial.bytes.length) {
      throw const FormatException('Conflicting DTLS fragment metadata');
    }
    for (var i = 0; i < fragment.length; i++) {
      final p = offset + i;
      if (partial.seen[p] == 0) {
        partial.bytes[p] = fragment[i];
        partial.seen[p] = 1;
        partial.remaining--;
      } else if (partial.bytes[p] != fragment[i]) {
        throw const FormatException('Conflicting DTLS fragment data');
      }
    }
  }

  _Partial? pop() {
    final partial = _pending[next];
    if (partial == null || partial.remaining != 0) return null;
    _pending.remove(next++);
    _allocated -= partial.bytes.length;
    return partial;
  }
}

final class _Partial {
  _Partial(this.type, int size)
    : bytes = Uint8List(size),
      seen = Uint8List(size),
      remaining = size;
  final int type;
  final Uint8List bytes, seen;
  int remaining;
}

Iterable<Uint8List> _fragment(Uint8List message, int capacity) sync* {
  if (message.length <= capacity) {
    yield message;
    return;
  }
  for (var start = 12; start < message.length; start += capacity - 12) {
    final end = min(start + capacity - 12, message.length);
    yield Uint8List.fromList([
      ...message.take(6),
      ...u24(start - 12),
      ...u24(end - start),
      ...Uint8List.sublistView(message, start, end),
    ]);
  }
}
