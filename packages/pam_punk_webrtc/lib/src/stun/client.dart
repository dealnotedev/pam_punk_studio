// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'agent.dart';
import 'message.dart';

typedef StunSender = void Function(
  Uint8List data,
  InternetAddress address,
  int port,
);

/// Pion uses an increasing number of RTOs per attempt. RFC 8489 doubles
/// the interval and waits 16 initial RTOs after the final request.
enum StunRetryPolicy { pion, rfc8489 }

final class StunIntegrityException extends StateError {
  StunIntegrityException() : super('STUN response authentication failed');
}

/// Per-client collection hooks corresponding to Pion's WithAgent, WithClock,
/// WithCollector and WithTimeoutRate. Custom instances belong to one client.
final class StunClientOptions {
  const StunClientOptions({
    this.agent,
    this.clock,
    this.collector,
    this.onUnhandled,
    this.collectionInterval = const Duration(milliseconds: 5),
  });

  final StunClientAgent? agent;
  final DateTime Function()? clock;
  final StunCollector? collector;

  /// Receives unsolicited messages on standalone connections. These have
  /// valid framing but the consumer must verify any required credentials.
  final StunHandler? onUnhandled;
  final Duration collectionInterval;
}

DateTime Function() _monotonicClock() {
  final epoch = DateTime.now().toUtc();
  final stopwatch = Stopwatch()..start();
  return () => epoch.add(stopwatch.elapsed);
}

/// Transactions on an application-owned socket. Call [receive] for each
/// inbound STUN response. Requests, indications and non-STUN traffic remain
/// available to other users of the socket. [close] never closes that socket.
final class StunClient {
  StunClient({
    required this._send,
    this.reliable = false,
    StunClientOptions options = const StunClientOptions(),
  }) : _agent = options.agent ?? StunAgent(),
       _clock = options.clock ?? _monotonicClock(),
       _collector = options.collector,
       _interval = options.collectionInterval {
    if (_interval <= Duration.zero) {
      throw ArgumentError('STUN collection interval must be positive');
    }
    _agent.setHandler(_event);
    try {
      _collector?.start(_interval, collect);
    } catch (_) {
      close();
      rethrow;
    }
  }

  final StunSender _send;
  final bool reliable;
  final StunClientAgent _agent;
  final DateTime Function() _clock;
  final StunCollector? _collector;
  final Duration _interval;
  Timer? _ticker;
  final _transactions = <String, _Transaction>{};
  bool _closed = false;

  int get pending => _transactions.length;
  bool get isClosed => _closed;
  bool isPending(Uint8List id) => _transactions.containsKey(base64.encode(id));

  /// Expire due requests synchronously. Normally called automatically. Late
  /// calls by a collector after close cannot resurrect a transaction.
  void collect() {
    if (_closed) return;
    try {
      _agent.collect(_clock());
    } catch (error) {
      close(error: error);
    }
  }

  void _event(StunEvent event) {
    if (_closed) return;
    final id = base64.encode(event.transactionId);
    final tx = _transactions[id];
    if (tx == null) return;
    final reply = event.message;
    if (reply != null) {
      // Even a custom registry cannot complete an unauthenticated request.
      if (!identical(reply, tx.accepted)) {
        _fail(id, StunIntegrityException(), registered: false);
        return;
      }
      _remove(id);
      tx.completer.complete(reply);
    } else if (event.error is TimeoutException) {
      tx.nextAttempt();
    } else {
      _fail(
        id,
        event.error ?? StateError('STUN transaction stopped'),
        registered: false,
      );
    }
  }

  /// Send without registering a transaction, e.g. a TURN indication.
  void send(StunMessage message, InternetAddress address, int port) {
    if (_closed) throw StateError('STUN client closed');
    RangeError.checkValueInInterval(port, 1, 65535, 'port');
    _send(message.bytes, address, port);
  }

