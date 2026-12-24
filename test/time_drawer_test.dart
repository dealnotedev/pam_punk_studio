import 'dart:math' as math;

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/time/time_drawer.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_tile.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_drawer.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_rate.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/media/speed_curve.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'punk_glyph_finder.dart';

class _Store extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 1, modifiedAtUs: 0);
  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;
  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}

void main() {
  late CaptionController controller;
  late List<Duration> seeks;
  late int previews;
  late int playback;

  Future<void> load(
    WidgetTester tester, {
    double width = 368,
    double height = 980,
    double scale = 1,
    bool reducedMotion = false,
    LayerToolMode mode = LayerToolMode.combined,
    Duration playhead = const Duration(seconds: 1),
    Duration duration = const Duration(seconds: 12),
    bool hasAudio = true,
  }) async {
    controller = CaptionController(store: _Store());
    addTearDown(controller.dispose);
    seeks = [];
    previews = playback = 0;
    await controller.open(
      VideoInfo(
        path: 'clip.mp4',
        duration: duration,
        hasAudio: hasAudio,
        averageFrameRate: 60,
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var timing = true;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: scale == 1 ? Themes.dark : Themes.light,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: reducedMotion,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () => playback++,
            },
            child: StatefulBuilder(
              builder: (context, setState) {
                void select(Caption layer) {
                  controller.select(layer.id);
                  setState(() => timing = layer.isTime);
                }

                return timing
                    ? TimeDrawer(
                        mode: mode,
                        outputDuration: const Duration(seconds: 15),
                        controller: controller,
                        onClose: () {},
                        onPreview: () => previews++,
                        onSeek: seeks.add,
                        onSelect: select,
                        onAdd: (kind) {
                          final inserted = controller.addTime(
                            start: playhead,
                            end: playhead + kind.duration,
                            timing: TimeEdit.defaults(kind),
                          );
                          if (inserted && mode == LayerToolMode.insert) {
                            setState(() => mode = LayerToolMode.inspect);
                          }
                        },
                      )
                    : CaptionDrawer(
                        controller: controller,
                        onClose: () {},
                        onAdd: () {},
                        onTime: () => setState(() => timing = true),
                        onSelect: select,
                        onPreview: () {},
                      );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'a pause between slow motions copies and edits exact result times',
    (tester) async {
      await load(
        tester,
        mode: LayerToolMode.inspect,
        duration: const Duration(seconds: 30),
      );
      final clipboard = <String>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard.add((call.arguments as Map)['text'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      const start = Duration(microseconds: 19136407);
      const end = Duration(microseconds: 19343437);
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion).copyWith(speed: .125),
        start: start,
        end: end,
      );
      await tester.pumpAndSettle();
      expect(find.text('End in recording'), findsNothing);
      await tap(tester, find.text('Exact frames in the recording'));
      expect(find.text('End in recording'), findsOneWidget);
      expect(find.text('00:19.343'), findsOneWidget);
      expect(find.text('Start'), findsOneWidget);
      expect(find.text('End'), findsOneWidget);
      await tap(tester, find.byTooltip('Copy start time'));
      await tap(tester, find.byTooltip('Copy end time'));
      expect(clipboard, ['00:19.136407', '00:20.792647']);
      expect(seeks, isEmpty);
      final resume = end + TimeKind.pause.duration;
      controller.addTime(
        timing: const TimeEdit(
          kind: TimeKind.pause,
          hold: Duration(milliseconds: 1800),
        ),
        start: end,
        end: resume,
      );
      final pause = controller.selected!;
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: resume,
        end: const Duration(seconds: 21),
      );
      controller.select(pause.id);
      await tester.pumpAndSettle();
      expect(find.text('Pause at'), findsOneWidget);
      expect(find.byType(EditableText), findsNWidgets(2));
      await tap(tester, find.byTooltip('Copy start time'));
      await tap(tester, find.byTooltip('Copy end time'));
      expect(clipboard.skip(2), ['00:20.792647', '00:22.592647']);
      await tap(tester, find.text('2 s'));
      expect(controller.selected!.timing!.hold, const Duration(seconds: 2));
      expect(controller.selected!.start, end);
      // Moving the boundary by 800 ms at 0.125x transfers 100 ms of footage.
      await tester.enterText(find.byType(EditableText).first, '00:21.592647');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        controller.selected!.start,
        end + const Duration(milliseconds: 100),
      );
      expect(controller.selected!.timing!.hold, const Duration(seconds: 2));
      expect(seeks.last, const Duration(microseconds: 21592647));
      controller.undo();
      expect(controller.selected!.start, end);
      expect(controller.selected!.timing!.hold, const Duration(seconds: 2));
      await controller.flush();
    },
  );

  testWidgets(
    'aligning a pause closes the gap in one undoable step and keeps its hold',
    (tester) async {
      await load(tester, mode: LayerToolMode.inspect);
      const end = Duration(microseconds: 2343437);
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion).copyWith(speed: .125),
        start: const Duration(microseconds: 2136407),
        end: end,
      );
      const original = Duration(seconds: 3);
      const hold = Duration(milliseconds: 1800);
      controller.addTime(
        timing: const TimeEdit(kind: TimeKind.pause, hold: hold),
        start: original,
        end: original + TimeKind.pause.duration,
      );
      final pause = controller.selected!;
      await tester.pumpAndSettle();
      await tap(tester, find.text('Align to previous end'));
      expect(controller.selected!.start, end);
      expect(controller.selected!.timing!.hold, hold);
      expect(seeks, [const Duration(microseconds: 3792647)]);
      expect(find.text('00:03.792'), findsOneWidget);
      expect(find.text('Starts at the previous edit’s end.'), findsOneWidget);
      expect(find.text('Align to previous end'), findsNothing);
      controller.undo();
      await tester.pumpAndSettle();
      expect(controller.selected, pause);
      expect(find.text('Align to previous end'), findsOneWidget);
      await tester.enterText(find.byType(EditableText).first, '00:03.792647');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.selected!.start, end);
      expect(controller.selected!.timing!.hold, hold);
      controller.undo();
      controller.setFraming(
        start: const Duration(milliseconds: 2700),
        end: controller.duration,
        crop: null,
      );
      await tester.pumpAndSettle();
      expect(find.text('Align to previous end'), findsNothing);
      await controller.flush();
    },
  );

  testWidgets(
    'typing the end shown for the previous edit aligns a pause exactly',
    (tester) async {
      await load(tester, mode: LayerToolMode.inspect);
      const end = Duration(microseconds: 2343437);
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion).copyWith(speed: .125),
        start: const Duration(microseconds: 2136407),
        end: end,
      );
      final slow = controller.selected!;
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.pause),
        start: const Duration(seconds: 3),
        end: const Duration(seconds: 3) + TimeKind.pause.duration,
      );
      final pause = controller.selected!;
      controller.select(slow.id);
      await tester.pumpAndSettle();
      // The slow motion ends at 00:03.792647 on the ruler.
      expect(find.text('00:03.792'), findsOneWidget);
      controller.select(pause.id);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, '3.792');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.selected!.start, end);
      expect(find.text('Starts at the previous edit’s end.'), findsOneWidget);
      // A time typed with more digits is still taken as it is.
      controller.undo();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, '3.792646');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining('Enter a time between'), findsOneWidget);
      expect(controller.selected!.start, const Duration(seconds: 3));
      await controller.flush();
    },
  );

  for (final kind in [TimeKind.slowMotion, TimeKind.pause]) {
    testWidgets('${kind.label} times show milliseconds until focused', (
      tester,
    ) async {
      await load(tester, mode: LayerToolMode.inspect);
      // Frame 301 of a 60 fps recording falls between two milliseconds.
      final at = playerFramePosition(const Duration(microseconds: 5016667), 60);
      expect(at.inMicroseconds.remainder(1000), isNot(0));
      controller.addTime(
        timing: TimeEdit.defaults(kind),
        start: at,
        end: at + kind.duration,
      );
      await tester.pumpAndSettle();
      if (kind != TimeKind.pause) {
        await tap(tester, find.text('Exact frames in the recording'));
      }
      final microseconds = RegExp(r'\d\d:\d\d\.\d{6}');
      List<String> shown() => [
        for (final text in tester.widgetList<Text>(find.byType(Text)))
          ?text.data,
        for (final field in tester.widgetList<EditableText>(
          find.byType(EditableText),
        ))
          field.controller.text,
      ];
      expect(shown().where(microseconds.hasMatch), isEmpty);
      expect(find.text('00:05.016'), findsWidgets);
      final start = find.byType(EditableText).first;
      await tester.tap(start);
      await tester.pump();
      expect(
        tester.widget<EditableText>(start).controller.text,
        '00:05.016667',
      );
      await controller.flush();
    });
  }

  testWidgets('a slow motion inspector sums up its timing in one line', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.inspect);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.slowMotion),
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 2) + TimeKind.slowMotion.duration,
    );
    await tester.pumpAndSettle();
    expect(find.text('Video length'), findsOneWidget);
    expect(find.text('Speed curve'), findsOneWidget);
    expect(find.text('Constant'), findsOneWidget);
    expect(find.byTooltip('Swap start and end speeds'), findsNothing);
    expect(
      find.text('1.25 s of gameplay becomes 2.5 s in your video'),
      findsOneWidget,
    );
    expect(find.textContaining('Source'), findsNothing);
    expect(find.textContaining('Result'), findsNothing);
    // The video length, Start and End. Recording frames stay collapsed.
    final timecode = RegExp(r'\d\d:\d\d\.\d{3}');
    final times = [
      for (final text in tester.widgetList<Text>(find.byType(Text)))
        if (text.data case final data? when timecode.hasMatch(data)) data,
      for (final field in tester.widgetList<EditableText>(
        find.byType(EditableText),
      ))
        if (timecode.hasMatch(field.controller.text)) field.controller.text,
    ];
    expect(times, hasLength(lessThanOrEqualTo(3)), reason: '$times');
    expect(find.text('Start in recording'), findsNothing);
    await controller.flush();
  });

  testWidgets('Freeze & Skip names the skipped action and holds in seconds', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.inspect);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.freezeFrame),
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 2) + TimeKind.freezeFrame.duration,
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Skips 0.5 s of gameplay and shows a still frame for 1 s'),
      findsOneWidget,
    );
    expect(
      find.text('Show a still frame and skip the action underneath it.'),
      findsOneWidget,
    );
    final length = find.byWidgetPredicate(
      (w) => w is TextField && w.decoration?.labelText == 'Freeze length',
    );
    expect(tester.widget<TextField>(length).controller!.text, '1');
    await tester.enterText(length, '1.5');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      controller.selected!.timing!.hold,
      const Duration(milliseconds: 1500),
    );
    expect(tester.widget<TextField>(length).controller!.text, '1.5');
    await tester.enterText(length, '20');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a length between 0.05 s and 10 s.'),
      findsOneWidget,
    );
    await controller.flush();
  });

  testWidgets('a recording without audio offers no audio switches', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.inspect, hasAudio: false);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.slowMotion),
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 2) + TimeKind.slowMotion.duration,
    );
    await tester.pumpAndSettle();
    expect(find.text('Mute original audio'), findsNothing);
    expect(find.text('Preserve pitch'), findsNothing);
    expect(find.text('Turn off (keep settings)'), findsOneWidget);
    await controller.flush();
  });

  testWidgets(
    'the library shows Pause before Freeze & Skip and explains both',
    (tester) async {
      await load(tester, mode: LayerToolMode.insert, width: 640);
      final pause = find.byKey(const ValueKey(TimeKind.pause));
      final freeze = find.byKey(const ValueKey(TimeKind.freezeFrame));
      final pauseAt = tester.getTopLeft(pause);
      final freezeAt = tester.getTopLeft(freeze);
      expect(
        pauseAt.dy < freezeAt.dy ||
            pauseAt.dy == freezeAt.dy && pauseAt.dx < freezeAt.dx,
        isTrue,
      );
      for (final (tile, hint) in [
        (
          pause,
          'Stop the action for a moment, then continue from the same frame.',
        ),
        (freeze, 'Show a still frame and skip the action underneath it.'),
      ]) {
        expect(
          find.descendant(of: tile, matching: find.text(hint)),
          findsOneWidget,
        );
      }
      expect(
        find.bySemanticsLabel('Add time edit · Freeze & Skip'),
        findsOneWidget,
      );
      // Tiles in a row share one height, however their hints wrap.
      final rows = <double, Set<double>>{};
      for (final kind in TimeKind.values) {
        final tile = tester.getRect(find.byKey(ValueKey(kind)));
        rows.putIfAbsent(tile.top, () => {}).add(tile.height);
      }
      expect(rows.values.every((heights) => heights.length == 1), isTrue);
      await controller.flush();
    },
  );

  testWidgets('keyboard insertion focuses the new time controls', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert);
    final tile = Focus.of(tester.element(find.byType(TimeThumbnail).first));
    tile.requestFocus();
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.selected!.timing!.kind, TimeKind.slowMotion);
    expect(
      primaryFocus?.context?.findAncestorWidgetOfExactType<Slider>(),
      isNotNull,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(controller.selected!.timing!.speed, .55);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(controller.selected!.timing!.speed, .5);
    await controller.flush();
  });

  testWidgets('the time palette switches to settings after insertion', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert, width: 640, height: 340);
    expect(find.text('Add time edit'), findsNothing);
    expect(find.text('00:15.000'), findsNothing);
    await tap(tester, find.text('Slow Motion'));
    expect(find.byType(TimeThumbnail), findsNothing);
    expect(find.text('00:15.000'), findsOneWidget);
    expect(find.text('Start'), findsOneWidget);
    expect(find.text('Exact frames in the recording'), findsOneWidget);
    await tap(tester, find.text('0.125×'));
    expect(controller.selected!.timing!.speed, .125);
    await controller.flush();
  });

  testWidgets(
    'each illustrated time edit inserts its default source interval',
    (tester) async {
      // Wide enough that the test font keeps each switch label on one line.
      await load(tester, width: 440);
      expect(find.byType(TimeThumbnail), findsNWidgets(TimeKind.values.length));
      expect(find.text('00:15.000'), findsOneWidget);
      for (final kind in TimeKind.values) {
        await tap(tester, find.byKey(ValueKey(kind)));
        final layer = controller.selected!;
        expect(layer.timing, TimeEdit.defaults(kind));
        expect(layer.end - layer.start, kind.duration);
        if (kind == TimeKind.pause) {
          expect(find.text('Pause at'), findsOneWidget);
          expect(find.text('Exact frames in the recording'), findsNothing);
        } else {
          expect(find.text('Start'), findsOneWidget);
          await tap(tester, find.text('Exact frames in the recording'));
          expect(find.text('Start in recording'), findsOneWidget);
          expect(find.text('End in recording'), findsOneWidget);
        }
        final pitch = find.bySemanticsLabel('Preserve pitch');
        if (kind == TimeKind.slowMotion || kind == TimeKind.speedUp) {
          expect(tester.getSemantics(pitch), isSemantics(isToggled: true));
        } else {
          expect(pitch, findsNothing);
        }
        final mute = find.bySemanticsLabel('Mute original audio');
        final bypass = find.bySemanticsLabel('Turn off (keep settings)');
        expect(bypass, findsOneWidget);
        if (kind == TimeKind.freezeFrame || kind == TimeKind.pause) {
          expect(mute, findsNothing);
        } else {
          final gap =
              tester.getTopLeft(bypass).dy - tester.getBottomLeft(mute).dy;
          expect(gap, 12, reason: kind.name);
        }
        expect(findPunkGlyph(PunkGlyph.layerUp), findsNothing);
        await tap(tester, findPunkGlyph(PunkGlyph.delete));
        expect(controller.layers, isEmpty);
      }
      await controller.flush();
    },
  );

  testWidgets('hover animates one scene and Space adds it without playing', (
    tester,
  ) async {
    await load(tester);
    expect(find.textContaining('Hover or focus'), findsOneWidget);
    final sample = find.byType(TimeThumbnail).first;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(sample));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.widget<TimeThumbnail>(sample).active, isTrue);
    expect(controller.layers, isEmpty);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.widget<TimeThumbnail>(sample).active, isFalse);
    Focus.of(tester.element(sample)).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.widget<TimeThumbnail>(sample).active, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(playback, 0);
    expect(controller.selected!.timing!.kind, TimeKind.slowMotion);
    await controller.flush();
  });

  testWidgets(
    'speed, pitch, mute, bypass, reset and preview keep the exact interval',
    (tester) async {
      await load(tester);
      await tap(tester, find.text('Slow Motion'));
      final original = controller.selected!;
      final pitch = find.bySemanticsLabel('Preserve pitch');
      await tap(tester, find.text('Preserve pitch'));
      expect(controller.selected, original);
      await tap(tester, pitch);
      expect(controller.selected!.timing!.preservePitch, isFalse);
      controller.undo();
      await tester.pumpAndSettle();
      expect(tester.getSemantics(pitch), isSemantics(isToggled: true));
      controller.redo();
      await tester.pumpAndSettle();
      await tap(tester, find.text('0.125×'));
      expect(controller.selected!.timing!.speed, .125);
      expect(
        find.text('1.25 s of gameplay becomes 10 s in your video'),
        findsOneWidget,
      );
      await tap(tester, find.text('8×'));
      expect(controller.selected!.timing!.speed, 8);
      expect(controller.selected!.timing!.kind, TimeKind.speedUp);
      expect(tester.getSemantics(pitch), isSemantics(isToggled: false));
      await tap(tester, find.text('Mute original audio'));
      await tap(tester, find.text('Turn off (keep settings)'));
      expect(controller.selected!.timing!.muteAudio, isFalse);
      expect(controller.selected!.bypassed, isFalse);
      await tap(tester, find.bySemanticsLabel('Mute original audio'));
      await tap(tester, find.bySemanticsLabel('Turn off (keep settings)'));
      expect(controller.selected!.timing!.muteAudio, isTrue);
      expect(controller.selected!.timing!.preservePitch, isFalse);
      expect(controller.selected!.bypassed, isTrue);
      expect(
        find.text('Turned off. This part plays normally.'),
        findsOneWidget,
      );
      await tap(tester, find.byTooltip('Reset time edit'));
      expect(controller.selected!.timing, TimeEdit.defaults(TimeKind.speedUp));
      expect(tester.getSemantics(pitch), isSemantics(isToggled: true));
      expect(controller.selected!.start, original.start);
      expect(controller.selected!.end, original.end);
      expect(controller.selected!.bypassed, isFalse);
      await tap(tester, find.text('Preview edit'));
      expect(previews, 1);
      await controller.flush();
    },
  );

  // Locate a raw speed on the logarithmic track before the control snaps it.
  double position(double speed) => (math.log(speed) / math.ln2 + 3) / 6;

  Offset ratePoint(WidgetTester tester, Finder slider, double speed) {
    final padding = tester
        .widget<Slider>(slider)
        .padding!
        .resolve(TextDirection.ltr);
    final track = padding.deflateRect(tester.getRect(slider));
    return track.centerLeft + Offset(track.width * position(speed), 0);
  }

  Future<void> tapRate(WidgetTester tester, Finder slider, double speed) async {
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    await tester.tapAt(ratePoint(tester, slider, speed));
    await tester.pumpAndSettle();
  }

  testWidgets('a second touch leaves a speed drag on the same scale', (
    tester,
  ) async {
    await load(tester);
    await tap(tester, find.text('Slow Motion'));
    final slider = find.byType(Slider);
    await tester.ensureVisible(slider);
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(ratePoint(tester, slider, .5));
    await drag.moveTo(ratePoint(tester, slider, 1));
    await tester.pump();
    await tester.tapAt(ratePoint(tester, slider, .75));
    await tester.pump();
    await drag.moveTo(ratePoint(tester, slider, 6.498));
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.selected!.timing!.speed, 6.5);
    controller.undo();
    expect(controller.selected!.timing!.speed, .5);
    await controller.flush();
  });

  testWidgets('the speed slider snaps edits but leaves saved rates intact', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.inspect);
    const original = TimeEdit(kind: TimeKind.speedUp, speed: 6.498);
    controller.addTime(
      timing: original,
      start: Duration.zero,
      end: const Duration(seconds: 1),
    );
    await tester.pumpAndSettle();
    expect(controller.selected!.timing, original);
    final slider = find.byType(Slider);
    await tapRate(tester, slider, .747);
    expect(controller.selected!.timing!.kind, TimeKind.slowMotion);
    expect(controller.selected!.timing!.speed, .75);
    expect(find.text('0.75×'), findsOneWidget);
    await tapRate(tester, slider, 6.498);
    expect(controller.selected!.timing!.kind, TimeKind.speedUp);
    expect(controller.selected!.timing!.speed, 6.5);
    expect(find.text('6.5×'), findsOneWidget);
    controller.undo();
    expect(controller.selected!.timing!.speed, .75);
    controller.undo();
    expect(controller.selected!.timing, original);
    await controller.flush();
  });

  testWidgets(
    'slow motion curves change the duration without moving the footage',
    (tester) async {
      await load(tester, mode: LayerToolMode.insert);
      await tap(tester, find.text('Slow Motion'));
      final original = controller.selected!;
      for (final (choice, curve, length) in [
        ('Ease In', SlowMotionCurve.easeIn, '2.22'),
        ('Ease Out', SlowMotionCurve.easeOut, '2.22'),
        ('Ease In-Out', SlowMotionCurve.easeInOut, '2'),
        ('Constant', SlowMotionCurve.constant, '2.5'),
      ]) {
        await tap(tester, find.text(choice));
        expect(controller.selected!.start, original.start);
        expect(controller.selected!.end, original.end);
        expect(
          controller.selected!.timing,
          original.timing!.copyWith(slowCurve: curve),
        );
        expect(
          find.text('1.25 s of gameplay becomes $length s in your video'),
          findsOneWidget,
        );
      }
      controller.undo();
      await tester.pumpAndSettle();
      expect(controller.selected!.timing!.slowCurve, SlowMotionCurve.easeInOut);
      await tap(tester, find.text('0.25×'));
      expect(controller.selected!.timing!.slowCurve, SlowMotionCurve.easeInOut);
      await tap(tester, find.text('1×'));
      expect(controller.selected!.timing!.slowCurve, SlowMotionCurve.easeInOut);
      expect(find.textContaining('Choose a speed below 1×'), findsOneWidget);
      await tap(tester, find.text('2×'));
      expect(controller.selected!.timing!.kind, TimeKind.speedUp);
      expect(controller.selected!.timing!.slowCurve, SlowMotionCurve.constant);
      expect(find.text('Speed curve'), findsNothing);
      controller.undo();
      await tester.pumpAndSettle();
      expect(controller.selected!.timing!.slowCurve, SlowMotionCurve.easeInOut);
      await tap(tester, find.byTooltip('Reset time edit'));
      expect(controller.selected!.timing, original.timing);
      await controller.flush();
    },
  );

  testWidgets(
    'compact slow motion curves keep their names and keyboard actions',
    (tester) async {
      await load(
        tester,
        mode: LayerToolMode.insert,
        width: 240,
        height: 460,
        scale: 1.5,
        reducedMotion: true,
      );
      await tap(tester, find.text('Slow Motion'));
      final ease = findPunkGlyph(PunkGlyph.curveSlowInOut);
      await tester.ensureVisible(ease);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Ease In-Out'), findsOneWidget);
      Focus.of(tester.element(ease)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(controller.selected!.timing!.slowCurve, SlowMotionCurve.easeInOut);
      expect(find.text('Ease In-Out'), findsOneWidget);
      expect(playback, 0);
      await controller.flush();
    },
  );

  testWidgets(
    'speed curves change the result while keeping the chosen footage',
    (tester) async {
      await load(tester, mode: LayerToolMode.insert);
      await tap(tester, find.text('Speed Ramp'));
      final original = controller.selected!;
      for (final (choice, curve, length) in [
        ('Ease In', SpeedCurve.easeIn, '1.8'),
        ('Ease Out', SpeedCurve.easeOut, '1.2'),
        ('Ease In-Out', SpeedCurve.easeInOut, '1.44'),
        ('Linear', SpeedCurve.linear, '1.44'),
      ]) {
        await tap(tester, find.text(choice));
        expect(controller.selected!.start, original.start);
        expect(controller.selected!.end, original.end);
        expect(
          controller.selected!.timing,
          original.timing!.copyWith(curve: curve),
        );
        expect(
          find.text('1.8 s of gameplay becomes $length s in your video'),
          findsOneWidget,
        );
      }
      controller.undo();
      await tester.pumpAndSettle();
      expect(controller.selected!.timing!.curve, SpeedCurve.easeInOut);
      await tap(tester, find.byTooltip('Swap start and end speeds'));
      expect(controller.selected!.timing!.curve, SpeedCurve.easeInOut);
      expect(controller.selected!.timing!.speed, 2);
      await tap(tester, find.byTooltip('Reset time edit'));
      expect(controller.selected!.timing, original.timing);
      await controller.flush();
    },
  );

  testWidgets('both ramp sliders and graph handles snap to the same speeds', (
    tester,
  ) async {
    await load(tester);
    await tap(tester, find.text('Speed Ramp'));
    final sliders = find.byType(Slider);
    await tapRate(tester, sliders.first, 1.492);
    await tapRate(tester, sliders.last, 6.498);
    expect(controller.selected!.timing!.speed, 1.5);
    expect(controller.selected!.timing!.endSpeed, 6.5);

    final graph = find
        .descendant(
          of: find.byType(RampGraph),
          matching: find.byType(CustomPaint),
        )
        .last;
    await tester.ensureVisible(graph);
    await tester.pumpAndSettle();
    final track = tester.getRect(graph).deflate(8);
    for (final (handle, speed) in [
      (track.bottomLeft, 6.498),
      (track.bottomRight, 1.492),
    ]) {
      await tester.dragFrom(handle, Offset(0, -track.height * position(speed)));
      await tester.pumpAndSettle();
    }
    expect(controller.selected!.timing!.speed, 6.5);
    expect(controller.selected!.timing!.endSpeed, 1.5);
    controller.undo();
    expect(controller.selected!.timing!.speed, 6.5);
    expect(controller.selected!.timing!.endSpeed, 6.5);
    await controller.flush();
  });

  for (final ramp in [false, true]) {
    final control = ramp ? 'ramp graph' : 'speed slider';
    testWidgets('a cancelled $control drag stays cancelled until release', (
      tester,
    ) async {
      await load(tester);
      await tap(tester, find.text(ramp ? 'Speed Ramp' : 'Slow Motion'));
      await controller.flush();
      final original = controller.selected!;
      final graph = find
          .descendant(
            of: find.byType(RampGraph),
            matching: find.byType(CustomPaint),
          )
          .last;
      final start = ramp
          ? tester.getTopLeft(graph) + const Offset(8, 50)
          : tester.getCenter(find.byType(Slider).first);
      final drag = await tester.startGesture(start);
      await drag.moveBy(ramp ? const Offset(0, -30) : const Offset(30, 0));
      await tester.pump();
      expect(controller.selected, isNot(original));
      controller.cancelGesture();
      await tester.pump();
      await drag.moveBy(ramp ? const Offset(0, -12) : const Offset(24, 0));
      await drag.up();
      await tester.pump();
      expect(controller.selected, original);
      expect(controller.dirty, isFalse);
    });
  }

  testWidgets(
    'the ramp graph and shortcuts update both rates and support undo',
    (tester) async {
      await load(tester);
      await tap(tester, find.text('Speed Ramp'));
      expect(
        find.text('1.8 s of gameplay becomes 1.44 s in your video'),
        findsOneWidget,
      );
      final panel = find.byType(RampGraph);
      final graph = find
          .descendant(of: panel, matching: find.byType(CustomPaint))
          .last;
      final point = tester.getTopLeft(graph) + const Offset(8, 50);
      await tester.dragFrom(point, const Offset(0, -45));
      await tester.pumpAndSettle();
      expect(controller.selected!.timing!.speed, 8);
      expect(controller.selected!.timing!.endSpeed, 2);
      await tap(tester, findPunkGlyph(PunkGlyph.undo));
      expect(controller.selected!.timing!.speed, .5);
      await tap(tester, find.byTooltip('Swap start and end speeds'));
      expect(controller.selected!.timing!.speed, 2);
      expect(controller.selected!.timing!.endSpeed, .5);
      await tap(
        tester,
        find.descendant(
          of: find.byType(TimeChoices).last,
          matching: find.text('4×'),
        ),
      );
      expect(controller.selected!.timing!.endSpeed, 4);
      expect(
        find.text('1.8 s of gameplay becomes 0.6 s in your video'),
        findsOneWidget,
      );
      await controller.flush();
    },
  );

  testWidgets('Pause edits a position and hold without a second source edge', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert);
    await tap(tester, find.text('Pause'));
    expect(find.text('Pause at'), findsOneWidget);
    expect(find.text('Pause length'), findsOneWidget);
    expect(find.byType(EditableText), findsNWidgets(2));
    await tester.enterText(find.byType(EditableText).first, '2.500');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tap(tester, find.text('2 s'));
    expect(controller.selected!.start, const Duration(milliseconds: 2500));
    expect(controller.selected!.timing!.hold, const Duration(seconds: 2));
    expect(find.text('Adds 2 s to your video'), findsOneWidget);
    expect(find.text('Mute original audio'), findsNothing);
    await tap(tester, find.text('Preview edit'));
    expect(previews, 1);
    await controller.flush();
  });

  testWidgets(
    'freeze accepts exact hold times and repeats include the initial play',
    (tester) async {
      await load(tester);
      await tap(tester, find.text('Freeze & Skip'));
      await tap(tester, find.text('0.25 s'));
      expect(
        controller.selected!.timing!.hold,
        const Duration(milliseconds: 250),
      );
      await tester.enterText(find.byType(EditableText).last, '1.234');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        controller.selected!.timing!.hold,
        const Duration(milliseconds: 1234),
      );
      await tap(tester, findPunkGlyph(PunkGlyph.delete));
      await tap(tester, find.text('Stutter'));
      expect(find.text('8×'), findsNothing);
      await tap(tester, find.text('8 plays'));
      expect(controller.selected!.timing!.repeats, 8);
      expect(
        find.text('0.12 s of gameplay becomes 0.96 s in your video'),
        findsOneWidget,
      );
      await controller.flush();
    },
  );

  testWidgets(
    'mixed layer picker routes back to time and honors occupied spans',
    (tester) async {
      await load(tester);
      controller.add(
        start: Duration.zero,
        end: const Duration(seconds: 4),
        text: 'Heading',
      );
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.reverse),
        start: Duration.zero,
        end: controller.duration,
      );
      await tester.pumpAndSettle();
      await tap(tester, findPunkGlyph(PunkGlyph.duplicate));
      expect(controller.layers.length, 2);
      await tap(tester, find.byTooltip('Layers'));
      await tap(tester, find.textContaining('Heading'));
      expect(find.byType(CaptionDrawer), findsOneWidget);
      await tap(tester, find.byTooltip('Speed & Time'));
      await tap(tester, find.byTooltip('Layers'));
      await tap(tester, find.textContaining('Reverse · 00:'));
      expect(controller.selected!.isTime, isTrue);
      await controller.flush();
    },
  );

  testWidgets(
    'a narrow drawer keeps rate controls usable with reduced motion',
    (tester) async {
      await load(
        tester,
        width: 240,
        height: 460,
        scale: 1.5,
        reducedMotion: true,
      );
      expect(find.text('Time edits can’t overlap.'), findsOneWidget);
      expect(find.textContaining('Hover'), findsNothing);
      final sample = find.byType(TimeThumbnail).first;
      Focus.of(tester.element(sample)).requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.widget<TimeThumbnail>(sample).active, isFalse);
      await tap(tester, find.text('Speed Ramp'));
      final ease = findPunkGlyph(PunkGlyph.curveEaseInOut);
      await tester.ensureVisible(ease);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Ease In-Out'), findsOneWidget);
      Focus.of(tester.element(ease)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(find.text('Ease In-Out'), findsOneWidget);
      expect(controller.selected!.timing!.curve, SpeedCurve.easeInOut);
      expect(playback, 0);
      await tap(
        tester,
        find.descendant(
          of: find.byType(TimeChoices).first,
          matching: find.text('2×'),
        ),
      );
      expect(controller.selected!.timing!.speed, 2);
      expect(controller.selected!.timing!.curve, SpeedCurve.easeInOut);
      await tap(tester, find.text('Preview edit'));
      expect(previews, 1);
      await controller.flush();
    },
  );
}
