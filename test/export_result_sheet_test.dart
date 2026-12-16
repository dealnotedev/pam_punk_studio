import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_plan_summary.dart';
import 'package:pam_punk_studio/src/export/export_preview.dart';
import 'package:pam_punk_studio/src/export/export_result_sheet.dart';
import 'package:pam_punk_studio/src/export/export_session.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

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
    final task = _TestEncodeTask();
    const initialPlan = ExportPlan(
      width: 1920,
      height: 1080,
      frameRate: 59.94,
      videoBitRate: 5200000,
      audioBitRate: 128000,
      crf: 20,
    );
    const retryPlan = ExportPlan(
      width: 1920,
      height: 1080,
      frameRate: 59.94,
      videoBitRate: 3400000,
      audioBitRate: 128000,
    );
    late ValueChanged<EncodeProgress> reportProgress;
    final session = ExportSession(
      sourceName: 'clip.mp4',
      plan: initialPlan,
      startEncoding: (onProgress) {
        reportProgress = onProgress;
        return task;
      },
    );
    var disposed = false;
    addTearDown(() {
      if (!disposed) session.dispose();
    });
    bool? cancelled;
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
              onPressed: () async {
                final dialog = showExportSheet(context, session: session);
                unawaited(session.start());
                try {
                  cancelled = await dialog;
                } finally {
                  await session.cancel();
                  session.dispose();
                  disposed = true;
                }
              },
              child: const Text('Open export'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open export'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(find.textContaining('H.265 · MP4'), findsOneWidget);
    expect(find.textContaining('1920 × 1080'), findsOneWidget);
    expect(find.textContaining('59.94'), findsOneWidget);
    expect(find.textContaining('CRF 20'), findsOneWidget);
    expect(find.text('Preparing the clip…'), findsOneWidget);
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

    final title = find.text('PAM PUNK');
    const dragOffset = Offset(35, 0);
    await tester.dragFrom(tester.getCenter(title), dragOffset);
    await tester.drag(header, dragOffset);
    await tester.tap(find.byTooltip('Minimize'));
    await tester.tap(maximize);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(
      windowCalls,
      containsAllInOrder([
        'startDragging',
        'startDragging',
        'minimize',
        'maximize',
        'close',
      ]),
    );
    expect(find.byType(Dialog), findsOneWidget);

    reportProgress(
      const EncodeProgress(
        attempt: 1,
        pass: 1,
        passCount: 1,
        fraction: 0.4,
        plan: initialPlan,
        speed: '1.6x',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('1.6x'), findsOneWidget);
    expect(find.textContaining('Pass 1 of 2'), findsNothing);

    const retry = EncodeProgress(
      attempt: 2,
      pass: 2,
      fraction: 0.5,
      plan: retryPlan,
      speed: '1.6x',
    );
    reportProgress(retry);
    await tester.pumpAndSettle();
    expect(find.text('Pass 2 of 2 · Retry 1 · 1.6x'), findsOneWidget);
    expect(find.textContaining('CRF 20'), findsNothing);
    expect(find.textContaining('3.4'), findsOneWidget);
    final progress = find.bySemanticsLabel('Conversion progress');
    final percentage = '~${(retry.overallFraction * 100).floor()}%';
    expect(tester.getSemantics(progress).getSemanticsData().value, percentage);
    expect(tester.takeException(), isNull);

    expect(find.text('Cancel'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Stopping FFmpeg…'), findsOneWidget);
    expect(task.cancelCount, 1);
    expect(cancelled, isNull);
    reportProgress(const EncodeProgress(attempt: 2, pass: 2, fraction: 1));
    await tester.pumpAndSettle();
    expect(tester.getSemantics(progress).getSemanticsData().value, percentage);

    task.completion.completeError(const EncodeCancelled());
    await tester.pumpAndSettle();
    expect(find.text('Encoding video'), findsNothing);
    expect(cancelled, isTrue);
    expect(disposed, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a storage failure explains the fix before showing diagnostics', (
    tester,
  ) async {
    final task = _TestEncodeTask();
    final session = ExportSession(
      sourceName: 'match.mp4',
      plan: const ExportPlan(
        width: 1920,
        height: 1080,
        frameRate: 60,
        videoBitRate: 5200000,
        audioBitRate: 128000,
      ),
      startEncoding: (_) => task,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: const Scaffold(),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    final dialog = showExportSheet(context, session: session);
    final encoding = session.start();
    await tester.pump();
    final code = Platform.isWindows ? 112 : 28;
    task.completion.completeError(
      FileSystemException(
        'Write failed',
        'layer-1.pngs',
        OSError('Disk full', code),
      ),
    );
    await encoding;
    await tester.pumpAndSettle();
    expect(find.text('match.mp4'), findsOneWidget);
    expect(
      find.textContaining('Free space on the export drive'),
      findsOneWidget,
    );
    expect(find.textContaining('layer-1.pngs'), findsNothing);
    await tester.tap(find.text('Technical details'));
    await tester.pumpAndSettle();
    expect(find.textContaining('layer-1.pngs'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await dialog, isNull);
  });

  testWidgets('A short window fits the whole dialog to the square preview', (
    tester,
  ) async {
    tester.view.physicalSize =
        const Size(800, 720) * tester.view.devicePixelRatio;
    addTearDown(tester.view.resetPhysicalSize);
    final task = _TestEncodeTask()..completion.complete(File('square.mp4'));
    final session = ExportSession(
      sourceName: 'clip.mp4',
      plan: const ExportPlan(
        width: 1080,
        height: 1080,
        frameRate: 60,
        videoBitRate: 5200000,
        audioBitRate: 128000,
      ),
      startEncoding: (_) => task,
    );
    addTearDown(session.dispose);
    await session.start();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: const Scaffold(),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    final dialog = showExportSheet(context, session: session);
    // Measure the first layout before the native decoder opens the file.
    await IOOverrides.runZoned(
      () => tester.pump(),
      createFile: (path) => throw FileSystemException('Unavailable', path),
    );
    final frame = tester.getRect(find.byType(ExportPreview));
    final header = find.ancestor(
      of: find.text('Export complete'),
      matching: find.byType(Row),
    );
    expect(frame.width, frame.height);
    expect(frame.width, lessThan(588));
    expect(tester.getRect(header).left, frame.left);
    expect(tester.getRect(header).right, frame.right);

    void checkFooter() {
      final bounds = tester.getRect(header);
      expect(tester.getRect(find.byType(ExportPlanSummary)).left, bounds.left);
      expect(tester.getRect(find.byType(CustomButton)).right, bounds.right);
    }

    checkFooter();
    tester.view.physicalSize =
        const Size(480, 420) * tester.view.devicePixelRatio;
    await tester.pumpAndSettle();
    checkFooter();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await dialog, isNull);
  });

  testWidgets('a failed preview keeps the completed export available', (
    tester,
  ) async {
    final task = _TestEncodeTask();
    final session = ExportSession(
      sourceName: 'clip.mp4',
      plan: const ExportPlan(
        width: 1920,
        height: 1080,
        frameRate: 60,
        videoBitRate: 5200000,
        audioBitRate: 128000,
      ),
      startEncoding: (_) => task,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    );
    final context = tester.element(find.byType(Scaffold));
    final dialog = showExportSheet(context, session: session);
    final encoding = session.start();
    task.completion.complete(File('exported.mp4'));
    await encoding;
    // Simulate an inaccessible runtime without invoking external tools.
    await IOOverrides.runZoned(
      () => tester.pumpAndSettle(),
      createFile: (path) => throw FileSystemException('Unavailable', path),
    );
    expect(find.text('Export complete'), findsOneWidget);
    expect(find.text('exported.mp4'), findsOneWidget);
    expect(
      find.text('The exported video could not be played here.'),
      findsOneWidget,
    );
    expect(find.text('Show in File Explorer'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(await dialog, isNull);
    expect(tester.takeException(), isNull);
  });

  _gpuProgressTest();
}

void _gpuProgressTest() {
  testWidgets('GPU exports show retries and the CPU fallback', (tester) async {
    final task = _TestEncodeTask();
    const gpuPlan = ExportPlan(
      width: 1920,
      height: 1080,
      frameRate: 60,
      videoBitRate: 7000000,
      audioBitRate: 128000,
      encoder: HevcEncoder.nvenc,
    );
    late ValueChanged<EncodeProgress> reportProgress;
    final session = ExportSession(
      sourceName: 'clip.mp4',
      plan: gpuPlan,
      startEncoding: (onProgress) {
        reportProgress = onProgress;
        return task;
      },
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        supportedLocales: AppLocalizations.supportedLocales,
        // The progress effect animates continuously unless motion is reduced.
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(disableAnimations: true),
          child: child!,
        ),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                unawaited(showExportSheet(context, session: session));
                unawaited(session.start());
              },
              child: const Text('Open export'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open export'));
    await tester.pumpAndSettle();
    expect(find.textContaining('NVENC · 7 Mb/s target'), findsOneWidget);

    reportProgress(
      const EncodeProgress(
        attempt: 2,
        pass: 1,
        passCount: 1,
        fraction: 0.5,
        plan: gpuPlan,
        speed: '3.1x',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('GPU encoding · Retry 1 · 3.1x'), findsOneWidget);
    expect(find.textContaining('uses the CPU'), findsNothing);

    reportProgress(
      EncodeProgress(
        attempt: 1,
        pass: 1,
        fraction: 0.2,
        plan: gpuPlan.withEncoder(HevcEncoder.x265),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pass 1 of 2'), findsOneWidget);
    expect(
      find.text('The GPU encoder failed, so this export uses the CPU.'),
      findsOneWidget,
    );
    expect(find.textContaining('x265 · 7 Mb/s target'), findsOneWidget);
    expect(tester.takeException(), isNull);

    task.completion.completeError(const EncodeCancelled());
    await session.cancel();
    await tester.pumpAndSettle();
  });
}

final class _TestEncodeTask implements EncodeTask {
  final completion = Completer<File>();
  int cancelCount = 0;

  @override
  Future<File> get result => completion.future;

  @override
  void cancel() => cancelCount++;
}
