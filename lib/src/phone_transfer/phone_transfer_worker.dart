import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:pam_punk_phone_transfer/pam_punk_phone_transfer.dart';

import 'phone_transfer_snapshot.dart';

// Release builds require an explicit HTTPS origin until the preview is over.
const _origin = String.fromEnvironment(
  'PAM_TRANSFER_ORIGIN',
  defaultValue: kReleaseMode ? '' : defaultOrigin,
);

Uri? _receiver() {
  try {
    final uri = parseOrigin(_origin);
    return uri.scheme == 'https' ? uri : null;
  } on FormatException {
    return null;
  }
}

final phoneTransferEnabled = _receiver() != null;

typedef PhoneTransferRunner = Future<PhoneTransferSnapshot> Function(
  String path,
  ValueChanged<PhoneTransferSnapshot> publish,
  Future<void> stop, {
  required bool relayOnly,
});

/// One worker owns the file and network resources for exactly one attempt.
Future<PhoneTransferSnapshot> runTransfer(
  String path,
  ValueChanged<PhoneTransferSnapshot> publish,
  Future<void> stop, {
  required bool relayOnly,
}) async {
  final receiver = _receiver();
  if (receiver == null) {
    return PhoneTransferSnapshot.error(TransferFailure.signaling);
  }
  final events = ReceivePort();
  Timer? deadline;
  var stopped = false;
  var exited = false;
  SendPort? control;
  PhoneTransferSnapshot? result;
  try {
    final worker = await Isolate.spawn(
      _send,
      (events.sendPort, path, receiver, relayOnly),
      debugName: 'Send to Phone',
      onError: events.sendPort,
      onExit: events.sendPort,
    );
    unawaited(
      stop.then((_) {
        if (exited) return;
        stopped = true;
        control?.send(null);
        // Bound app exit even if a socket or OS call never completes cleanup.
        deadline = Timer(const Duration(seconds: 5), () {
          worker.kill(priority: Isolate.immediate);
        });
      }),
    );
    await for (final event in events) {
      switch (event) {
        case SendPort():
          control = event;
          if (stopped) event.send(null);
        case PhoneTransferSnapshot():
          if (event.failure != null ||
              event.stage == PhoneTransferStage.received) {
            result = event;
          } else if (!stopped) {
            publish(event);
          }
        case null:
          // Only onExit confirms that it is safe to start the next attempt.
          if (result != null) return result;
          throw StateError('Phone transfer worker exited without a result.');
      }
    }
    throw StateError('Phone transfer worker unavailable.');
  } finally {
    exited = true;
    deadline?.cancel();
    events.close();
  }
}

Future<void> _send((SendPort, String, Uri, bool) request) async {
  final (events, path, receiver, relayOnly) = request;
  final control = ReceivePort();
  final stop = Completer<String>();
  control.listen((_) {
    if (!stop.isCompleted) stop.complete('Cancelled.');
  });
  events.send(control.sendPort);
  final progressClock = Stopwatch();
  var verifying = false;
  var size = 0;
  try {
    final receipt = await sendClip(
      path: path,
      origin: receiver,
      relayOnly: relayOnly,
      stop: stop.future,
      onInvitation: (url, lifetime) => events.send(
        PhoneTransferSnapshot(
          PhoneTransferStage.waitingForScan,
          invitation: url,
          secondsLeft: lifetime.inSeconds,
        ),
      ),
      onConnecting: () => events.send(
        const PhoneTransferSnapshot(PhoneTransferStage.connecting),
      ),
      onSending: (total) {
        size = total;
        progressClock.start();
        events.send(
          PhoneTransferSnapshot(PhoneTransferStage.sending, total: total),
        );
      },
      onProgress: (received, total) {
        if (progressClock.elapsedMilliseconds < 100) return;
        progressClock.reset();
        events.send(
          PhoneTransferSnapshot(
            PhoneTransferStage.sending,
            received: received,
            total: total,
          ),
        );
      },
      onVerifying: () {
        verifying = true;
        events.send(
          PhoneTransferSnapshot(
            PhoneTransferStage.verifying,
            received: size,
            total: size,
          ),
        );
      },
    );
    events.send(
      PhoneTransferSnapshot(
        PhoneTransferStage.received,
        received: receipt.bytes,
        total: receipt.bytes,
        sha256: receipt.sha256,
      ),
    );
  } on TransferException catch (error) {
    events.send(PhoneTransferSnapshot.error(error.failure));
  } catch (_) {
    events.send(
      PhoneTransferSnapshot.error(
        verifying ? TransferFailure.unconfirmed : TransferFailure.interrupted,
      ),
    );
  } finally {
    control.close();
  }
}