  /// Retransmits the original packet with exponential backoff. The default
  /// RFC 8489 schedule sends at 0, .5, 1.5, 3.5, 7.5, 15.5 and 31.5 seconds,
  /// then waits a final 16 RTOs. [timeout] can impose an earlier deadline.
  ///
  /// Set [password] for short-term authentication, or [integrityKey] for a
  /// derived key. [allowUnauthenticatedError] permits unsigned TURN 401/438
  /// challenges with a realm and nonce, as sent by pion/turn. The caller
  /// must check that the realm is unchanged before retrying. ICE role
  /// conflict errors still require the transaction's key.
  Future<StunMessage> transact(
    StunMessage request,
    InternetAddress address,
    int port, {
    String? password,
    List<int>? integrityKey,
    bool requireFingerprint = false,
    bool allowUnauthenticatedError = false,
    Duration initialRto = const Duration(milliseconds: 500),
    int attempts = 7,
    StunRetryPolicy retryPolicy = StunRetryPolicy.rfc8489,
    Duration? timeout,
  }) {
    if (_closed) return Future.error(StateError('STUN client closed'));
    if (request.messageClass != StunClass.request) {
      throw ArgumentError('Expected STUN request');
    }
    RangeError.checkValueInInterval(port, 1, 65535, 'port');
    RangeError.checkValueInInterval(attempts, 1, 16, 'attempts');
    if (initialRto <= Duration.zero ||
        (timeout != null && timeout <= Duration.zero)) {
      throw ArgumentError('STUN timeouts must be positive');
    }
    if (password != null && integrityKey != null) {
      throw ArgumentError('Use either password or integrityKey');
    }
    final id = base64.encode(request.transactionId);
    if (_transactions.containsKey(id)) {
      throw StateError('STUN transaction already pending');
    }
    final key = password != null
        ? utf8.encode(password)
        : integrityKey == null
        ? null
        : Uint8List.fromList(integrityKey);
    final sha256 = request.get(StunAttr.messageIntegritySha256) != null;
    if ((sha256 || request.get(StunAttr.messageIntegrity) != null) &&
        key == null) {
      throw ArgumentError(
        'Signed requests require a key for response verification',
      );
    }
    final transaction = _Transaction(
      address: address,
      port: port,
      method: request.method,
      key: key,
      useSha256: sha256,
      requireFingerprint: requireFingerprint,
      allowUnauthenticatedError: allowUnauthenticatedError,
    );
    _transactions[id] = transaction;

    final budget =
        timeout ??
        (reliable ? const Duration(seconds: 39, milliseconds: 500) : null);
    DateTime? limit;
    var sent = 0;
    void transmit() {
      var registered = false;
      try {
        final now = _clock();
        if (sent == 0 && budget != null) limit = now.add(budget);
        final end = limit;
        if (sent == attempts ||
            (sent > 0 && reliable) ||
            (end != null && !now.isBefore(end))) {
          _fail(
            id,
            transaction.integrityFailure ??
                TimeoutException('STUN transaction timed out'),
            registered: false,
          );
          return;
        }
        sent++;
        final multiplier = retryPolicy == StunRetryPolicy.pion
            ? sent
            : sent == attempts
            ? 16
            : 1 << (sent - 1);
        final retry = reliable ? end! : now.add(initialRto * multiplier);
        final deadline = end != null && end.isBefore(retry) ? end : retry;
        _agent.start(request.transactionId, deadline);
        registered = true;
        // Avoid a permanent 5 ms poll on idle ICE routes or open connections.
        if (_collector == null) {
          _ticker ??= Timer.periodic(_interval, (_) => collect());
        }
        _send(request.bytes, address, port);
      } catch (error, stack) {
        if (_transactions[id] == transaction) {
          _fail(id, error, stack: stack, registered: registered);
        }
      }
    }

    transaction.nextAttempt = transmit;
    transmit();
    return transaction.completer.future;
  }

