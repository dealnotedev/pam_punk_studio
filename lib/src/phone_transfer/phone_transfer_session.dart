import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'phone_transfer_snapshot.dart';
import 'phone_transfer_worker.dart';

export 'phone_transfer_snapshot.dart';
export 'phone_transfer_worker.dart' show phoneTransferEnabled;

/// Owns retries of one finished export. Only the current attempt may publish.
class PhoneTransferSession extends ValueNotifier<PhoneTransferSnapshot> {
  PhoneTransferSession(this._output, {this._runner = runTransfer})
    : super(const PhoneTransferSnapshot(PhoneTransferStage.preparing));

  final File _output;
  final PhoneTransferRunner _runner;
  Completer<void>? _attempt;
  Future<void>? _running;
  Timer? _countdown;
  bool _disposed = false;

  Future<void> start() => _running ?? retry();

  Future<void> retry() {
    if (_disposed) return Future.value();
    _stop();
    final attempt = _attempt = Completer<void>();
    // The previous worker must release the file and sockets before reopening.
    final next = _running = _run(
      attempt,
      _running,
      relayOnly: value.failure == TransferFailure.directInterrupted,
    );
    value = const PhoneTransferSnapshot(PhoneTransferStage.preparing);
    return next;
  }

  Future<void> _run(
    Completer<void> attempt,
    Future<void>? previous, {
    required bool relayOnly,
  }) async {
    await previous;
    if (attempt.isCompleted) return;
    PhoneTransferSnapshot result;
    try {
      result = await _runner(
        _output.path,
        (update) {
          if (!attempt.isCompleted) _publish(update);
        },
        attempt.future,
        relayOnly: relayOnly,
      );
    } catch (_) {
      // Never forward isolate errors, paths or remote data to the UI.
      result = PhoneTransferSnapshot.error(
        value.stage == PhoneTransferStage.verifying
            ? TransferFailure.unconfirmed
            : TransferFailure.interrupted,
      );
    }
    if (attempt.isCompleted) return;
    _stop();
    value = result;
  }

  void _publish(PhoneTransferSnapshot update) {
    _countdown?.cancel();
    if (update.stage == PhoneTransferStage.waitingForScan) {
      _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
        final left = update.secondsLeft - timer.tick;
        if (left <= 0) {
          _stop();
          value = PhoneTransferSnapshot.error(TransferFailure.expired);
          return;
        }
        value = PhoneTransferSnapshot(
          PhoneTransferStage.waitingForScan,
          invitation: update.invitation,
          secondsLeft: left,
        );
      });
    }
    value = update;
  }

  void _stop() {
    _countdown?.cancel();
    _countdown = null;
    _attempt?.complete();
    _attempt = null;
  }

  Future<void> cancel() {
    if (_attempt != null) {
      _stop();
      value = PhoneTransferSnapshot.error(TransferFailure.cancelled);
    }
    return _running ?? Future.value();
  }

  @override
  void dispose() {
    _disposed = true;
    _stop();
    super.dispose();
  }
}
