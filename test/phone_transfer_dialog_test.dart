import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/phone_transfer/phone_transfer_dialog.dart';
import 'package:pam_punk_studio/src/phone_transfer/phone_transfer_session.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';
import 'package:qr/qr.dart';

void main() {
  testWidgets('Escape returns to the preview without starting another send', (
    tester,
  ) async {
    final session = await _open(tester);
    expect(find.text('Send to Phone'), findsNothing);
    expect(find.text('Scan with your phone'), findsOneWidget);
    expect(find.byType(PunkProgressBar), findsNothing);
    expect(session.starts, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Preview'), findsOneWidget);
    expect(find.byType(Dialog), findsNothing);
    expect(session.retries, 0);
  });

  testWidgets('the cross is the only close control after delivery', (
    tester,
  ) async {
    final session = await _open(tester);
    expect(find.text('Cancel'), findsOneWidget);
    session.value = const PhoneTransferSnapshot(PhoneTransferStage.received);
    await tester.pumpAndSettle();
    expect(find.text('Send to Phone'), findsNothing);
    expect(find.text('Cancel'), findsNothing);
    expect(find.text('Close'), findsNothing);
    expect(find.text('Send again'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.text('Preview'), findsOneWidget);
    expect(session.retries, 0);
  });

  for (final theme in [Themes.dark, Themes.light]) {
    testWidgets('the QR stays centered during countdown in ${theme.brightness}', (
      tester,
    ) async {
      final session = await _open(tester, theme: theme);
      const url =
          'https://dealnote.dev/receive/#AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA';
      final qr = find.bySemanticsLabel(
        'One-time QR code for receiving this video',
      );
      Rect? initialBounds;
      for (final seconds in [60, 59]) {
        session.value = PhoneTransferSnapshot(
          PhoneTransferStage.waitingForScan,
          invitation: url,
          secondsLeft: seconds,
        );
        await tester.pumpAndSettle();
        final bounds = tester.getRect(qr);
        initialBounds ??= bounds;
        expect(bounds, initialBounds);
        expect(bounds.center.dx, tester.getCenter(find.byType(Dialog)).dx);
        expect(
          find.text(
            seconds == 60 ? 'Code expires in 1:00' : 'Code expires in 0:59',
          ),
          findsOneWidget,
        );
      }
      await _expectRenderedQr(tester, qr, url);
      expect(find.text('Send to Phone'), findsNothing);
      expect(find.text('Scan with your phone'), findsOneWidget);
      expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
      await tester.ensureVisible(find.text('Cancel'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(session.retries, 0);
    });
  }

  testWidgets('a private QR expires and retry requests a fresh invitation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.25;
    tester.view.physicalSize = const Size(450, 625);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final session = await _open(tester, textScale: 1.8);
    const url = 'https://dealnote.dev/receive/#test-private-fragment';
    session.value = const PhoneTransferSnapshot(
      PhoneTransferStage.waitingForScan,
      invitation: url,
      secondsLeft: 61,
    );
    await tester.pump();
    final qr = find.bySemanticsLabel(
      'One-time QR code for receiving this video',
    );
    expect(qr, findsOneWidget);
    expect(find.textContaining('Receive clip'), findsOneWidget);
    expect(find.textContaining('Keep the code private'), findsOneWidget);
    expect(find.text('Code expires in 1:01'), findsOneWidget);
    expect(find.textContaining('test-private-fragment'), findsNothing);
    expect(
      find.bySemanticsLabel(RegExp('test-private-fragment')),
      findsNothing,
    );
    // The code should already be readable without manually scrolling to it.
    await tester.pumpAndSettle();
    await _expectRenderedQr(tester, qr, url);

    session.value = PhoneTransferSnapshot.error(TransferFailure.expired);
    await tester.pumpAndSettle();
    expect(qr, findsNothing);
    expect(find.text('QR code expired'), findsOneWidget);
    await tester.ensureVisible(find.text('Try again'));
    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(session.retries, 1);
    expect(find.text('Scan with your phone'), findsOneWidget);
  });

  testWidgets('only a receipt confirms delivery and enables Send again', (
    tester,
  ) async {
    final session = await _open(tester);
    session.value = const PhoneTransferSnapshot(PhoneTransferStage.connecting);
    await tester.pumpAndSettle();
    expect(find.text('Connecting to your phone…'), findsOneWidget);
    expect(find.text('Send to Phone'), findsNothing);
    expect(find.byType(PunkProgressBar), findsNothing);
    session.value = const PhoneTransferSnapshot(
      PhoneTransferStage.sending,
      received: 16,
      total: 64,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('25%'), findsOneWidget);
    expect(
      tester.widget<PunkProgressBar>(find.byType(PunkProgressBar)).value,
      0.25,
    );
    session.value = const PhoneTransferSnapshot(
      PhoneTransferStage.verifying,
      received: 64,
      total: 64,
    );
    await tester.pumpAndSettle();
    expect(find.text('Verifying video…'), findsOneWidget);
    expect(find.text('Keep the page open on your phone.'), findsOneWidget);
    expect(find.byType(PunkProgressBar), findsNothing);
    expect(find.text('Received on phone'), findsNothing);
    expect(find.text('Send again'), findsNothing);
    session.value = const PhoneTransferSnapshot(
      PhoneTransferStage.received,
      received: 64,
      total: 64,
    );
    await tester.pumpAndSettle();
    expect(find.text('Received on phone'), findsOneWidget);
    expect(find.textContaining('Share or Download'), findsOneWidget);
    expect(find.textContaining('iPhone'), findsNothing);
    await tester.tap(find.text('Send again'));
    await tester.pumpAndSettle();
    expect(session.retries, 1);
    expect(find.text('Scan with your phone'), findsOneWidget);
  });

  testWidgets('the bar stays in place until receipt, even at 100%', (
    tester,
  ) async {
    final session = await _open(tester, theme: Themes.dark);
    final bar = find.byType(PunkProgressBar);
    Rect? initialBar;
    for (final received in [0, 9, 10, 99, 100]) {
      session.value = PhoneTransferSnapshot(
        PhoneTransferStage.sending,
        received: received,
        total: 100,
      );
      await tester.pumpAndSettle();
      initialBar ??= tester.getRect(bar);
      expect(tester.getRect(bar), initialBar);
      expect(tester.widget<PunkProgressBar>(bar).value, received / 100);
      expect(find.text('Sending video'), findsOneWidget);
      expect(find.text('$received%'), findsOneWidget);
      expect(find.text('Send again'), findsNothing);
      expect(find.text('Received on phone'), findsNothing);
    }
    await tester.tap(find.byKey(const ValueKey('cancelTransfer')));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(session.retries, 0);
  });

  testWidgets(
    'a long relay hint stays readable and retryable with large text',
    (tester) async {
      tester.view.devicePixelRatio = 1.5;
      tester.view.physicalSize = const Size(480, 540);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final session = await _open(tester, theme: Themes.light, textScale: 1.8);
      session.value = PhoneTransferSnapshot.error(
        TransferFailure.directInterrupted,
      );
      await tester.pumpAndSettle();
      expect(find.text('Transfer failed'), findsOneWidget);
      expect(find.textContaining('send through a relay'), findsOneWidget);
      expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
      final retry = find.text('Try again');
      await tester.ensureVisible(retry);
      await tester.pumpAndSettle();
      await tester.tap(retry);
      await tester.pumpAndSettle();
      expect(session.retries, 1);
      expect(find.text('Scan with your phone'), findsOneWidget);
      expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('confirmation fits a narrow window with large text', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.5;
    tester.view.physicalSize = const Size(480, 540);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final session = await _open(tester, textScale: 1.8);
    session.value = const PhoneTransferSnapshot(PhoneTransferStage.received);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Close').hitTestable(), findsOneWidget);
    final sendAgain = find.text('Send again');
    await tester.ensureVisible(sendAgain);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(sendAgain);
    await tester.pumpAndSettle();
    expect(session.retries, 1);
    expect(find.text('Scan with your phone'), findsOneWidget);
    expect(find.text('Received on phone'), findsNothing);
  });

  testWidgets(
    'errors distinguish file, pairing, network and receipt problems',
    (tester) async {
      final session = await _open(tester);
      const cases = {
        TransferFailure.fileMissing: 'can’t open the exported video',
        TransferFailure.fileChanged: 'file changed',
        TransferFailure.tooLarge: '48 MiB',
        TransferFailure.signaling: 'pairing service',
        TransferFailure.handshake: 'couldn’t pair with your phone',
        TransferFailure.directBlocked: 'connect directly',
        TransferFailure.directInterrupted: 'send through a relay',
        TransferFailure.relayFailed: 'relay server',
        TransferFailure.interrupted: 'connection was lost',
        TransferFailure.integrity: 'didn’t match the original',
        TransferFailure.cancelled: 'Transfer canceled',
        TransferFailure.unconfirmed: 'Could not confirm receipt',
      };
      for (final entry in cases.entries) {
        session.value = PhoneTransferSnapshot.error(entry.key);
        await tester.pumpAndSettle();
        expect(find.textContaining(entry.value), findsOneWidget);
        expect(find.text('Send to Phone'), findsNothing);
        expect(find.text('Received on phone'), findsNothing);
        expect(find.text('Send again'), findsNothing);
        expect(find.text('Close'), findsNothing);
        expect(find.byTooltip('Close'), findsOneWidget);
        if (entry.key == TransferFailure.tooLarge ||
            entry.key == TransferFailure.fileChanged) {
          expect(find.byType(CustomButton), findsNothing);
        } else {
          expect(find.text('Try again'), findsOneWidget);
        }
      }
      expect(find.textContaining('before sending it again'), findsOneWidget);
      expect(session.retries, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
    },
  );
}

// Read the displayed pixels, including the four clear modules on each edge.
Future<void> _expectRenderedQr(
  WidgetTester tester,
  Finder qr,
  String url,
) async {
  final matrix = QrImage(
    QrCode.fromData(data: url, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  final bounds = tester.getRect(qr);
  final ratio = tester.view.devicePixelRatio;
  final side = matrix.moduleCount + 8;
  final module = bounds.width * ratio / side;
  expect(bounds.width, closeTo(bounds.height, 0.0001));
  expect(module, closeTo(module.round(), 0.0001));
  final scene = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('scene')),
  );
  final pixels = await tester.runAsync(() async {
    final image = await scene.toImage(pixelRatio: ratio);
    try {
      return await image.toByteData();
    } finally {
      image.dispose();
    }
  });
  final stride = tester.view.physicalSize.width.round();
  for (var row = 0; row < side; row++) {
    for (var col = 0; col < side; col++) {
      final dark =
          row >= 4 &&
          row < side - 4 &&
          col >= 4 &&
          col < side - 4 &&
          matrix.isDark(row - 4, col - 4);
      final x = (bounds.left * ratio + (col + 0.5) * module).floor();
      final y = (bounds.top * ratio + (row + 0.5) * module).floor();
      expect(
        pixels!.getUint32(4 * (y * stride + x)),
        dark ? 0x000000ff : 0xffffffff,
        reason: 'QR module at row $row, column $col',
      );
    }
  }
}

Future<_Session> _open(
  WidgetTester tester, {
  double textScale = 1,
  ThemeData? theme,
}) async {
  final session = _Session();
  addTearDown(session.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          disableAnimations: true,
          textScaler: TextScaler.linear(textScale),
        ),
        child: RepaintBoundary(key: const Key('scene'), child: child!),
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPhoneTransferDialog(context, session),
            child: const Text('Preview'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Preview'));
  await tester.pumpAndSettle();
  return session;
}

class _Session extends ValueNotifier<PhoneTransferSnapshot>
    implements PhoneTransferSession {
  _Session() : super(const PhoneTransferSnapshot(PhoneTransferStage.preparing));

  int starts = 0;
  int retries = 0;

  @override
  Future<void> start() async {
    starts++;
    _invite();
  }

  void _invite() {
    value = PhoneTransferSnapshot(
      PhoneTransferStage.waitingForScan,
      invitation: 'https://example.invalid/receive/#invitation-$retries',
      secondsLeft: 120,
    );
  }

  @override
  Future<void> retry() async {
    retries++;
    _invite();
  }

  @override
  Future<void> cancel() async {}
}
