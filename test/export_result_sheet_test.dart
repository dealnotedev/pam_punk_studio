import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/desktop_header.dart';
import 'package:pam_punk_studio/src/export_result_sheet.dart';
import 'package:pam_punk_studio/src/video_engine.dart';

void main() {
  testWidgets('export blocks the workspace and leaves window controls active', (
    tester,
  ) async {
    const channel = MethodChannel('window_manager');
    final messenger = tester.binding.defaultBinaryMessenger;
    final windowCalls = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      windowCalls.add(call.method);
      return switch (call.method) {
        'isMaximized' || 'isFullScreen' => false,
        _ => null,
      };
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));

    tester.view.physicalSize = const Size(480, 420);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final task = Completer<EncodeTask>();
    late ValueChanged<EncodeProgress> reportProgress;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            disableAnimations: true,
            textScaler: const TextScaler.linear(2),
          ),
          child: DesktopFrame(customFrame: true, child: child!),
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showExportSheet(
                context,
                sourceName: 'clip.mp4',
                codec: VideoCodec.avc,
                startEncoding: (onProgress) {
                  reportProgress = onProgress;
                  return task.future;
                },
              ),
              child: const Text('Open export'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open export'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.textContaining('H.264 · MP4'), findsOneWidget);
    expect(find.text('Starting FFmpeg…'), findsOneWidget);
    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.byTooltip('clip.mp4'), findsNothing);
    final header = find.byType(DesktopHeader);
    final barrier = find.byWidgetPredicate(
      (widget) => widget is ModalBarrier && (widget.color?.a ?? 0) > 0,
    );
    expect(tester.getTopLeft(barrier).dy, tester.getBottomLeft(header).dy);
    expect(find.text('Open export').hitTestable(), findsNothing);

    final maximize = find.byTooltip('Maximize');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(maximize));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pumpAndSettle();
    expect(find.text('Maximize'), findsOneWidget);
    await mouse.removePointer();

    await tester.drag(find.text('PAM PUNK STUDIO'), const Offset(35, 0));
    await tester.tap(find.byTooltip('Minimize'));
    await tester.tap(maximize);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(
      windowCalls,
      containsAllInOrder(['startDragging', 'minimize', 'maximize', 'close']),
    );
    expect(find.byType(Dialog), findsOneWidget);

    reportProgress(
      const EncodeProgress(attempt: 2, pass: 2, fraction: 0.5, speed: '1.6x'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pass 2 of 2 · Retry 1 · 1.6x'), findsOneWidget);
    final progress = find.bySemanticsLabel('Conversion progress');
    expect(tester.getSemantics(progress).getSemanticsData().value, '~94%');
    expect(tester.takeException(), isNull);

    expect(find.text('Cancel'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Stopping FFmpeg…'), findsOneWidget);
    reportProgress(const EncodeProgress(attempt: 2, pass: 2, fraction: 1));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(progress).getSemanticsData().value, '~94%');

    task.completeError(const EncodeCancelled());
    await tester.pumpAndSettle();
    expect(find.text('Encoding video'), findsNothing);
  });
}
