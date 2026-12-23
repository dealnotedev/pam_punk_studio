import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/ripple_icon.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/gallery/export_recording_card.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';
import 'package:pam_punk_studio/src/phone_transfer/phone_transfer_snapshot.dart';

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
    bool enabled = true,
    VoidCallback? onPreviewStart,
    SendSavedExport? onSend,
    Future<void> Function(String)? reveal,
    bool hasMetadata = true,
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
                  enabled: enabled,
                  onPreviewStart: onPreviewStart,
                  onSendToPhone: onSend,
                  video: hasMetadata ? info((file ?? clip()).path) : null,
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

  Future<void> preview(WidgetTester tester, Offset point) async {
    await tester.tapAt(point);
    await IOOverrides.runZoned(
      () => tester.pumpAndSettle(),
      createFile: (path) => throw FileSystemException('Unavailable', path),
    );
    expect(find.text('Preview'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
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
        onPreviewStart: () => actions.add('play'),
        onSend: (_, file) async {
          actions.add('send ${file.path}');
          return null;
        },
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
        await preview(tester, point);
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
        await mount(
          tester,
          width: width,
          file: clip(size: (48 << 20) + 1),
          onSend: (_, _) async => fail('An oversized file cannot be sent'),
          hasMetadata: false,
        );
        expect(find.text(clip().name), findsOneWidget);
        expect(find.text('00:25'), findsNothing);
        await tester.tapAt(tester.getCenter(send));
        await tester.pump();
        expect(find.byType(Dialog), findsNothing);
        await preview(tester, tester.getCenter(find.byKey(cover)));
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
          onSend: (_, _) async => null,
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
    await mount(tester, width: 144);
    expect(find.text(clip().name), findsNothing);
    expect(find.byTooltip('Show in File Explorer'), findsNothing);
    expect(find.text('Preview'), findsNothing);
    expect(find.byTooltip('Preview'), findsNothing);
    await preview(tester, tester.getCenter(find.byKey(cover)));
  });

  testWidgets('a disabled row blocks preview, phone and Explorer together', (
    tester,
  ) async {
    await mount(
      tester,
      enabled: false,
      onPreviewStart: () => fail('Unexpected preview'),
      onSend: (_, _) async => fail('Unexpected transfer'),
      reveal: (_) async => fail('Unexpected reveal'),
    );
    for (final target in [
      find.byKey(cover),
      find.text('Send to Phone'),
      find.byTooltip('Show in File Explorer'),
    ]) {
      await tester.tapAt(tester.getCenter(target));
      await tester.pump();
    }
    expect(find.byType(Dialog), findsNothing);
  });

  testWidgets('a transfer stays on the gallery route when a row disappears', (
    tester,
  ) async {
    final pending = Completer<TransferFailure?>();
    late BuildContext origin;
    await mount(
      tester,
      onSend: (context, _) {
        origin = context;
        return pending.future;
      },
    );
    await tester.tap(find.text('Send to Phone'));
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const Scaffold(),
      ),
    );
    expect(find.byType(ExportRecordingCard), findsNothing);
    expect(ModalRoute.isCurrentOf(origin), isTrue);
    pending.complete(TransferFailure.fileMissing);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
  });
}
