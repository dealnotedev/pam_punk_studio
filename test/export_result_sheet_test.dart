import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/desktop_header.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/export/encoding_artwork.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/export/export_media_frame.dart';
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
    expect(find.text('Stopping export…'), findsOneWidget);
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

  testWidgets('the first export frame leaves the dialog and Cancel in place', (
    tester,
  ) async {
    final task = _TestEncodeTask();
    final releaseFrame = Completer<void>();
    final png = await _still(tester, 16, 9);
    final session = ExportSession(
      sourceName: 'clip.mp4',
      plan: const ExportPlan(
        width: 1920,
        height: 1080,
        frameRate: 60,
        videoBitRate: 5200000,
        audioBitRate: 128000,
      ),
      readFrame: (_, _) async {
        await releaseFrame.future;
        return png;
      },
      startEncoding: (_) => task,
    );
    addTearDown(session.dispose);
    await tester.pumpWidget(_hostWithoutAnimations());
    final context = tester.element(find.byType(Scaffold));
    final dialog = showExportSheet(context, session: session);
    unawaited(session.start());
    await tester.pump();
    final content = find.byType(SingleChildScrollView);
    final cancel = find.widgetWithText(CustomButton, 'Cancel');
    expect(find.byType(EncodingArtwork), findsNothing);
    final height = tester.getSize(content).height;
    final button = tester.getRect(cancel);

    releaseFrame.complete();
    await _waitForArtwork(tester);
    expect(tester.getSize(content).height, height);
    expect(tester.getRect(cancel), button);

    task.completion.completeError(const EncodeCancelled());
    await tester.pumpAndSettle();
    expect(await dialog, isTrue);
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

  for (final (format, height, window) in [
    ('square', 1080, const Size(800, 720)),
    ('portrait', 1920, const Size(480, 600)),
  ]) {
    testWidgets(
      'the $format preview keeps the encoding backdrop and picture sizes',
      (tester) async {
        tester.view.physicalSize = window * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        final task = _TestEncodeTask();
        const width = 1080;
        final png = await _still(tester, width ~/ 60, height ~/ 60);
        final session = ExportSession(
          sourceName: 'clip.mp4',
          plan: ExportPlan(
            width: width,
            height: height,
            frameRate: 60,
            videoBitRate: 5200000,
            audioBitRate: 128000,
          ),
          readFrame: (_, _) async => png,
          startEncoding: (_) => task,
        );
        addTearDown(session.dispose);
        await tester.pumpWidget(_hostWithoutAnimations());
        final context = tester.element(find.byType(Scaffold));
        final dialog = showExportSheet(context, session: session);
        final encoding = session.start();
        await tester.pump();
        await _waitForArtwork(tester);

        final backdrop = find.byType(ExportMediaFrame);
        final artwork = find.byType(EncodingArtwork);
        final area = tester.getSize(backdrop);
        final picture = tester.getSize(artwork);
        expect(
          area.height,
          closeTo(math.min(area.width * 9 / 16, window.height * .44), .01),
        );
        expect(picture.height, area.height);
        expect(picture.width, closeTo(area.height * width / height, .01));
        expect(tester.getCenter(artwork), tester.getCenter(backdrop));

        task.completion.complete(File('$format.mp4'));
        await encoding;
        // Measure the first preview layout before opening the native decoder.
        await IOOverrides.runZoned(
          () => tester.pump(),
          createFile: (path) => throw FileSystemException('Unavailable', path),
        );
        final preview = tester.widget<ExportPreview>(
          find.byType(ExportPreview),
        );
        final video = find.byWidget(preview.video);
        expect(tester.getSize(backdrop), area);
        expect(tester.getSize(video), picture);
        expect(tester.getCenter(video), tester.getCenter(backdrop));

        final bounds = tester.getRect(backdrop);
        expect(
          tester.getRect(find.byType(ExportPlanSummary)).left,
          bounds.left,
        );
        expect(tester.getRect(find.byType(CustomButton)).right, bounds.right);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await tester.pumpAndSettle();
        expect(await dialog, isNull);
      },
    );
  }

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

Future<Uint8List?> _still(WidgetTester tester, int width, int height) =>
    tester.runAsync(() async {
      final image = await createTestImage(
        width: width,
        height: height,
        cache: false,
      );
      try {
        return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer
            .asUint8List();
      } finally {
        image.dispose();
      }
    });

Future<void> _waitForArtwork(WidgetTester tester) async {
  // Native PNG decoding runs outside the widget test clock.
  final artwork = find.byType(EncodingArtwork);
  for (var i = 0; i < 100 && artwork.evaluate().isEmpty; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump();
  }
  await tester.pumpAndSettle();
  expect(artwork, findsOneWidget);
}

Widget _hostWithoutAnimations() => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  builder: (context, child) => MediaQuery(
    data: MediaQuery.of(context).copyWith(disableAnimations: true),
    child: child!,
  ),
  home: const Scaffold(),
);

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
    final frames = <int>[];
    final session = ExportSession(
      sourceName: 'clip.mp4',
      plan: gpuPlan,
      readFrame: (attempt, cancellation) async {
        frames.add(attempt);
        return null;
      },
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
    expect(frames, [1]);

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
    expect(frames, [1, 2]);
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
    reportProgress(
      EncodeProgress(
        attempt: 1,
        pass: 2,
        fraction: .5,
        plan: gpuPlan.withEncoder(HevcEncoder.x265),
      ),
    );
    await tester.pumpAndSettle();
    expect(frames, [1, 2, 3]);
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
