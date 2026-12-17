// Portions ported from pion/sctp v1.12.3.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'send_window.dart';

/// Fragments of a single message share its reliability decision. Abandoning
/// any one fragment must also stop retransmission of every other fragment.
final class _Message {
  _Message(
    this.stream,
    this.sequence,
    this.priority,
    this.unordered,
    this.maxRetransmits,
    this.lifetime,
  );
  final int stream, sequence, priority;
  final bool unordered;
  final int? maxRetransmits, lifetime;
  bool get partial => maxRetransmits != null || lifetime != null;
  late final inFlight = <_Fragment>{};
  int? expires;
  bool abandoned = false;
}

enum _Retry { fast, rack, timer, probe }

final class _Fragment {
  _Fragment(this.message, this.chunk, this.size);
  final _Message message;
  final Chunk chunk;
  final int size;
  int get wireSize => chunk.paddedSize;
  int get tsn => chunk.fields.getUint32(0);
  int sentAt = 0, sends = 0, missing = 0;
  double finish = 0;
  bool acked = false;
  _Retry? retry;

  SctpScheduleHead get head => (
    streamId: message.stream,
    priority: message.priority,
    messageId: message.sequence,
    fragmentSequence: chunk.flags & 2 != 0 ? 0 : chunk.fields.getUint32(12),
    userDataLength: size,
    beginning: chunk.flags & 2 != 0,
    ending: chunk.flags & 1 != 0,
    unordered: message.unordered,
  );
}

/// DATA messages must be contiguous in TSN space. I-DATA allows independent
/// scheduling by fragment. The scheduler only chooses a TSN at dequeue time.
final class _Pending {
  _Pending(this.interleaving, this.options);
  final bool interleaving;
  final SctpSenderOptions options;
  bool get _weighted =>
      interleaving &&
      options.selectStream == null &&
      options.scheduler == SctpScheduler.weightedFair;
  final _queues = <int, Queue<_Fragment>>{};
  final _active = <int>{};
  double _virtualTime = 0;
  int? _selected;
  int length = 0;
  bool get isEmpty => length == 0;
  bool get isNotEmpty => length != 0;

  int _id(_Message m) => interleaving ? m.stream : (m.unordered ? 1 : 0);

  void add(_Fragment f) {
    final id = _id(f.message);
    final queue = _queues.putIfAbsent(id, () => Queue<_Fragment>());
    if (_weighted) {
      final last = queue.isEmpty ? _virtualTime : queue.last.finish;
      f.finish = max(_virtualTime, last) + f.size / max(1, f.message.priority);
    }
    queue.add(f);
    _active.add(id);
    length++;
  }

  int _select() {
    if (!interleaving) return _active.contains(1) ? 1 : 0;
    final select = options.selectStream;
    if (select != null) {
      final heads = List<SctpScheduleHead>.unmodifiable(
        _active.map((id) => _queues[id]!.first.head),
      );
      final chosen = select(heads);
      if (!heads.any((head) => head.streamId == chosen)) {
        throw StateError('SCTP scheduler chose inactive stream $chosen');
      }
      return chosen;
    }
    if (options.scheduler == SctpScheduler.roundRobin) return _active.first;
    int? selected;
    var earliest = double.infinity;
    for (final id in _active) {
      final finish = _queues[id]!.first.finish;
      if (finish < earliest || (finish == earliest && id < selected!)) {
        earliest = finish;
        selected = id;
      }
    }
    return selected!;
  }

  // For classic DATA only the first actual transmission locks a message.
  // An unordered message can overtake an ordered one still waiting for credit.
  int get _front =>
      interleaving ? (_selected ??= _select()) : (_selected ?? _select());
  _Fragment get first => _queues[_front]!.first;

  void pop() {
    final id = _front;
    final queue = _queues[id]!;
    final f = queue.removeFirst();
    length--;
    if (!interleaving && f.chunk.flags & 1 == 0) {
      _selected = id;
    } else {
      _selected = null;
      _active.remove(id);
      if (queue.isEmpty) {
        _queues.remove(id);
      } else {
        _active.add(id);
      }
    }
    if (_weighted) {
      _virtualTime = max(_virtualTime, f.finish);
    }
  }

  /// Only a message with a transmitted first fragment can expire. Any
  /// remaining unsent fragments therefore form a prefix of this queue.
  void discard(_Message m, void Function(_Fragment) release) {
    final id = _id(m);
    final queue = _queues[id];
    if (queue == null || !identical(queue.first.message, m)) return;
    while (queue.isNotEmpty && identical(queue.first.message, m)) {
      release(queue.removeFirst());
      length--;
    }
    if (_selected == id) _selected = null;
    if (queue.isEmpty) {
      _queues.remove(id);
      _active.remove(id);
    }
  }

  void clear() {
    _queues.clear();
    _active.clear();
    _selected = null;
    length = 0;
  }
}
