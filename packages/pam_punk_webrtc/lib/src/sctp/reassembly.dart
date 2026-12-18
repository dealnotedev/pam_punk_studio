// Ported from pion/sctp v1.12.3, reassembly_queue.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'receive_window.dart';

/// Stream sequencing is independent of the association TSN. DATA uses SSNs
/// and consecutive TSNs. I-DATA uses MIDs and fragment sequence numbers.
final class _ReceiveStream {
  _ReceiveStream(this._owner, this.id, this._next);

  final ReceiveWindow _owner;
  final int id;
  int _next;
  int bytes = 0;
  int _orderedCount = 0, _unorderedCount = 0;
  final _ordered = SplayTreeMap<int, _Message>();
  final _unorderedMids = <int, _Message>{};
  int? _lastSkippedUnordered;
  // Unordered DATA has no message ID. Index each contiguous run at both
  // boundaries so a missing middle fragment can join two existing runs.
  final _starts = <int, _Message>{};
  final _ends = <int, _Message>{};

  // DATA is charged per fragment, I-DATA per message. Ordered and unordered
  // queues have separate limits, even on the same stream.
  Map<Uint8List, ({int entries, bool unordered, int? unorderedMid})>? _unread;
  Set<int>? _unreadMids;
  int _unreadOrdered = 0, _unreadUnordered = 0;

  void retain(_Delivery item) {
    final unread = _unread ??= Map.identity();
    unread[item.payload.bytes] = (
      entries: item.entries,
      unordered: item.unordered,
      unorderedMid: item.unorderedMid,
    );
    if (item.unorderedMid case final mid?) (_unreadMids ??= {}).add(mid);
    if (item.unordered) {
      _unreadUnordered += item.entries;
    } else {
      _unreadOrdered += item.entries;
    }
  }

  void consume(Uint8List data) {
    final item = _unread?.remove(data);
    if (item == null) return;
    if (item.unorderedMid case final mid?) _unreadMids!.remove(mid);
    if (item.unordered) {
      _unreadUnordered -= item.entries;
    } else {
      _unreadOrdered -= item.entries;
    }
  }

  void _checkCapacity(int count, bool unordered) {
    final limit = _owner.maxReassemblyQueueEntries;
    final unread = unordered ? _unreadUnordered : _unreadOrdered;
    if (limit > 0 && count + unread >= limit) {
      throw const FormatException('SCTP reassembly queue limit exceeded');
    }
  }

  void _accept(int length) {
    bytes += length;
    _owner._buffered += length;
  }

  void _release(
    _Message message,
    bool unordered, {
    bool discard = false,
    int? unorderedMid,
  }) {
    if (unordered) {
      _unorderedCount -= message.count;
    } else {
      _orderedCount -= message.count;
    }
    bytes -= message.size;
    if (discard) {
      _owner._buffered -= message.size;
    } else {
      _owner._ready.add((
        stream: this,
        payload: message.payload(),
        unordered: unordered,
        unorderedMid: unorderedMid,
        entries: _owner.interleaving ? 1 : message.count,
      ));
    }
  }

  void add(Chunk chunk, int tsn, int header) {
    final unordered = chunk.flags & 4 != 0;
    final begin = chunk.flags & 2 != 0;
    final end = chunk.flags & 1 != 0;
    final interleaved = _owner.interleaving;
    final data = Uint8List.sublistView(chunk.bytes, header);
    final fields = chunk.fields;
    final lastField = fields.getUint32(header - 4);
    if (unordered && !interleaved) {
      _unorderedData(tsn, begin, end, lastField, data);
      return;
    }

    final sequence = interleaved ? fields.getUint32(8) : fields.getUint16(6);
    final index = interleaved ? (begin ? 0 : lastField) : tsn;
    if (interleaved &&
        !begin &&
        (index == 0 || index >= _owner.maxMessageSize)) {
      throw const FormatException('Invalid SCTP I-DATA fragment number');
    }
    // Only ordered messages consume the ordered sequence space.
    final key = unordered
        ? sequence
        : _next + (sequence - _next).toSigned(interleaved ? 32 : 16);
    if (!unordered && key < _next) return;
    if (unordered && _unreadMids?.contains(key) == true) return;
    if (unordered &&
        _lastSkippedUnordered != null &&
        (key - _lastSkippedUnordered!).toSigned(32) <= 0) {
      return;
    }

    final pending = unordered ? _unorderedMids : _ordered;
    final existing = pending[key];
    if (existing != null && (existing.complete || existing.has(index))) return;
    if (!interleaved &&
        !begin &&
        tsn == _owner._cumulative + 1 &&
        existing?.has(tsn - 1) != true) {
      throw const FormatException('Missing SCTP DATA beginning fragment');
    }
    if (interleaved) {
      if (existing == null) _checkCapacity(pending.length, unordered);
    } else {
      _checkCapacity(_orderedCount, false);
    }
    final message = existing ?? _Message();
    message.add(
      index,
      begin ? lastField : null,
      end,
      data,
      _owner.maxMessageSize,
    );
    pending[key] = message;
    _accept(data.length);
    if (unordered) {
      _unorderedCount++;
      if (message.complete) {
        pending.remove(key);
        _release(message, true, unorderedMid: key);
      }
    } else {
      _orderedCount++;
      if (message.complete && key == _next) _drainOrdered();
    }
  }

