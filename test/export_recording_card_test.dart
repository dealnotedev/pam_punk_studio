import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/ripple_icon.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/export_recording_card.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  GameplayRecordingClip clip({
    String name = 'Final checkpoint.mp4',
    int size = 18300000,
  }) => (
    name: name,
    path: 'Exports/$name',
    size: size,
    modified: DateTime(2026, 3, 21, 16),
    created: DateTime(2026, 3, 21, 16),
    game: '',
  );
  const cover = ValueKey('export-cover');
  VideoInfo info(String path) => VideoInfo(
    path: path,
    duration: const Duration(seconds: 25),
    frameSize: (width: 1920, height: 1080),
    averageFrameRate: 60,
    hasAudio: true,
  );
  Future<void> mount(
    WidgetTester tester, {
    GameplayRecordingClip? file,
    double width = 790,
    double? height,
    double scale = 1,
    VoidCallback? onPreview,
    Future<void> Function(GameplayRecordingClip)? onSend,
    Future<void> Function(String)? reveal,
    Future<VideoInfo> Function(String)? probe,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            child: Center(
              child: SizedBox(
                width: width,
                height: height,
                child: ExportRecordingCard(
                  clip: file ?? clip(),
                  cover: const ColoredBox(key: cover, color: Colors.black),
                  onPreview: onPreview ?? () {},
                  onSendToPhone: onSend,
                  probe: probe ?? (path) async => info(path),
                  reveal: reveal ?? (_) async {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  for (final width in [790.0, 440.0, 216.0]) {
    final send = width >= 760
        ? find.text('Send to Phone')
        : find.byWidgetPredicate(
            (widget) =>
                widget is RippleIcon && widget.tooltip == 'Send to Phone',
          );
    testWidgets('the entire row previews except its actions at width $width', (
      tester,
    ) async {
      final actions = <String>[];
      await mount(
        tester,
        width: width,
        onPreview: () => actions.add('play'),
        onSend: (file) async => actions.add('send ${file.path}'),
        reveal: (path) async => actions.add('show $path'),
      );
      expect(find.text('Final checkpoint.mp4'), findsOneWidget);
      expect(find.text('00:25'), findsOneWidget);
      expect(find.text('18.3 MB · 1920 × 1080 · 60 fps'), findsOneWidget);
      expect(find.text('Preview'), findsNothing);
      expect(find.byTooltip('Preview'), findsNothing);
      final row = tester.getRect(find.byType(ExportRecordingCard));
      for (final point in [
        tester.getCenter(find.byKey(cover)),
        tester.getCenter(find.text(clip().name)),
        tester.getCenter(find.text('00:25')),
        row.topCenter + const Offset(0, 4),
      ]) {
        await tester.tapAt(point);
        expect(actions, ['play']);
        actions.clear();
      }
      await tester.tap(send);
      await tester.pump();
      expect(actions, ['send ${clip().path}']);
      await tester.tap(find.byTooltip('Show in File Explorer'));
      await tester.pump();
      expect(actions, ['send ${clip().path}', 'show ${clip().path}']);
    });

    testWidgets(
      'disabled send never previews an oversized video at width $width',
      (tester) async {
        var previews = 0;
        await mount(
          tester,
          width: width,
          file: clip(size: (48 << 20) + 1),
          onPreview: () => previews++,
          onSend: (_) async => fail('An oversized file cannot be sent'),
          probe: (_) async => throw StateError('unavailable'),
        );
        expect(find.text(clip().name), findsOneWidget);
        expect(find.text('00:25'), findsNothing);
        await tester.tapAt(tester.getCenter(send));
        await tester.pump();
        expect(previews, 0);
        await tester.tapAt(tester.getCenter(find.byKey(cover)));
        expect(previews, 1);
      },
    );
  }

  testWidgets('actions and metadata fit narrow rows and larger text', (
    tester,
  ) async {
    for (final width in [216.0, 228.0, 248.0, 440.0, 690.0, 760.0]) {
      for (final scale in [1.0, 1.05, 1.35, 2.0]) {
        await mount(
          tester,
          width: width,
          height: width < 440 ? 108 : null,
          scale: scale,
          onSend: (_) async {},
        );
        expect(tester.takeException(), isNull);
        expect(find.byKey(cover), findsOneWidget);
        expect(find.byTooltip('Show in File Explorer'), findsOneWidget);
        expect(find.text('Preview'), findsNothing);
        expect(find.byTooltip('Preview'), findsNothing);
      }
    }
  });

  testWidgets('the cover still opens Preview when only the thumbnail fits', (
    tester,
  ) async {
    var previews = 0;
    await mount(tester, width: 144, onPreview: () => previews++);
    expect(find.text(clip().name), findsNothing);
    expect(find.byTooltip('Show in File Explorer'), findsNothing);
    expect(find.text('Preview'), findsNothing);
    expect(find.byTooltip('Preview'), findsNothing);
    await tester.tapAt(tester.getCenter(find.byKey(cover)));
    expect(previews, 1);
  });

  testWidgets(
    'late metadata for another file never appears on the current row',
    (tester) async {
      final pending = Completer<VideoInfo>();
      await mount(tester, probe: (_) => pending.future);
      await mount(tester, file: clip(name: 'Replaced.mp4'));
      pending.complete(
        const VideoInfo(
          path: 'old.mp4',
          duration: Duration(seconds: 55),
          hasAudio: false,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('00:55'), findsNothing);
      expect(find.text('00:25'), findsOneWidget);
      expect(find.text('Replaced.mp4'), findsOneWidget);
      expect(find.text('Send to Phone'), findsNothing);
    },
  );
}