  /// Returns true only for a matching, validated success or error response.
  /// On UDP, invalid replies never consume outstanding requests. On reliable
  /// transports, a matched authentication failure ends the transaction.
  bool receive(StunMessage message, InternetAddress address, int port) {
    if (_closed ||
        (message.messageClass != StunClass.success &&
            message.messageClass != StunClass.error)) {
      return false;
    }
    final id = base64.encode(message.transactionId);
    final tx = _transactions[id];
    if (tx == null ||
        tx.address != address ||
        tx.port != port ||
        tx.method != message.method ||
        message.unknownRequiredAttributes.isNotEmpty) {
      return false;
    }
    if ((tx.requireFingerprint || message.hasFingerprint) &&
        !message.checkFingerprint()) {
      return false;
    }
    final isError = message.messageClass == StunClass.error;
    if (isError != (message.errorCode != null)) return false;
    if (message.isBindingSuccess &&
        message.xorMappedAddress == null &&
        message.mappedAddress == null) {
      return false;
    }
    final key = tx.key;
    final hasSha1 = message.get(StunAttr.messageIntegrity) != null;
    final hasSha256 = message.get(StunAttr.messageIntegritySha256) != null;
    bool rejectIntegrity() {
      final error = tx.integrityFailure = StunIntegrityException();
      if (reliable) _fail(id, error);
      return false;
    }

    if (hasSha1 && hasSha256) return rejectIntegrity();
    if (key != null) {
      final challenge =
          tx.allowUnauthenticatedError &&
          tx.method != StunMethod.binding &&
          (message.errorCode == 401 || message.errorCode == 438) &&
          message.realm?.isNotEmpty == true &&
          message.nonce?.isNotEmpty == true &&
          !hasSha1 &&
          !hasSha256;
      if (!challenge &&
          !message.checkIntegrityKey(key, useSha256: tx.useSha256)) {
        return rejectIntegrity();
      }
    } else if (hasSha1 || hasSha256) {
      // No key is available to validate a signed response.
      return false;
    }
    tx.accepted = message;
    try {
      _agent.process(message);
    } catch (error, stack) {
      if (_transactions[id] == tx) _fail(id, error, stack: stack);
      return false;
    }
    return tx.completer.isCompleted;
  }

  _Transaction? _remove(String id) {
    final tx = _transactions.remove(id);
    if (_transactions.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
    }
    tx?.stop();
    return tx;
  }

  void _fail(
    String id,
    Object error, {
    StackTrace? stack,
    bool registered = true,
  }) {
    final tx = _remove(id);
    if (tx == null) return;
    if (registered) {
      try {
        _agent.stop(base64.decode(id), error: error);
      } on StateError {
        // An expiry batch may already have removed this ID from the agent.
      } catch (failure, trace) {
        tx.completer.completeError(failure, trace);
        return;
      }
    }
    tx.completer.completeError(error, stack);
  }

  void cancel(Uint8List transactionId) {
    _fail(
      base64.encode(transactionId),
      StateError('STUN transaction cancelled'),
    );
  }

  void close({Object? error}) {
    if (_closed) return;
    _closed = true;
    for (final id in _transactions.keys.toList()) {
      _fail(id, error ?? StateError('STUN client closed'), registered: false);
    }
    try {
      _collector?.close();
    } finally {
      _agent.close();
    }
  }
}

final class _Transaction {
  _Transaction({
    required this.address,
    required this.port,
    required this.method,
    required this.key,
    required this.useSha256,
    required this.requireFingerprint,
    required this.allowUnauthenticatedError,
  });

  final InternetAddress address;
  final int port;
  final int method;
  final Uint8List? key;
  final bool useSha256;
  final bool requireFingerprint;
  final bool allowUnauthenticatedError;
  StunIntegrityException? integrityFailure;
  final completer = Completer<StunMessage>();
  late void Function() nextAttempt;
  StunMessage? accepted;

  void stop() {
    final secret = key;
    secret?.fillRange(0, secret.length, 0);
  }
}
