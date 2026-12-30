import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/punk_dialog.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/recording_properties_dialog.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart' show PunkProgressBar;

final _clip = (
  name: 'Last round.mp4',
  path: 'Replays${Platform.pathSeparator}Last round.mp4',
  size: 31250000,
  created: DateTime(2026),
  modified: DateTime(2026),
  game: '',
);

Future<BuildContext> _gallery(WidgetTester tester, ThemeData theme) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: theme,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

void main() {
  testWidgets('reads the requested file once and displays its video stream', (
    tester,
  ) async {
    final context = await _gallery(tester, Themes.light);
    final probe = Completer<VideoInfo>();
    final requests = <String>[];
    final dialog = showRecordingProperties(
      context,
      _clip,
      probe: (path) {
        requests.add(path);
        return probe.future;
      },
    );
    await tester.pump();
    expect(find.byType(PunkProgressBar), findsOneWidget);
    expect(find.text('31.25 MB'), findsOneWidget);
    probe.complete(
      VideoInfo(
        path: _clip.path,
        duration: const Duration(seconds: 10, milliseconds: 750),
        hasAudio: true,
        frameSize: (width: 1920, height: 1080),
        averageFrameRate: 60000 / 1001,
        sourceVideoBitRate: 23000000,
        videoCodec: 'h264',
      ),
    );
    await tester.pumpAndSettle();
    expect(requests, [_clip.path]);
    expect(find.byType(PunkProgressBar), findsNothing);
    for (final text in [
      'Properties',
      _clip.name,
      'Replays',
      '00:10.750',
      '1920 × 1080',
      '59.94 fps',
      'H.264 (AVC)',
      'Video bitrate',
      '23 Mb/s',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await dialog;
    expect(find.byType(PunkDialog), findsNothing);
  });

  testWidgets(
    'properties scroll with their padding above a fixed Close button',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(520, 320);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      final context = await _gallery(tester, Themes.light);
      final dialog = showRecordingProperties(
        context,
        _clip,
        probe: (path) async => VideoInfo(
          path: path,
          duration: const Duration(seconds: 10),
          hasAudio: true,
        ),
      );
      await tester.pumpAndSettle();

      final scroll = find.byType(SingleChildScrollView);
      final viewport = tester.getRect(scroll);
      final title = find.text('Properties');
      final close = find.text('Close');
      final button = tester.getRect(close);
      expect(tester.getTopLeft(title).dy, greaterThan(viewport.top));
      expect(
        tester.getTopLeft(find.text('File size')).dx - viewport.left,
        greaterThanOrEqualTo(12),
      );
      expect(
        viewport.right - tester.getTopRight(find.text('31.25 MB')).dx,
        greaterThanOrEqualTo(12),
      );

      await tester.drag(scroll, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getBottomLeft(title).dy, lessThan(viewport.top));
      expect(find.text('≈ 25 Mb/s').hitTestable(), findsOneWidget);
      expect(tester.getRect(close), button);
      await tester.tap(close);
      await tester.pumpAndSettle();
      await dialog;
    },
  );

  testWidgets('labels estimated overall bitrate when stream data is missing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(300, 240);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final context = await _gallery(tester, Themes.dark);
    final dialog = showRecordingProperties(
      context,
      _clip,
      probe: (path) async => VideoInfo(
        path: path,
        duration: const Duration(seconds: 10),
        hasAudio: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Unavailable'), findsNWidgets(3));
    expect(find.text('Video bitrate'), findsNothing);
    expect(find.text('Overall bitrate'), findsOneWidget);
    expect(find.text('≈ 25 Mb/s'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    await dialog;
  });

  testWidgets('keeps file details visible on a probe failure', (tester) async {
    final context = await _gallery(tester, Themes.dark);
    final dialog = showRecordingProperties(
      context,
      _clip,
      probe: (_) async => throw VideoProbeFailure('Raw FFprobe diagnostics'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Could not read the video.'), findsOneWidget);
    expect(find.textContaining('Raw FFprobe'), findsNothing);
    expect(find.text(_clip.name), findsOneWidget);
    expect(find.text('31.25 MB'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await dialog;
  });
}
