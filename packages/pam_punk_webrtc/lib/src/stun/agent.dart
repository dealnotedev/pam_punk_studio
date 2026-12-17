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
  final Uint8List transactionId;
  final StunMessage? message;
  final Object? error;
}

typedef StunHandler = void Function(StunEvent event);

/// Pion's synchronous transaction registry. The caller provides the clock by
/// passing absolute deadlines to [start] and explicit instants to [collect].
/// Like Pion, [process] dispatches even unsolicited messages. Authenticate and
/// match the remote endpoint first, or use StunClient for network requests.
final class StunAgent {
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

  void setHandler(StunHandler? handler) {
    _checkOpen();
    _handler = handler;
  }

  void start(Uint8List id, DateTime deadline) {
    final key = _key(id);
    if (_transactions.containsKey(key)) {
      throw StateError('STUN transaction already pending');
    }
    _transactions[key] = deadline;
  }

  void stop(Uint8List id, {Object? error}) {
    final key = _key(id);
    if (_transactions.remove(key) == null) {
      throw StateError('No such STUN transaction');
    }
    _notify([key], error ?? StateError('STUN transaction stopped'));
  }

  void process(StunMessage message) {
    final id = message.transactionId;
    _transactions.remove(_key(id));
    _handler?.call(StunEvent._(id, message: message));
  }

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
