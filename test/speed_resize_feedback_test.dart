import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_timeline.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

void main() {
  for (final (kind, width, dpr, change) in [
    (TimeKind.speedUp, 360.0, 2.0, 'Video -1 s'),
    (TimeKind.slowMotion, 780.0, 1.0, 'Video +0.5 s'),
  ]) {
    testWidgets(
      '${kind.label} reports length, video change and limits at ${width}px',
      (tester) async {
        tester.view.devicePixelRatio = dpr;
        tester.view.physicalSize = Size(width * dpr, 180 * dpr);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final controller = CaptionController(store: _Store());
        addTearDown(controller.dispose);
        await controller.open(
          const VideoInfo(
            path: 'sample.mp4',
            duration: Duration(seconds: 12),
            hasAudio: false,
            averageFrameRate: 30,
          ),
        );
        controller.addTime(
          timing: TimeEdit.defaults(kind),
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 4),
        );
        final original = controller.selectionBounds()!.end;
        final initial = fullTimeline(controller.timelineDuration);
        const second = Duration(seconds: 1);
        await tester.pumpWidget(
          MaterialApp(
            theme: Themes.dark,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            home: Scaffold(
              body: TimelineViewport(
                window: initial,
                child: ListenableBuilder(
                  listenable: controller,
                  builder: (_, _) => CaptionTimeline(
                    controller: controller,
                    duration: controller.timelineDuration,
                    position: original + second,
                    frameRate: 30,
                    enabled: true,
                    onSeek: (_) {},
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final bounds = tester.getRect(find.byType(CaptionTimeline));
        final left =
            bounds.left + CaptionTimeline.labelWidth + ClipTimeline.trackInset;
        final track =
            bounds.right -
            CaptionTimeline.scrollGutter -
            ClipTimeline.trackInset -
            left;
        final edge = tester.getCenter(
          find.bySemanticsLabel('Time edit end · ${kind.label}'),
        );
        final drag = await tester.startGesture(
          edge,
          kind: PointerDeviceKind.mouse,
        );
        final step = Offset(track * initial.fraction(second), 0);
        await drag.moveTo(edge + step);
        await tester.pump();
        final marker = find.byKey(const ValueKey('speed-trim-origin'));
        expect(
          tester.getCenter(marker).dx,
          closeTo(left + track * initial.fraction(original), .01),
        );

        void checkReadout(String range, String delta, String status) {
          final rects = [
            for (final label in [range, delta, status])
              tester.getRect(find.text(label)),
          ];
          for (final (i, rect) in rects.indexed) {
            expect(rect.intersect(bounds), rect);
            for (final other in rects.take(i)) {
              expect(rect.overlaps(other), isFalse);
            }
          }
        }

        checkReadout(
          kind == TimeKind.speedUp
              ? '00:02.000 – 00:04.000 · 2 s'
              : '00:02.000 – 00:07.000 · 5 s',
          change,
          'Snapped to the playhead',
        );
        await drag.moveTo(edge);
        await tester.pump();
        expect(marker, findsNothing);
        expect(find.text('Video unchanged'), findsOneWidget);
        final pastEnd = edge + step * 6;
        if (kind == TimeKind.speedUp) {
          // At 2× the final ten seconds of source can occupy only five seconds.
          await drag.moveTo(pastEnd);
          await tester.pump();
          checkReadout(
            '00:02.000 – 00:07.000 · 5 s',
            'Video -4 s',
            'End of recording',
          );
          expect(find.textContaining('Snapped to'), findsNothing);
        }
        await drag.up();
        await tester.pump();
        expect(marker, findsNothing);
        expect(find.text('Video unchanged'), findsNothing);
        expect(find.text('End of recording'), findsNothing);
        if (kind == TimeKind.speedUp) {
          controller.select(null);
          await tester.pump();
          await tester.tapAt(pastEnd);
          await tester.pump();
          expect(controller.selected, isNull);
        }
        await controller.flush();
      },
    );
  }
}

class _Store extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}