  void _drainOrdered() {
    while (_ordered.isNotEmpty) {
      final next = _ordered[_next];
      if (next == null || !next.complete) return;
      _ordered.remove(_next++);
      _release(next, false);
    }
  }

  void _unorderedData(int tsn, bool begin, bool end, int ppid, Uint8List data) {
    _checkCapacity(_unorderedCount, true);
    final left = begin ? null : _ends[tsn - 1];
    final right = end ? null : _starts[tsn + 1];
    final before = left != null && !left.ends ? left : null;
    final after = right != null && right.ppid == null ? right : null;
    if (!begin && before == null && tsn == _owner._cumulative + 1) {
      throw const FormatException(
        'Missing unordered SCTP DATA beginning fragment',
      );
    }
    if (data.length + (before?.size ?? 0) + (after?.size ?? 0) >
        _owner.maxMessageSize) {
      throw const FormatException('SCTP message too large');
    }
    final message = _Message()
      ..add(tsn, begin ? ppid : null, end, data, _owner.maxMessageSize);
    _accept(data.length);
    _unorderedCount++;
    if (before != null) {
      _removeRun(before);
      message.join(before);
    }
    if (after != null) {
      _removeRun(after);
      message.join(after);
    }
    if (message.complete) {
      _release(message, true);
    } else {
      _saveRun(message);
    }
  }

  void _removeRun(_Message run) {
    _starts.remove(run.first);
    _ends.remove(run.last);
  }

  void _saveRun(_Message run) {
    _starts[run.first] = run;
    _ends[run.last] = run;
  }

  void discardUnorderedThrough(int tsn) {
    if (_starts.isEmpty) return;
    for (final run in _starts.values.toList()) {
      if (run.first > tsn) continue;
      _removeRun(run);
      if (run.last <= tsn) {
        _release(run, true, discard: true);
      } else {
        _unorderedCount -= tsn - run.first + 1;
        final removed = run.discardThrough(tsn);
        bytes -= removed;
        _owner._buffered -= removed;
        _saveRun(run);
      }
    }
  }

  void forward(int sequence, bool unordered) {
    if (unordered) {
      if (_lastSkippedUnordered != null &&
          (sequence - _lastSkippedUnordered!).toSigned(32) <= 0) {
        return;
      }
      _lastSkippedUnordered = sequence;
      _unorderedMids.removeWhere((mid, message) {
        if ((mid - sequence).toSigned(32) > 0) return false;
        _release(message, true, discard: true);
        return true;
      });
      return;
    }
    final last =
        _next + (sequence - _next).toSigned(_owner.interleaving ? 32 : 16);
    if (last < _next) return;
    // FORWARD-TSN abandons only incomplete messages. Deliver any completed
    // messages previously waiting behind a hole in their original order.
    while (_ordered.isNotEmpty && _ordered.firstKey()! <= last) {
      final message = _ordered.remove(_ordered.firstKey())!;
      _release(message, false, discard: !message.complete);
    }
    _next = last + 1;
    _drainOrdered();
  }
}

/// Positions are unwrapped TSNs for DATA and zero-based FSNs for I-DATA.
/// Copy bytes once on arrival so a reused datagram cannot alter queued data.
final class _Message {
  var _parts = <int, Uint8List>{};
  int first = 0, last = 0, size = 0;
  int? ppid;
  bool ends = false;

  int get count => _parts.length;
  bool get complete => ppid != null && ends && last - first + 1 == count;
  bool has(int index) => _parts.containsKey(index);

  void add(int position, int? beginPpid, bool end, Uint8List data, int limit) {
    if (size + data.length > limit) {
      throw const FormatException('SCTP message too large');
    }
    if (_parts.isEmpty) {
      first = last = position;
    } else {
      if ((beginPpid != null && (ppid != null || position > first)) ||
          (ppid != null && position < first) ||
          (end && (ends || position < last)) ||
          (ends && position > last)) {
        throw const FormatException('Conflicting SCTP fragment boundaries');
      }
      first = min(first, position);
      last = max(last, position);
    }
    ppid ??= beginPpid;
    ends |= end;
    _parts[position] = Uint8List.fromList(data);
    size += data.length;
  }

  /// Both inputs are adjacent DATA runs. Move only the smaller index so
  /// appending many tiny fragments cannot become quadratic.
  void join(_Message other) {
    if (other.last < first) {
      first = other.first;
      ppid = other.ppid;
    } else {
      last = other.last;
      ends = other.ends;
    }
    if (_parts.length < other._parts.length) {
      other._parts.addAll(_parts);
      _parts = other._parts;
    } else {
      _parts.addAll(other._parts);
    }
    size += other.size;
  }

  int discardThrough(int position) {
    var removed = 0;
    while (first <= position) {
      removed += _parts.remove(first++)!.length;
    }
    size -= removed;
    ppid = null;
    return removed;
  }

  SctpPayload payload() {
    if (count == 1) return (ppid: ppid!, bytes: _parts[first]!);
    final data = Uint8List(size);
    var offset = 0;
    for (var index = first; index <= last; index++) {
      final piece = _parts[index]!;
      data.setAll(offset, piece);
      offset += piece.length;
    }
    return (ppid: ppid!, bytes: data);
  }
}
