import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/phone_transfer/phone_transfer_session.dart';

const _waiting = PhoneTransferSnapshot(
  PhoneTransferStage.waitingForScan,
  invitation: 'https://example.com/receive/#test',
  secondsLeft: 2,
);
const _received = PhoneTransferSnapshot(
  PhoneTransferStage.received,
  received: 42,
  total: 42,
);

void main() {
  test('Studio only enables transfers for a configured HTTPS origin', () {
    const origin = String.fromEnvironment(
      'PAM_TRANSFER_ORIGIN',
      defaultValue: 'https://dealnote.dev',
    );
    expect(phoneTransferEnabled, origin.startsWith('https://'));
  });

  test('one explicit attempt publishes only acknowledged progress', () async {
    final file = File('clip.mp4');
    var calls = 0;
    final done = Completer<PhoneTransferSnapshot>();
    final session = PhoneTransferSession(
      file,
      runner: (path, publish, stop, {required relayOnly}) async {
        expect(path, file.path);
        calls++;
        publish(_waiting);
        publish(const PhoneTransferSnapshot(PhoneTransferStage.connecting));
        publish(
          const PhoneTransferSnapshot(
            PhoneTransferStage.sending,
            received: 21,
            total: 42,
          ),
        );
        publish(
          const PhoneTransferSnapshot(
            PhoneTransferStage.verifying,
            received: 42,
            total: 42,
          ),
        );
        return done.future;
      },
    );
    addTearDown(session.dispose);
    final updates = <PhoneTransferSnapshot>[];
    session.addListener(() => updates.add(session.value));
    expect(calls, 0);
    final sending = session.start();
    expect(session.start(), same(sending));
    await Future<void>.delayed(Duration.zero);
    expect(calls, 1);
    expect(session.value.stage, PhoneTransferStage.verifying);
    expect(updates.map((s) => s.stage), [
      PhoneTransferStage.waitingForScan,
      PhoneTransferStage.connecting,
      PhoneTransferStage.sending,
      PhoneTransferStage.verifying,
    ]);
    expect(updates[2].received, 21);
    expect(updates.skip(1).every((s) => s.invitation == null), isTrue);
    done.complete(_received);
    await sending;
    await session.cancel();
    expect(session.value, same(_received));
  });

  testWidgets('expiry removes the QR and prevents late success', (
    tester,
  ) async {
    final session = PhoneTransferSession(
      File('clip.mp4'),
      runner: (_, publish, stop, {required relayOnly}) async {
        publish(_waiting);
        await stop;
        return _received;
      },
    );
    addTearDown(session.dispose);
    final sending = session.start();
    await tester.pump();
    expect(session.value.secondsLeft, 2);
    await tester.pump(const Duration(seconds: 1));
    expect(session.value.secondsLeft, 1);
    await tester.pump(const Duration(seconds: 1));
    await sending;
    expect(session.value.stage, PhoneTransferStage.expired);
    expect(session.value.invitation, isNull);
  });

  test(
    'only a retry after an interrupted direct transfer requires TURN',
    () async {
      final modes = <bool>[];
      final session = PhoneTransferSession(
        File('clip.mp4'),
        runner: (_, _, _, {required relayOnly}) async {
          modes.add(relayOnly);
          return switch (modes.length) {
            1 => PhoneTransferSnapshot.error(TransferFailure.directInterrupted),
            3 => PhoneTransferSnapshot.error(TransferFailure.unconfirmed),
            _ => _received,
          };
        },
      );
      addTearDown(session.dispose);
      await session.start();
      expect(modes, [false]);
      await session.retry();
      expect(session.value.stage, PhoneTransferStage.received);
      await session.retry();
      expect(session.value.stage, PhoneTransferStage.unconfirmed);
      await session.retry();
      expect(modes, [false, true, false, false]);
    },
  );

  test('retry waits for cleanup and ignores stale events', () async {
    var calls = 0;
    final cleanup = Completer<void>();
    final stopping = Completer<void>();
    late void Function(PhoneTransferSnapshot) previous;
    final session = PhoneTransferSession(
      File('clip.mp4'),
      runner: (_, publish, stop, {required relayOnly}) async {
        calls++;
        if (calls == 1) {
          previous = publish;
          publish(_waiting);
          await stop;
          stopping.complete();
          await cleanup.future;
          return _received;
        }
        publish(const PhoneTransferSnapshot(PhoneTransferStage.connecting));
        previous(_waiting);
        return PhoneTransferSnapshot.error(TransferFailure.unconfirmed);
      },
    );
    addTearDown(session.dispose);
    final stages = <PhoneTransferStage>[];
    session.addListener(() => stages.add(session.value.stage));
    final sending = session.start();
    await Future<void>.delayed(Duration.zero);
    final retry = session.retry();
    await stopping.future;
    expect(calls, 1);
    expect(session.value.invitation, isNull);
    cleanup.complete();
    await Future.wait([sending, retry]);
    expect(calls, 2);
    expect(stages, [
      PhoneTransferStage.waitingForScan,
      PhoneTransferStage.preparing,
      PhoneTransferStage.connecting,
      PhoneTransferStage.unconfirmed,
    ]);
  });

  test('cancel before worker startup never opens the file', () async {
    var calls = 0;
    final session = PhoneTransferSession(
      File('clip.mp4'),
      runner: (_, _, _, {required relayOnly}) async {
        calls++;
        return _received;
      },
    );
    addTearDown(session.dispose);
    unawaited(session.start());
    await session.cancel();
    expect(calls, 0);
    expect(session.value.stage, PhoneTransferStage.cancelled);
  });

  for (final stage in PhoneTransferStage.values.where(
    (s) => PhoneTransferSnapshot(s).active,
  )) {
    test('dispose stops ${stage.name} and ignores late replies', () async {
      final started = Completer<void>();
      final session = PhoneTransferSession(
        File('clip.mp4'),
        runner: (_, publish, stop, {required relayOnly}) async {
          publish(
            stage == PhoneTransferStage.waitingForScan
                ? _waiting
                : PhoneTransferSnapshot(stage),
          );
          started.complete();
          await stop;
          publish(_waiting);
          return _received;
        },
      );
      final sending = session.start();
      await started.future;
      session.dispose();
      await sending;
      expect(session.value.stage, stage);
    });
  }

  test('worker rejects missing and oversized exports before pairing', () async {
    if (!phoneTransferEnabled) return;
    final folder = await Directory.systemTemp.createTemp('studio-transfer-');
    addTearDown(() => folder.delete(recursive: true));
    final file = File('${folder.path}/clip.mp4');
    final session = PhoneTransferSession(file);
    addTearDown(session.dispose);
    final stages = <PhoneTransferStage>[];
    session.addListener(() => stages.add(session.value.stage));
    await session.start();
    expect(session.value.failure, TransferFailure.fileMissing);
    final handle = await file.open(mode: FileMode.write);
    await handle.truncate((48 << 20) + 1);
    await handle.close();
    await session.retry();
    expect(session.value.failure, TransferFailure.tooLarge);
    expect(stages, [
      PhoneTransferStage.failed,
      PhoneTransferStage.preparing,
      PhoneTransferStage.failed,
    ]);
    expect(await file.length(), (48 << 20) + 1);
  });
}
