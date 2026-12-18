import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/phone_transfer/phone_transfer_session.dart';
import 'package:pam_punk_studio/src/phone_transfer/phone_transfer_worker.dart'
    show runTransfer;

// Run from the repository root after creating the HEVC fixture with
// tools/phone_transfer/studio_export.dart and installing the browser test dependencies.
// flutter test --no-pub --dart-define=PAM_STUDIO_PHONE_TEST=true tools/phone_transfer/studio_session_test.dart
void main() {
  const enabled = bool.fromEnvironment('PAM_STUDIO_PHONE_TEST');
  const fixture = String.fromEnvironment(
    'PAM_STUDIO_PHONE_FIXTURE',
    defaultValue: 'build/phone-transfer/studio-demo-hevc.mp4',
  );
  test(
    'cancel closes the worker while a production invitation is visible',
    () async {
      final output = File(fixture);
      final session = PhoneTransferSession(output);
      addTearDown(session.dispose);
      final visible = Completer<void>();
      session.addListener(() {
        if (!visible.isCompleted && session.value.invitation != null) {
          visible.complete();
        }
      });
      final sending = session.start();
      await Future.any([visible.future, sending]);
      expect(session.value.stage, PhoneTransferStage.waitingForScan);
      final clock = Stopwatch()..start();
      await session.cancel().timeout(const Duration(seconds: 8));
      await sending;
      expect(
        clock.elapsedMilliseconds,
        lessThan(5000),
        reason: 'Cancelling a QR should not need the forced worker shutdown.',
      );
      expect(session.value.stage, PhoneTransferStage.cancelled);
      expect(session.value.invitation == null, isTrue);
      expect(await output.exists(), isTrue);
    },
    skip: !enabled,
  );

  test(
    'Studio sends a local export and retries via production TURN after a simulated direct interruption',
    () async {
      final output = File(fixture);
      expect(
        await output.exists(),
        isTrue,
        reason: 'Build the HEVC demo first.',
      );
      final original = await output.stat();
      final hash = (await sha256.bind(output.openRead()).single).toString();
      var interrupt = false;
      final modes = <bool>[];
      final session = PhoneTransferSession(
        output,
        runner: (path, publish, stop, {required relayOnly}) async {
          modes.add(relayOnly);
          if (interrupt) {
            return PhoneTransferSnapshot.error(
              TransferFailure.directInterrupted,
            );
          }
          return runTransfer(path, publish, stop, relayOnly: relayOnly);
        },
      );
      addTearDown(() async {
        await session.cancel();
        session.dispose();
      });
      final invitations = <Digest>{};
      for (final send in [session.start, session.retry]) {
        if (invitations.isNotEmpty) {
          interrupt = true;
          await session.retry();
          interrupt = false;
          expect(session.value.failure, TransferFailure.directInterrupted);
        }
        final receiver = await Process.start('node', [
          'tools/phone_transfer/browser-test.mjs',
          '--origin',
          'https://dealnote.dev',
          '--studio',
        ]);
        unawaited(receiver.stdout.drain<void>());
        unawaited(receiver.stderr.drain<void>());
        final stages = <PhoneTransferStage>[];
        void observe() {
          final snapshot = session.value;
          if (stages.lastOrNull == snapshot.stage) return;
          stages.add(snapshot.stage);
          if (snapshot.stage == PhoneTransferStage.waitingForScan) {
            final invitation = snapshot.invitation!;
            invitations.add(sha256.convert(invitation.codeUnits));
            receiver.stdin.writeln(invitation);
          }
        }

        session.addListener(observe);
        try {
          await Future.any([
            send(),
            receiver.exitCode.then(
              (_) => throw StateError('Chrome exited before receipt.'),
            ),
          ]).timeout(const Duration(seconds: 90));
          final receipt = session.value;
          expect(
            receipt.stage,
            PhoneTransferStage.received,
            reason: receipt.failure?.name,
          );
          expect(
            stages,
            containsAllInOrder([
              PhoneTransferStage.waitingForScan,
              PhoneTransferStage.connecting,
              PhoneTransferStage.sending,
              PhoneTransferStage.verifying,
              PhoneTransferStage.received,
            ]),
          );
          expect(receipt.invitation == null, isTrue);
          expect(receipt.received, original.size);
          expect(receipt.total, original.size);
          expect(receipt.sha256, hash);
          // Check the suggested name and bytes after the sender disconnects.
          receiver.stdin.encoding = utf8;
          receiver.stdin.writeln(
            jsonEncode({
              'sha256': hash,
              'fileName': output.uri.pathSegments.last,
            }),
          );
          await receiver.stdin.flush();
        } finally {
          session.removeListener(observe);
          await receiver.stdin.close();
          await receiver.exitCode.timeout(
            const Duration(seconds: 40),
            onTimeout: () {
              receiver.kill();
              return receiver.exitCode;
            },
          );
        }
        expect(
          await receiver.exitCode,
          0,
          reason: 'Chrome download verification failed.',
        );
        expect(await output.lastModified(), original.modified);
        expect((await sha256.bind(output.openRead()).single).toString(), hash);
      }
      expect(modes, [false, false, true]);
      expect(
        invitations.length,
        2,
        reason: 'Retry must issue a fresh invitation.',
      );
    },
    skip: !enabled,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
