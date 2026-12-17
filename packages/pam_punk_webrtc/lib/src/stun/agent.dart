// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'message.dart';

/// Event emitted after the transaction has already been removed.
final class StunEvent {
  StunEvent._(this.transactionId, {this.message, this.error});
  StunEvent.received(StunMessage value)
    : this._(value.transactionId, message: value);
  factory StunEvent.failed(Uint8List id, Object cause) {
    if (id.length != StunMessage.transactionIdSize) {
      throw ArgumentError('Expected a 96-bit transaction ID');
    }
    return StunEvent._(
      Uint8List.fromList(id).asUnmodifiableView(),
      error: cause,
    );
  }
  final Uint8List transactionId;
  final StunMessage? message;
  final Object? error;
}

typedef StunHandler = void Function(StunEvent event);

/// A synchronous registry for a single client. Remove registrations before
/// calling the handler so it can start a new attempt with the same ID.
abstract interface class StunClientAgent {
  void start(Uint8List id, DateTime deadline);
  void stop(Uint8List id, {Object? error});
  void process(StunMessage message);
  void setHandler(StunHandler? handler);
  void collect(DateTime now);
  void close();
}

/// Drives deadline collection. A client takes ownership of a custom collector
/// and starts it once. The supplied callback reads that client's clock.
abstract interface class StunCollector {
  void start(Duration interval, void Function() collect);
  void close();
}

/// Pion's synchronous transaction registry. The caller provides the clock by
/// passing absolute deadlines to [start] and explicit instants to [collect].
/// Like Pion, [process] dispatches even unsolicited messages. Authenticate and
/// match the remote endpoint first, or use StunClient for network requests.
final class StunAgent implements StunClientAgent {
  StunAgent({this._handler});

  final _transactions = <String, DateTime>{};
  StunHandler? _handler;
  bool _closed = false;

  int get pending => _transactions.length;
  bool get isClosed => _closed;

  void _checkOpen() {
    if (_closed) throw StateError('STUN agent closed');
  }

  String _key(Uint8List id) {
    _checkOpen();
    if (id.length != StunMessage.transactionIdSize) {
      throw ArgumentError('Expected a 96-bit transaction ID');
    }
    return base64.encode(id);
  }

  @override
  void setHandler(StunHandler? handler) {
    _checkOpen();
    _handler = handler;
  }

  @override
  void start(Uint8List id, DateTime deadline) {
    final key = _key(id);
    if (_transactions.containsKey(key)) {
      throw StateError('STUN transaction already pending');
    }
    _transactions[key] = deadline;
  }

  @override
  void stop(Uint8List id, {Object? error}) {
    final key = _key(id);
    if (_transactions.remove(key) == null) {
      throw StateError('No such STUN transaction');
    }
    _notify([key], error ?? StateError('STUN transaction stopped'));
  }

  @override
  void process(StunMessage message) {
    final id = message.transactionId;
    _transactions.remove(_key(id));
    _handler?.call(StunEvent._(id, message: message));
  }

  @override
  void collect(DateTime now) {
    _checkOpen();
    final expired = [
      for (final entry in _transactions.entries)
        if (entry.value.isBefore(now)) entry.key,
    ];
    for (final key in expired) {
      _transactions.remove(key);
    }
    _notify(expired, TimeoutException('STUN transaction timed out'));
  }

  void _notify(List<String> ids, Object error) {
    final handler = _handler;
    if (handler == null) return;
    for (final id in ids) {
      handler(
        StunEvent._(base64.decode(id).asUnmodifiableView(), error: error),
      );
    }
  }

  @override
  void close() {
    _checkOpen();
    _closed = true;
    final ids = _transactions.keys.toList();
    _transactions.clear();
    try {
      _notify(ids, StateError('STUN agent closed'));
    } finally {
      _handler = null;
    }
  }
}
