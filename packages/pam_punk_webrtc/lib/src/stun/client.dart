// Portions ported from pion/stun v4.0.1.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

/// Transactions on an application-owned socket. Call [receive] for each
/// inbound STUN response. Requests, indications and non-STUN traffic remain
/// available to other users of the socket. [close] never closes that socket.
final class StunClient {
  StunClient({required this._send, this.reliable = false});

  final StunSender _send;
  final bool reliable;
  final _transactions = <String, _Transaction>{};
  bool _closed = false;

  int get pending => _transactions.length;
  bool get isClosed => _closed;
  bool isPending(Uint8List id) => _transactions.containsKey(base64.encode(id));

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

    void expire() {
      _fail(
        id,
        transaction.integrityFailure ??
            TimeoutException('STUN transaction timed out'),
      );
    }

    var sent = 0;
    void transmit() {
      try {
        _send(request.bytes, address, port);
      } catch (error, stack) {
        if (_transactions[id] == transaction) _fail(id, error, stack);
        return;
      }
      // The injected transport can complete or cancel a request synchronously.
      if (_transactions[id] != transaction) return;
      sent++;
      if (reliable) {
        transaction.retry = Timer(
          timeout ?? const Duration(seconds: 39, milliseconds: 500),
          expire,
        );
        return;
      }
      final last = sent == attempts;
      transaction.retry = Timer(
        initialRto *
            (retryPolicy == StunRetryPolicy.pion
                ? sent
                : last
                ? 16
                : 1 << (sent - 1)),
        last ? expire : transmit,
      );
    }

    if (timeout != null && !reliable) {
      transaction.deadline = Timer(timeout, expire);
    }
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
    _transactions.remove(id);
    tx.stop();
    tx.completer.complete(message);
    return true;
  }

  void _fail(String id, Object error, [StackTrace? stack]) {
    final tx = _transactions.remove(id);
    if (tx == null) return;
    tx.stop();
    tx.completer.completeError(error, stack);
  }

  void cancel(Uint8List transactionId) {
    _fail(
      base64.encode(transactionId),
      StateError('STUN transaction cancelled'),
    );
  }

  void close({Object? error}) {
    _closed = true;
    for (final id in _transactions.keys.toList()) {
      _fail(id, error ?? StateError('STUN client closed'));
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
  Timer? retry;
  Timer? deadline;

  void stop() {
    retry?.cancel();
    deadline?.cancel();
    final secret = key;
    secret?.fillRange(0, secret.length, 0);
  }
}
