import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/app/ui/timecode.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_drawer.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_timeline.dart';
import 'package:pam_punk_studio/src/editor/time/playback_clock.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit_monitor.dart';
import 'package:pam_punk_studio/src/editor/time/time_map.dart';
import 'package:pam_punk_studio/src/editor/timeline_position.dart';
import 'package:pam_punk_studio/src/editor/timeline_window.dart';
import 'package:pam_punk_studio/src/media/frame_grid.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'punk_glyph_finder.dart';

const _duration = Duration(seconds: 10);

void main() {
  late CaptionController controller;
  late _Store store;
  final seeks = <Duration>[];
  // The zoomed view, when a test sets one. Bars pan it unless it is fixed.
  ValueNotifier<TimelineWindow>? view;

  Future<void> show(
    WidgetTester tester, {
    bool fields = false,
    bool enabled = true,
    double width = 702,
    double height = 180,
    Duration position = Duration.zero,
    ValueChanged<Caption>? onSelect,
    ValueChanged<Caption>? onInspect,
    ValueChanged<int>? onCheck,
    List<double>? Function(String)? soundPeaks,
    TimelineWindow? zoom,
    bool fixedView = false,
    bool showCut = false,
    Duration duration = _duration,
  }) async {
    seeks.clear();
    store = _Store();
    controller = CaptionController(store: store);
    addTearDown(controller.dispose);
    final zoomed = view = zoom == null ? null : ValueNotifier(zoom);
    if (zoomed != null) addTearDown(zoomed.dispose);
    await controller.open(
      VideoInfo(
        path: 'source.mp4',
        duration: duration,
        averageFrameRate: 30,
        hasAudio: false,
      ),
    );
    controller.add(
      text: 'Hello',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 6),
    );
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: Themes.dark,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              // The scrollbar strip comes on top of the track width.
              width: fields ? width : width + CaptionTimeline.scrollGutter,
              height: fields ? null : height,
              child: fields
                  ? ListenableBuilder(
                      listenable: controller,
                      builder: (_, _) => CaptionTimes(
                        controller: controller,
                        layer: controller.selected!,
                        onSeek: seeks.add,
                      ),
                    )
                  : ListenableBuilder(
                      listenable: Listenable.merge([controller, ?zoomed]),
                      builder: (_, _) {
                        final timeline = CaptionTimeline(
                          controller: controller,
                          duration: controller.timelineDuration,
                          position: position,
                          frameRate: 30,
                          selection: showCut
                              ? (
                                  start: controller.timeMap.start,
                                  end: controller.timeMap.timelineEnd,
                                )
                              : null,
                          enabled: enabled,
                          onSeek: seeks.add,
                          onSelect: onSelect,
                          onInspect: onInspect,
                          onCheck: onCheck,
                          soundPeaks: soundPeaks,
                          onPan: zoomed == null || fixedView
                              ? null
                              : (window) => zoomed.value = window,
                        );
                        if (zoomed == null) return timeline;
                        return TimelineViewport(
                          window: zoomed.value,
                          child: timeline,
                        );
                      },
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Offset at(WidgetTester tester, double seconds, {String row = 'Hello'}) {
    final box = tester.getRect(find.byType(CaptionTimeline));
    const gutter = CaptionTimeline.labelWidth;
    const inset = ClipTimeline.trackInset;
    final width = box.width - gutter - 2 * inset - CaptionTimeline.scrollGutter;
    final y = tester.getCenter(find.bySemanticsLabel('Select layer · $row')).dy;
    final window = view?.value;
    return Offset(
      box.left +
          gutter +
          inset +
          (window == null
              ? seconds *
                    width *
                    1000000 /
                    controller.timelineDuration.inMicroseconds
              : (seconds * 1000000 - window.start.inMicroseconds) *
                    width /
                    window.span.inMicroseconds),
      y,
    );
  }

  void effect(EffectKind kind, {int from = 2, int to = 6}) {
    controller.add(
      start: Duration(seconds: from),
      end: Duration(seconds: to),
      effect: kind,
    );
  }

  void sound({String id = 'pop'}) => controller.addSound(
    id: id,
    label: id == 'pop' ? 'Pop' : 'Bell',
    start: const Duration(seconds: 2),
    end: const Duration(seconds: 6),
    duration: const Duration(seconds: 5),
  );

  void addTiming(int from, int to, {TimeKind kind = TimeKind.reverse}) {
    expect(
      controller.addTime(
        timing: TimeEdit.defaults(kind),
        start: Duration(seconds: from),
        end: Duration(seconds: to),
      ),
      isTrue,
    );
  }

  testWidgets(
    'selecting a sticker keeps a playhead inside it and otherwise shows it after its entrance',
    (tester) async {
      const position = Duration(seconds: 3);
      await show(tester, position: position);
      controller.add(
        text: 'Star',
        stickerId: 'star',
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 6),
      );
      final sticker = controller.selected!;
      const later = Duration(seconds: 4);
      final fading = sticker.copyWith(
        entrance: CaptionMotion.fade,
        motionDuration: const Duration(milliseconds: 1500),
      );
      for (final (layer, expected) in [
        (sticker, position),
        (fading, position),
        (fading.copyWith(start: position), position),
        // The fade lasts half of the one-second layer.
        (
          fading.copyWith(end: position),
          sticker.start + const Duration(milliseconds: 500),
        ),
        (
          fading.copyWith(start: later),
          later + const Duration(milliseconds: 1000),
        ),
      ]) {
        controller.update(layer);
        await tester.pump();
        seeks.clear();
        // The row icon. The bar shows the same glyph.
        await tester.tap(findPunkGlyph(PunkGlyph.sticker).first);
        await tester.pump();
        expect(seeks, [expected]);
      }
      await controller.flush();
    },
  );

  testWidgets('the layer icon shares row selection and the title keeps focus', (
    tester,
  ) async {
    await show(tester);
    final layer = controller.selected!;
    controller.select(null);
    await tester.pump();
    // The row icon comes before the bar's glyph.
    final icon = findPunkGlyph(PunkGlyph.text).first;
    expect(
      find.ancestor(of: icon, matching: find.byType(InkWell)),
      findsNothing,
    );
    expect(
      find.ancestor(of: icon, matching: find.byType(Tooltip)),
      findsNothing,
    );
    await tester.tap(icon);
    await tester.pump();
    expect(controller.selected, layer);
    expect(seeks, [layer.start]);

    final title = find.bySemanticsLabel('Select layer · Hello');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      tester.getSemantics(title),
      isSemantics(
        isButton: true,
        isSelected: true,
        isFocused: true,
        hasTapAction: true,
      ),
    );
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      controller.select(null);
      await tester.pump();
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(controller.selected, layer);
    }
    await controller.flush();
  });

  testWidgets(
    'scrolling reveals every layer and only the checkbox marks it for grouping',
    (tester) async {
      final checked = <int>[];
      final inspected = <Caption>[];
      await show(
        tester,
        height: 72,
        onCheck: checked.add,
        onInspect: inspected.add,
      );
      final first = controller.selected!;
      for (var i = 0; i < 15; i++) {
        controller.add(
          text: 'Title $i',
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 2),
        );
      }
      final latest = controller.selected!;
      await tester.pumpAndSettle();
      final checkFirst = find.bySemanticsLabel('Group layer · Hello');
      expect(checkFirst.hitTestable(), findsNothing);
      await tester.scrollUntilVisible(checkFirst, 80);
      await tester.pumpAndSettle();
      final box = tester.getRect(checkFirst);
      expect(box.size, const Size.square(24));
      await tester.tap(find.byTooltip('Edit layer · Hello'));
      expect(inspected, [first]);
      expect(controller.selected, latest);
      await tester.tap(checkFirst);
      expect(checked, [first.id]);
      expect(controller.selected, latest);
      expect(seeks, isEmpty);
      await tester.tap(find.text('#1 · Hello'));
      await tester.pump();
      expect(controller.selected, first);
      expect(seeks, [first.start]);
      expect(checked, [first.id]);
      expect(inspected, [first]);
      controller.select(latest.id);
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Group layer · Title 14').hitTestable(),
        findsOneWidget,
      );
      expect(checkFirst.hitTestable(), findsNothing);
      await controller.flush();
    },
  );

  testWidgets('unassigned row space selects once and leaves the track alone', (
    tester,
  ) async {
    final chosen = <Caption>[];
    final checked = <int>[];
    await show(tester, onSelect: chosen.add, onCheck: checked.add);
    final layer = controller.selected!;
    final check = tester.getRect(find.bySemanticsLabel('Group layer · Hello'));
    final track = at(tester, 4);
    await tester.tapAt(check.centerRight + const Offset(2, 0));
    await tester.tapAt(track - const Offset(0, 17));
    expect(chosen, [layer, layer]);
    expect(checked, isEmpty);
    expect(seeks, isEmpty);

    // A click inside the selected bar seeks to that point, like the track.
    await tester.tapAt(track);
    await tester.tapAt(at(tester, 9));
    expect(chosen, [layer, layer]);
    expect(seeks, [const Duration(seconds: 4), const Duration(seconds: 9)]);
    await controller.flush();
  });

  testWidgets('only clipped names need a tooltip on the layer title', (
    tester,
  ) async {
    await show(tester);
    controller.update(controller.selected!.copyWith(text: 'Hi'));
    const name = 'This is fine';
    controller.add(
      text: name,
      stickerId: 'dumpster',
      start: Duration.zero,
      end: _duration,
    );
    await tester.pump();
    final short = find.text('#1 · Hi');
    final long = find.text('#2 · $name');
    expect(
      find.ancestor(of: short, matching: find.byType(Tooltip)),
      findsNothing,
    );
    // The sticker's wide bar shows its name, and the tooltip adds it again.
    expect(find.text(name), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(long));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    expect(find.text(name), findsNWidgets(2));
    await tester.tap(long);
    expect(seeks, [Duration.zero]);
    await controller.flush();
  });

  testWidgets(
    'empty track space scrubs on the filmstrip scale without selecting or moving a layer',
    (tester) async {
      await show(tester, height: 72);
      sound();
      final selected = controller.selected!;
      final before = controller.layers;
      await tester.pumpAndSettle();
      final origin = tester.getTopLeft(find.byType(CaptionTimeline));
      await tester.tapAt(origin + const Offset(643, 18));
      await tester.pump();
      expect(seeks.single, const Duration(seconds: 9));
      final scrub = await tester.startGesture(
        origin + const Offset(593, 18),
        kind: PointerDeviceKind.mouse,
      );
      await scrub.moveBy(const Offset(-50, 0));
      await scrub.moveBy(const Offset(-200, 0));
      await scrub.up();
      await tester.pump();
      expect(seeks.last, const Duration(seconds: 3));
      expect(controller.layers, before);
      expect(controller.selected, selected);
      await controller.flush();
    },
  );

  testWidgets(
    'a direct drag on another layer selects and edits only that row',
    (tester) async {
      await show(tester, height: 72);
      final title = controller.selected!;
      effect(EffectKind.fisheye);
      final effectLayer = controller.selected!;
      await tester.pumpAndSettle();
      final origin = tester.getTopLeft(find.byType(CaptionTimeline));
      // 184 px for labels, 9 px of filmstrip inset and 50 px per second.
      final body = origin + const Offset(393, 18);
      final drag = await tester.startGesture(body);
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      await drag.moveBy(const Offset(50, 0));
      await drag.up();
      await tester.pump();
      expect(controller.selected!.id, title.id);
      expect(controller.selected!.start, const Duration(seconds: 4));
      expect(controller.selected!.end, const Duration(seconds: 8));
      expect(controller.layers, contains(effectLayer));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      expect(controller.selected!.start, const Duration(microseconds: 3966667));
      controller.undo();
      controller.undo();
      await tester.pump();
      expect(controller.selected, title);
      await tester.dragFrom(
        origin + const Offset(493, 54),
        const Offset(50, 0),
      );
      await tester.pump();
      expect(controller.selected!.id, effectLayer.id);
      expect(controller.selected!.end, const Duration(seconds: 7));
      expect(controller.layers, contains(title));
      await controller.flush();
    },
  );

  for (final drag in [false, true]) {
    testWidgets(
      '${drag ? "Returning a drag to its start" : "A blocked key step"} keeps a title on the recording',
      (tester) async {
        await show(tester);
        controller.update(
          controller.selected!.copyWith(
            start: Duration.zero,
            end: const Duration(seconds: 1),
          ),
        );
        final title = controller.selected!;
        addTiming(3, 4);
        controller.select(title.id);
        await tester.pumpAndSettle();
        await tester.tap(find.bySemanticsLabel('Move text interval · Hello'));
        await tester.pump();
        final before = controller.historyRevision;
        if (drag) {
          final origin = at(tester, .5);
          final gesture = await tester.startGesture(origin);
          await gesture.moveTo(at(tester, 1));
          await tester.pump();
          expect(controller.selected!.start, const Duration(milliseconds: 500));
          await gesture.moveTo(origin);
          await tester.pump();
          await gesture.up();
        } else {
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
        }
        await tester.pump();
        expect(controller.selected, title);
        expect(controller.historyRevision, before);
        addTiming(0, 1, kind: TimeKind.replay);
        final layer = controller.layers.singleWhere((l) => l.id == title.id);
        expect(controller.timeMap.timelineSpans(layer), hasLength(2));
        await controller.flush();
      },
    );
  }

  testWidgets('returning a Speed Up edge preserves its exact recording end', (
    tester,
  ) async {
    await show(tester);
    controller.addTime(
      timing: const TimeEdit(kind: TimeKind.speedUp, speed: 4),
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 5),
    );
    await tester.pumpAndSettle();
    final before = controller.historyRevision;
    final origin = at(tester, 2, row: 'Speed Up');
    final drag = await tester.startGesture(origin);
    await drag.moveTo(at(tester, 2.5, row: 'Speed Up'));
    await tester.pump();
    expect(controller.selected!.end, greaterThan(const Duration(seconds: 5)));
    await drag.moveTo(origin);
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.selected!.end, const Duration(seconds: 5));
    expect(controller.historyRevision, before);
    await controller.flush();
  });

  testWidgets('returning an off-frame speed edge restores the exact pickup', (
    tester,
  ) async {
    await show(tester);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.speedUp),
      start: const Duration(seconds: 1),
      end: const Duration(milliseconds: 3020),
    );
    await tester.pumpAndSettle();
    final original = controller.layers;
    final revision = controller.historyRevision;
    final pickup = at(tester, 2.01, row: 'Speed Up');
    final drag = await tester.startGesture(pickup);
    await drag.moveBy(const Offset(35, 0));
    await tester.pump();
    expect(controller.layers, isNot(original));
    await drag.moveTo(pickup);
    await tester.pump();
    expect(controller.layers, original);
    await drag.up();
    expect(controller.historyRevision, revision);
    await controller.flush();
  });

  for (final (kind, original, contact) in [
    (TimeKind.slowMotion, 6.0, 8.0),
    (TimeKind.speedUp, 3.0, 3.5),
    (TimeKind.speedRamp, 3.6, 4.4),
  ]) {
    testWidgets('${kind.label} joins the actual neighboring recording edge', (
      tester,
    ) async {
      await show(tester, zoom: fullTimeline(_duration));
      controller.remove();
      addTiming(5, 6);
      // Even an inactive neighbor reserves its source interval.
      if (kind == TimeKind.speedRamp) {
        controller.update(controller.selected!.copyWith(bypassed: true));
      }
      final neighbor = controller.selected!;
      addTiming(7, 8, kind: TimeKind.replay);
      addTiming(2, 4, kind: kind);
      await tester.pumpAndSettle();
      Offset edge(double seconds) => at(tester, seconds, row: kind.label);
      final drag = await tester.startGesture(edge(original));
      final guide = find.textContaining('Snapped to Reverse');
      if (kind == TimeKind.slowMotion) {
        // The neighbor was here at pickup, but it has since moved.
        await drag.moveTo(edge(7));
        await tester.pump();
        expect(guide, findsNothing);
        expect(controller.selected!.end, const Duration(milliseconds: 4500));
      }
      await drag.moveTo(edge(contact - .05));
      await tester.pump();
      expect(controller.selected!.end, neighbor.start);
      expect(
        controller.selectionBounds()!.end,
        controller.timeMap.timelineSpans(neighbor).single.start,
      );
      expect(guide, findsOneWidget);
      await drag.moveTo(edge(contact + .5));
      await tester.pump();
      expect(controller.selected!.end, neighbor.start);
      expect(guide, findsNothing);
      expect(find.textContaining('Adjacent time edit'), findsOneWidget);
      await drag.up();
      await tester.pump();
      // Another grab must be able to leave contact inside the snap radius.
      final again = await tester.startGesture(edge(contact));
      await again.moveBy(const Offset(-5, 0));
      await again.up();
      expect(controller.selected!.end, lessThan(neighbor.start));
      await controller.flush();
    });
  }

  testWidgets('speed trim projects rippling titles and the end of the video', (
    tester,
  ) async {
    await show(tester, zoom: fullTimeline(const Duration(seconds: 20)));
    controller.remove();
    addTiming(2, 4, kind: TimeKind.slowMotion);
    final speed = controller.selected!;
    controller.add(
      text: 'Marker',
      start: const Duration(seconds: 7),
      end: const Duration(seconds: 8),
      outputTime: true,
    );
    controller.select(speed.id);
    await tester.pumpAndSettle();
    Offset edge(double seconds) => at(tester, seconds, row: 'Slow Motion');
    final drag = await tester.startGesture(edge(6));
    await drag.moveTo(edge(7));
    await tester.pump();
    expect(find.textContaining('Snapped to Marker'), findsNothing);
    await drag.moveTo(edge(7.9));
    await tester.pump();
    expect(find.textContaining('Snapped to Marker'), findsOneWidget);
    expect(controller.selectionBounds()!.end, controller.layers.last.start);
    await drag.moveTo(edge(12.1));
    await tester.pump();
    expect(find.textContaining('Snapped to the video end'), findsNothing);
    expect(controller.selected!.end, const Duration(milliseconds: 7050));
    await drag.moveTo(edge(17.9));
    await tester.pump();
    expect(find.textContaining('Snapped to the video end'), findsOneWidget);
    expect(controller.selected!.end, _duration);
    await drag.moveTo(edge(19));
    await tester.pump();
    expect(find.textContaining('End of recording'), findsOneWidget);
    await drag.up();
    await controller.flush();
  });

  for (final outputTime in [false, true]) {
    testWidgets(
      'a speed handle follows a fixed-length cue on the ${outputTime ? 'video' : 'recording'} clock',
      (tester) async {
        await show(tester, zoom: fullTimeline(_duration));
        controller.remove();
        addTiming(2, 4, kind: TimeKind.slowMotion);
        final speed = controller.selected!;
        final start = Duration(seconds: outputTime ? 7 : 5);
        controller.addSound(
          id: 'pop',
          label: 'Pop',
          start: start,
          end: start + const Duration(seconds: 1),
          duration: const Duration(seconds: 1),
          outputTime: outputTime,
        );
        controller.select(speed.id);
        await tester.pumpAndSettle();
        final drag = await tester.startGesture(
          at(tester, 6, row: 'Slow Motion'),
        );
        await drag.moveTo(at(tester, 8.9, row: 'Slow Motion'));
        await tester.pump();
        final cue = controller.timelineSpan(controller.layers.last);
        expect(cue.start, const Duration(seconds: 8));
        expect(cue.end, const Duration(seconds: 9));
        expect(controller.selectionBounds()!.end, cue.end);
        expect(find.textContaining('Snapped to Pop'), findsOneWidget);
        await drag.up();
        await controller.flush();
      },
    );
  }

  for (final (initial, finalRate, anchor, length) in [
    (.5, 2.0, 4, 1),
    (2.0, .5, 5, 1),
    (.5, 2.0, 4, 2),
  ]) {
    testWidgets(
      'a $initial to $finalRate ramp meets a moving ${length}s cue tail',
      (tester) async {
        await show(tester, zoom: fullTimeline(_duration), showCut: true);
        controller.remove();
        if (length == 2) {
          // The ramp can grow to 3 video seconds before the trailing margin.
          controller.setFraming(
            start: Duration.zero,
            end: const Duration(milliseconds: 5750),
            crop: null,
          );
        }
        controller.addTime(
          timing: TimeEdit(
            kind: TimeKind.speedRamp,
            speed: initial,
            endSpeed: finalRate,
          ),
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 4),
        );
        final speed = controller.selected!;
        controller.addSound(
          id: 'pop',
          label: 'Pop',
          start: Duration(seconds: anchor),
          end: Duration(seconds: anchor + length),
          duration: Duration(seconds: length),
        );
        controller.select(speed.id);
        await tester.pumpAndSettle();
        // In a 3 second ramp the cue starts 2 seconds in, at video time 4.
        // Stop 5 px short of contact to distinguish a snap from free trim.
        Offset edge(double time) => at(tester, time, row: 'Speed Ramp');
        final drag = await tester.startGesture(edge(3.6));
        await drag.moveTo(edge(4 + length - .1));
        await tester.pump();
        final cue = controller.timelineSpan(controller.layers.last);
        expect(cue.start, const Duration(seconds: 4));
        expect(controller.selectionBounds()!.end, cue.end);
        expect(find.textContaining('Snapped to Pop'), findsOneWidget);
        await drag.up();
        await controller.flush();
      },
    );
  }

  testWidgets('edge scrolling stops at a neighboring speed trim limit', (
    tester,
  ) async {
    const zoom = (
      start: Duration(seconds: 1),
      end: Duration(milliseconds: 3700),
    );
    await show(tester, zoom: zoom);
    addTiming(5, 6);
    addTiming(2, 4, kind: TimeKind.speedUp);
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(at(tester, 3, row: 'Speed Up'));
    await drag.moveTo(at(tester, 4, row: 'Speed Up'));
    await tester.pump();
    final held = controller.selected!;
    expect(held.end, const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 400));
    expect(view!.value, zoom);
    await drag.up();
    expect(controller.selected, held);
    await controller.flush();
  });

  testWidgets('a speed start stops at the previous edit or minimum length', (
    tester,
  ) async {
    await show(tester, zoom: fullTimeline(_duration));
    controller.remove();
    addTiming(1, 2);
    addTiming(3, 5, kind: TimeKind.speedUp);
    await tester.pumpAndSettle();
    Offset edge(double seconds) => at(tester, seconds, row: 'Speed Up');
    final drag = await tester.startGesture(edge(3));
    await drag.moveTo(edge(2.05));
    await tester.pump();
    expect(controller.selected!.start, const Duration(seconds: 2));
    expect(find.textContaining('Snapped to Reverse'), findsOneWidget);
    await drag.moveTo(edge(5.1));
    await tester.pump();
    expect(find.textContaining('Minimum length'), findsOneWidget);
    expect(controller.selected!.start, const Duration(microseconds: 4966667));
    await drag.up();
    await controller.flush();
  });

  testWidgets('speed contact keeps both margins at recording speed', (
    tester,
  ) async {
    await show(
      tester,
      zoom: fullTimeline(const Duration(seconds: 15)),
      showCut: true,
    );
    controller.remove();
    controller.setFraming(
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 6),
      crop: null,
    );
    addTiming(7, 8);
    addTiming(1, 4, kind: TimeKind.slowMotion);
    await tester.pumpAndSettle();
    Offset edge(double seconds) => at(tester, seconds, row: 'Slow Motion');
    final drag = await tester.startGesture(edge(6));
    await drag.moveTo(edge(8.1));
    await tester.pump();
    expect(find.textContaining('Snapped to the video end'), findsNothing);
    await drag.moveTo(edge(9.9));
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 6));
    expect(find.textContaining('Snapped to the video end'), findsOneWidget);
    await drag.moveTo(edge(10.9));
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 7));
    expect(find.textContaining('Snapped to Reverse'), findsOneWidget);
    await drag.up();
    await controller.flush();
  });

  testWidgets('Alt at release can still free a stationary speed handle', (
    tester,
  ) async {
    await show(tester, position: const Duration(seconds: 4));
    addTiming(2, 4, kind: TimeKind.speedUp);
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(at(tester, 3, row: 'Speed Up'));
    await drag.moveTo(at(tester, 4.1, row: 'Speed Up'));
    await tester.pump();
    expect(find.textContaining('Snapped to the playhead'), findsOneWidget);
    expect(controller.selected!.end, const Duration(seconds: 6));
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    expect(controller.selected!.end, const Duration(milliseconds: 6200));
    await controller.flush();
  });

  testWidgets('a group step announces the shortened slow motion across '
      'the trim edge', (tester) async {
    await show(tester, height: 240);
    controller.setFraming(
      start: Duration.zero,
      end: const Duration(seconds: 6),
      crop: null,
    );
    final title = controller.selected!;
    expect(
      controller.addPreset('Slow', [
        title.copyWith(
          text: 'Slow Motion',
          timing: TimeEdit.defaults(TimeKind.slowMotion),
        ),
        title.copyWith(text: 'Inside', end: const Duration(seconds: 3)),
      ]),
      isTrue,
    );
    await tester.pumpAndSettle();
    final bar = find.bySemanticsLabel('Move group · Slow');
    await tester.tap(bar);
    await tester.pumpAndSettle();
    final next = tester.getSemantics(bar).increasedValue;
    expect(next, isNotEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(controller.timelineGroupBounds!.end, const Duration(seconds: 10));
    expect(tester.getSemantics(bar).value, next);
    await controller.flush();
  });

  testWidgets('dragging the only time edit out of the cut keeps the '
      'original frame grid through release', (tester) async {
    await show(tester);
    Duration ms(int value) => Duration(milliseconds: value);
    controller.setFraming(start: ms(1017), end: _duration, crop: null);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.reverse),
      start: ms(2000),
      end: ms(2500),
    );
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    final drag = await tester.startGesture(at(tester, 2.25, row: 'Reverse'));
    await drag.moveTo(at(tester, .77, row: 'Reverse'));
    await tester.pump();
    expect(controller.selected!.end, ms(1017));
    expect(controller.timeMap.plan, isNull);
    await drag.up();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pumpAndSettle();
    expect(controller.selected!.end, ms(1017));
    expect(controller.timeMap.plan, isNull);
    await controller.flush();
  });

  testWidgets('a group drag stops at a pause and identifies its interval', (
    tester,
  ) async {
    await show(tester, height: 240);
    final title = controller.selected!;
    addTiming(4, 5, kind: TimeKind.pause);
    final timing = controller.selected!;
    expect(
      controller.addPreset('Reaction', [
        timing.copyWith(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 3),
        ),
        title.copyWith(text: 'Headline', end: const Duration(seconds: 3)),
      ]),
      isTrue,
    );
    await tester.pumpAndSettle();
    final group = find.bySemanticsLabel('Move group · Reaction');
    final drag = await tester.startGesture(tester.getCenter(group));
    await drag.moveBy(const Offset(100, 0));
    await tester.pump();
    // The group stops flush against the pause and says why while dragging.
    expect(controller.groupBounds?.start, const Duration(seconds: 3));
    expect(find.textContaining('00:04.000 to 00:05.000'), findsOneWidget);
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.groupBounds?.start, const Duration(seconds: 3));
    expect(find.textContaining('00:04.000 to 00:05.000'), findsOneWidget);
    await controller.flush();
  });

  testWidgets('drag readouts and conflicts count from the start of the cut', (
    tester,
  ) async {
    await show(tester, height: 240);
    final title = controller.selected!;
    controller.setFraming(
      start: const Duration(seconds: 1),
      end: _duration,
      crop: null,
    );
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.bySemanticsLabel('Text start · Hello')).value,
      '00:01.000',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel('Text end · Hello')).value,
      '00:05.000',
    );
    final drag = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Move text interval · Hello')),
    );
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    final moved = controller.timelineSpan(controller.selected!);
    expect(moved.start, greaterThan(const Duration(seconds: 2)));
    String video(Duration t) => timecode(t - const Duration(seconds: 1));
    expect(
      find.text('${video(moved.start)} – ${video(moved.end)} · 4 s'),
      findsOneWidget,
    );
    await drag.up();
    await tester.pumpAndSettle();
    controller.undo();

    addTiming(4, 5, kind: TimeKind.pause);
    final timing = controller.selected!;
    expect(
      controller.addPreset('Reaction', [
        timing.copyWith(
          timing: TimeEdit.defaults(TimeKind.reverse),
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 3),
        ),
        title.copyWith(text: 'Headline', end: const Duration(seconds: 3)),
      ]),
      isTrue,
    );
    await tester.pumpAndSettle();
    final group = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Move group · Reaction')),
    );
    await group.moveBy(const Offset(100, 0));
    await group.up();
    await tester.pumpAndSettle();
    // The group stops flush against the pause and names it on the video
    // clock.
    expect(controller.groupBounds?.start, const Duration(seconds: 3));
    expect(find.textContaining('00:03.000 to 00:04.000'), findsOneWidget);
    await controller.flush();
  });

  testWidgets(
    'a group with a time edit never jumps across the next time edit',
    (tester) async {
      await show(tester, height: 240);
      expect(
        controller.addPreset('Combo', [
          const Caption(
            id: 0,
            text: 'Reverse',
            start: Duration(seconds: 2),
            end: Duration(seconds: 3),
            timing: TimeEdit(kind: TimeKind.reverse),
          ),
          const Caption(
            id: 0,
            text: 'Headline',
            start: Duration(seconds: 2),
            end: Duration(seconds: 3),
          ),
        ]),
        isTrue,
      );
      addTiming(5, 6, kind: TimeKind.slowMotion);
      final slow = controller.selected!;
      Caption reverse() => controller.layers.firstWhere(
        (l) => l.groupName == 'Combo' && l.isTime,
      );
      controller.select(reverse().id);
      await tester.pumpAndSettle();
      final start = tester.getCenter(
        find.bySemanticsLabel('Move group · Combo'),
      );
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      final perSecond =
          at(tester, 1, row: 'Hello').dx - at(tester, 0, row: 'Hello').dx;
      final starts = <Duration>[];
      // Sweep six seconds to the right, across the slow motion.
      for (var i = 1; i <= 24; i++) {
        await drag.moveTo(start + Offset(i * .25 * perSecond, 0));
        await tester.pump();
        starts.add(reverse().start);
      }
      await drag.up();
      await tester.pump();
      expect(reverse().end, slow.start, reason: 'Reverse starts: $starts');
      final bar = find.bySemanticsLabel('Move group · Combo');
      expect(tester.getSemantics(bar).increasedValue, isEmpty);
      for (final (i, value) in starts.indexed.skip(1)) {
        expect(value, greaterThanOrEqualTo(starts[i - 1]));
      }
      // Half speed shows the second of slow motion for two seconds.
      expect(find.textContaining('00:05.000 to 00:07.000'), findsOneWidget);
      await controller.flush();
    },
  );

  testWidgets(
    'a collapsed group moves as one interval and undo restores all offsets',
    (tester) async {
      await show(tester, height: 144);
      final title = controller.selected!;
      controller.addPreset('Greeting', [
        title.copyWith(text: 'Hello again', end: const Duration(seconds: 3)),
        title.copyWith(text: 'World', start: const Duration(seconds: 4)),
      ]);
      final before = controller.layers;
      final member = controller.selectedGroup.last;
      controller.select(title.id);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Select layer · World'), findsOneWidget);
      await tester.tap(find.byTooltip('Collapse group · Greeting'));
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Select layer · World'), findsNothing);
      expect(controller.selected, title);
      await tester.tap(find.bySemanticsLabel('Select group · Greeting'));
      await tester.pumpAndSettle();
      expect(controller.selected!.groupName, 'Greeting');
      expect(find.byTooltip('Expand group · Greeting'), findsOneWidget);
      final group = find.bySemanticsLabel('Move group · Greeting');
      final drag = await tester.startGesture(tester.getCenter(group));
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      await drag.moveBy(const Offset(50, 0));
      await drag.up();
      await tester.pump();
      expect(find.byTooltip('Expand group · Greeting'), findsOneWidget);
      expect(controller.groupBounds, const (
        start: Duration(seconds: 4),
        end: Duration(seconds: 8),
      ));
      expect(controller.selectedGroup.last.start, const Duration(seconds: 6));
      expect(controller.layers, contains(title));
      controller.undo();
      await tester.pump();
      expect(controller.layers, before);
      controller.select(member.id);
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Select layer · World'), findsOneWidget);
      expect(find.byTooltip('Collapse group · Greeting'), findsOneWidget);
      await controller.flush();
    },
  );

  testWidgets(
    'nonadjacent group members show the foreground order across reordering and undo',
    (tester) async {
      await show(tester);
      final first = controller.selected!;
      sound();
      for (final title in ['Middle', 'Top']) {
        controller.add(text: title, start: first.start, end: first.end);
      }
      controller.groupLayers({first.id, controller.selected!.id}, 'Pair');
      controller.select(first.id);
      await tester.pumpAndSettle();
      expect(find.text('#1 · Hello'), findsOneWidget);
      expect(find.text('#2 · Middle'), findsOneWidget);
      expect(find.text('#3 · Top'), findsOneWidget);
      // Sounds have no stacking number.
      expect(find.bySemanticsLabel('Select layer · Pop'), findsOneWidget);
      expect(find.textContaining('· Pop'), findsNothing);
      controller.moveForward();
      await tester.pump();
      expect(find.text('#2 · Hello'), findsOneWidget);
      expect(find.text('#1 · Middle'), findsOneWidget);
      controller.undo();
      await tester.pump();
      expect(find.text('#1 · Hello'), findsOneWidget);
      await controller.flush();
    },
  );

  testWidgets(
    'undo during a group drag survives pointer release and remains redoable',
    (tester) async {
      await show(tester, height: 144);
      final title = controller.selected!;
      controller.addPreset('Intro', [
        title.copyWith(text: 'First', end: const Duration(seconds: 3)),
        title.copyWith(text: 'Second', start: const Duration(seconds: 4)),
      ]);
      await tester.pumpAndSettle();
      final before = controller.layers;
      final group = find.bySemanticsLabel('Move group · Intro');
      final drag = await tester.startGesture(
        tester.getCenter(group),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(controller.groupBounds?.start, const Duration(seconds: 3));
      controller.undo();
      await tester.pump();
      expect(controller.layers, before);
      await drag.up();
      await tester.pump();
      expect(controller.layers, before);
      expect(controller.canRedo, isTrue);
      controller.redo();
      expect(controller.groupBounds?.start, const Duration(seconds: 3));
      await controller.flush();
    },
  );

  testWidgets(
    'a waveform keeps keyboard focus while its interval moves, Escape cancels the drag',
    (tester) async {
      await show(
        tester,
        height: 72,
        soundPeaks: (_) => const [.2, 1, .3, .2, .8],
      );
      sound();
      final pop = controller.selected!;
      await tester.pumpAndSettle();
      final waveform = find.byKey(ValueKey(('sound-waveform', pop.id)));
      final drag = await tester.startGesture(
        tester.getCenter(waveform),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(50, 0));
      await tester.pump();
      expect(controller.selected!.start, const Duration(seconds: 3));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await drag.up();
      await tester.pump();
      expect(controller.selected, pop);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controller.selected!.start, const Duration(microseconds: 2033333));
      expect(waveform, findsOneWidget);
      await controller.flush();
    },
  );

  testWidgets('a one-frame layer near the last pixel needs only one seek', (
    tester,
  ) async {
    await show(tester, height: 72);
    final title = controller.selected!;
    const start = Duration(microseconds: 9966667);
    controller.add(start: start, end: _duration, text: 'Flash');
    final flash = controller.selected!;
    controller.select(title.id);
    await tester.pump();
    final origin = tester.getTopLeft(find.byType(CaptionTimeline));
    await tester.tapAt(origin + const Offset(692.5, 18));
    await tester.pump();
    expect(controller.selected, flash);
    expect(seeks, [start]);
    await controller.flush();
  });

  void watchTimePreviews({required bool editingTime}) {
    final monitor = TimeEditMonitor();
    var enabled = false;
    void changed() => monitor.update(
      controller,
      enabled: enabled,
      editingTime: editingTime,
      refresh: () => fail('The handle already supplies the preview position'),
      preview: (bar, play, adjust) => seeks.add(bar.start),
    );
    changed();
    enabled = true;
    controller.addListener(changed);
  }

  testWidgets(
    'changing a time edit outside the cut keeps the playhead in the margin',
    (tester) async {
      await show(tester, height: 240);
      addTiming(2, 3, kind: TimeKind.slowMotion);
      expect(
        controller.addTime(
          timing: TimeEdit.defaults(TimeKind.replay),
          start: const Duration(seconds: 7),
          end: const Duration(seconds: 8),
        ),
        isTrue,
      );
      final replay = controller.selected!;
      controller.setFraming(
        start: Duration.zero,
        end: const Duration(seconds: 6),
        crop: null,
      );
      controller.select(replay.id);
      final monitor = TimeEditMonitor();
      final previews = <TimeSection>[];
      var refreshes = 0;
      void changed() => monitor.update(
        controller,
        enabled: true,
        editingTime: true,
        refresh: () => refreshes++,
        preview: (bar, play, adjust) => previews.add(bar),
      );
      changed();
      previews.clear();
      refreshes = 0;
      controller.addListener(changed);
      controller.update(
        replay.copyWith(timing: replay.timing!.copyWith(repeats: 3)),
      );
      expect(previews, isEmpty);
      expect(refreshes, 1);
      // An edit that starts before the cut previews only its part inside.
      controller.removeListener(changed);
      controller.select(controller.layers.first.id);
      controller.setFraming(
        start: const Duration(milliseconds: 2500),
        end: const Duration(seconds: 6),
        crop: null,
      );
      changed();
      controller.addListener(changed);
      final slow = controller.selected!;
      controller.update(
        slow.copyWith(timing: slow.timing!.copyWith(speed: .25)),
      );
      final map = controller.timeMap;
      expect(previews.single.start, map.start);
      expect(previews.single.end, const Duration(milliseconds: 4500));
      expect(previews.single.end, lessThanOrEqualTo(map.timelineEnd));
      previews.clear();
      controller.update(controller.selected!.copyWith(bypassed: true));
      expect(previews, isEmpty);
      expect(refreshes, 2);
      await controller.flush();
    },
  );

  for (final editingTime in [true, false]) {
    testWidgets(
      'resizing Slow Motion after Pause only previews the moving edge, inspector=$editingTime',
      (tester) async {
        await show(tester, height: 240);
        final title = controller.selected!;
        addTiming(1, 2, kind: TimeKind.slowMotion);
        controller.addTime(
          timing: const TimeEdit(
            kind: TimeKind.pause,
            hold: Duration(milliseconds: 1800),
          ),
          start: const Duration(seconds: 2),
          end: const Duration(microseconds: 2000001),
        );
        controller.addTime(
          timing: TimeEdit.defaults(TimeKind.slowMotion),
          start: const Duration(microseconds: 2000001),
          end: const Duration(microseconds: 3000001),
        );
        final slow = controller.selected!;
        if (editingTime) controller.select(title.id);
        watchTimePreviews(editingTime: editingTime);
        await tester.pumpAndSettle();
        final handles = find.bySemanticsLabel('Time edit end · Slow Motion');
        Offset rightEdge() {
          final a = tester.getCenter(handles.first);
          final b = tester.getCenter(handles.last);
          return a.dx > b.dx ? a : b;
        }

        void expectEdge() {
          final bar = controller.timelineSpan(controller.selected!);
          expect(seeks, hasLength(1));
          expect(seeks.single, lessThan(bar.end));
          expect(
            bar.end - seeks.single,
            lessThanOrEqualTo(const Duration(microseconds: 33334)),
          );
          seeks.clear();
        }

        final drag = await tester.startGesture(rightEdge());
        for (final dx in [12.0, 17.0, -9.0, -12.0]) {
          await drag.moveBy(Offset(dx, 0));
          await tester.pump();
          expectEdge();
        }
        await drag.up();
        await tester.pump();
        expect(controller.selected!.id, slow.id);
        expect(seeks, isEmpty);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expectEdge();
        final resized = controller.selected;
        final cancel = await tester.startGesture(rightEdge());
        await cancel.moveBy(const Offset(-12, 0));
        await tester.pump();
        expectEdge();
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await cancel.up();
        await tester.pump();
        expect(controller.selected, resized);
        expectEdge();
        if (editingTime) {
          // A speed slider also uses a gesture but has no handle seek of its own.
          controller.beginGesture();
          controller.update(
            slow.copyWith(
              end: resized!.end,
              timing: slow.timing!.copyWith(speed: .25),
            ),
          );
          controller.endGesture();
          expect(seeks, [const Duration(microseconds: 4800001)]);
        }
        await controller.flush();
      },
    );
  }

  Caption pauseBetweenSlows({double before = .5, double after = .5}) {
    const start = Duration(seconds: 2);
    final resume = start + TimeKind.pause.duration;
    expect(
      controller.addTime(
        timing: TimeEdit(kind: TimeKind.slowMotion, speed: before),
        start: const Duration(seconds: 1),
        end: start,
      ),
      isTrue,
    );
    expect(
      controller.addTime(
        timing: TimeEdit(kind: TimeKind.slowMotion, speed: after),
        start: resume,
        end: resume + const Duration(seconds: 1),
      ),
      isTrue,
    );
    expect(
      controller.addTime(
        timing: const TimeEdit(
          kind: TimeKind.pause,
          hold: Duration(seconds: 2),
        ),
        start: start,
        end: resume,
      ),
      isTrue,
    );
    return controller.selected!;
  }

  testWidgets('moving Pause rolls both slow motions in one undo step', (
    tester,
  ) async {
    await show(tester, height: 260);
    final pause = pauseBetweenSlows();
    final original = controller.layers;
    final duration = controller.timelineDuration;
    await tester.pump();
    // The two seconds of Pause sit between two seconds of slow motion
    // on either side. Drag back across the original frame, then forward.
    final drag = await tester.startGesture(at(tester, 4, row: 'Pause'));
    await drag.moveTo(at(tester, 3.5, row: 'Pause'));
    await tester.pump();
    expect(controller.selected!.start, const Duration(milliseconds: 1750));
    await drag.moveTo(at(tester, 4.5, row: 'Pause'));
    await tester.pump();
    await drag.up();
    await tester.pump();

    final moved = controller.selected!;
    expect(moved.id, pause.id);
    expect(moved.start, const Duration(milliseconds: 2250));
    expect(moved.end, moved.start + TimeKind.pause.duration);
    expect(moved.timing, pause.timing);
    final edits = controller.layers.where((l) => l.isTime);
    expect(edits.first, original.first.copyWith(end: moved.start));
    expect(edits.last, original[2].copyWith(start: moved.end));
    expect(controller.timelineDuration, duration);
    expect(seeks.last, const Duration(milliseconds: 3500));
    expect(controller.timeMap.timelineSource(seeks.last), moved.start);
    controller.undo();
    expect(controller.layers, original);
    controller.redo();
    expect(controller.selected, moved);
    await controller.flush();
  });

  testWidgets(
    'rolling Pause leaves a sticker and a sound on the result clock',
    (tester) async {
      await show(tester, height: 300);
      final pause = pauseBetweenSlows(after: .25);
      controller.add(
        text: 'Star',
        stickerId: 'star',
        start: const Duration(milliseconds: 3200),
        end: const Duration(milliseconds: 4400),
        outputTime: true,
      );
      final sticker = controller.selected!;
      controller.addSoundAt(
        id: 'pop',
        label: 'Pop',
        duration: const Duration(milliseconds: 3200),
        at: const Duration(milliseconds: 3800),
      );
      final sound = controller.selected!;
      controller.select(pause.id);
      await tester.pump();
      final duration = controller.timelineDuration;
      final drag = await tester.startGesture(at(tester, 4, row: 'Pause'));
      await drag.moveTo(at(tester, 4.5, row: 'Pause'));
      await tester.pump();
      await drag.up();
      await tester.pump();
      // 250 ms of recording moves from 0.25x to 0.5x.
      expect(
        controller.timelineDuration,
        duration - const Duration(milliseconds: 500),
      );
      expect(controller.layers, containsAll([sticker, sound]));
      await controller.flush();
    },
  );

  testWidgets(
    'Pause releases touching edges on a small drag and still snaps elsewhere',
    (tester) async {
      await show(tester, height: 300);
      final pause = pauseBetweenSlows();
      controller.add(
        text: 'Aligned',
        start: const Duration(seconds: 3),
        end: const Duration(seconds: 5),
        outputTime: true,
      );
      controller.add(
        text: 'Target',
        start: const Duration(milliseconds: 5600),
        end: const Duration(seconds: 7),
        outputTime: true,
      );
      controller.select(pause.id);
      await tester.pump();
      final middle = await tester.startGesture(at(tester, 4, row: 'Pause'));
      await middle.moveBy(const Offset(-5, 0));
      await tester.pump();
      expect(controller.selected!.start, lessThan(pause.start));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await middle.up();
      await tester.pump();
      expect(controller.selected, pause);

      final edge = at(tester, 5, row: 'Pause');
      final nearTarget = at(tester, 5.5, row: 'Pause');
      final resize = await tester.startGesture(edge);
      await resize.moveBy(const Offset(5, 0));
      await tester.pump();
      expect(
        controller.selected!.timing!.hold,
        greaterThan(pause.timing!.hold),
      );
      await resize.moveTo(nearTarget);
      await tester.pump();
      await resize.up();
      expect(controller.selected!.start, pause.start);
      expect(
        controller.selected!.timing!.hold,
        const Duration(milliseconds: 2600),
      );
      await controller.flush();
    },
  );

  testWidgets('a short Pause cannot snap its right grip to its own start', (
    tester,
  ) async {
    await show(tester, height: 260);
    final pause = pauseBetweenSlows();
    const hold = Duration(milliseconds: 100);
    controller.update(
      pause.copyWith(timing: pause.timing!.copyWith(hold: hold)),
    );
    await tester.pumpAndSettle();
    final drag = await tester.startGesture(at(tester, 3.1, row: 'Pause'));
    await drag.moveBy(const Offset(3.5, 0));
    await tester.pump();
    await drag.up();
    expect(controller.selected!.timing!.hold, greaterThan(hold));
    await controller.flush();
  });

  testWidgets(
    'rolling back to a short trimmed neighbor restores the exact cut',
    (tester) async {
      await show(tester, height: 260);
      pauseBetweenSlows();
      controller.setFraming(
        start: const Duration(milliseconds: 1992),
        end: const Duration(seconds: 6),
        crop: null,
      );
      final original = controller.layers;
      await tester.pumpAndSettle();
      final origin = at(tester, 3.008, row: 'Pause');
      final drag = await tester.startGesture(origin);
      await drag.moveBy(const Offset(40, 0));
      await tester.pump();
      expect(controller.layers, isNot(original));
      await drag.moveTo(origin);
      await tester.pump();
      await drag.up();
      expect(controller.layers, original);
      await controller.flush();
    },
  );

  testWidgets('dragging Pause resizes the hold without moving its anchor', (
    tester,
  ) async {
    await show(tester);
    const start = Duration(seconds: 3);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.pause),
      start: start,
      end: start + const Duration(microseconds: 1),
    );
    final original = controller.selected!;
    await tester.pump();
    final edge = at(tester, 4, row: 'Pause');
    final longer = at(tester, 6, row: 'Pause');
    final drag = await tester.startGesture(edge);
    await drag.moveTo(Offset.lerp(edge, longer, .5)!);
    await tester.pump();
    await drag.moveTo(longer);
    await tester.pump();
    await drag.up();
    await tester.pump();
    expect(controller.selected!.start, start);
    expect(controller.selected!.end, original.end);
    expect(controller.selected!.timing!.hold, const Duration(seconds: 3));
    expect(controller.timelineDuration, const Duration(seconds: 13));
    expect(seeks.last, const Duration(microseconds: 5966667));
    controller.undo();
    expect(controller.selected, original);
    await controller.flush();
  });

  testWidgets('a slow end in the margin announces the step that it takes', (
    tester,
  ) async {
    await show(tester);
    addTiming(2, 8, kind: TimeKind.slowMotion);
    controller.setFraming(
      start: Duration.zero,
      end: const Duration(seconds: 6),
      crop: null,
    );
    await tester.pumpAndSettle();
    final edge = find.bySemanticsLabel('Time edit end · Slow Motion');
    await tester.tap(edge);
    await tester.pumpAndSettle();
    // Four seconds in the cut double. The last two seconds play normally.
    expect(tester.getSemantics(edge).value, '00:12.000');
    final announced = tester.getSemantics(edge).decreasedValue;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(controller.selected!.end, const Duration(microseconds: 7966667));
    expect(tester.getSemantics(edge).value, '00:11.966');
    expect(announced, tester.getSemantics(edge).value);
    await controller.flush();
  });

  testWidgets('slow motion resizes at normal speed outside the cut', (
    tester,
  ) async {
    await show(tester);
    addTiming(2, 8, kind: TimeKind.slowMotion);
    controller.setFraming(
      start: Duration.zero,
      end: const Duration(seconds: 6),
      crop: null,
    );
    await tester.pump();
    // The four seconds in the cut play for eight. The two outside it
    // stay at normal speed, so the edge starts at 12 on the ruler.
    Offset edge(double seconds) => at(tester, seconds, row: 'Slow Motion');
    final drag = await tester.startGesture(edge(12));
    final inside = edge(9);
    await drag.moveTo(edge(11));
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 7));
    await drag.moveTo(inside);
    await drag.up();
    await tester.pump();
    expect(controller.selected!.end, const Duration(milliseconds: 5500));
    await controller.flush();
  });

  testWidgets('time edit moves and both edges stop at adjacent source cuts', (
    tester,
  ) async {
    await show(tester);
    addTiming(0, 2);
    addTiming(8, 10);
    addTiming(3, 5, kind: TimeKind.speedRamp);
    final edit = controller.selected!;
    await tester.pump();
    expect(
      find.bySemanticsLabel('Time edit start · Speed Ramp'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Time edit end · Speed Ramp'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Move time edit · Speed Ramp'),
      findsOneWidget,
    );
    Future<void> drag(double from, double to) async {
      final gesture = await tester.startGesture(
        at(tester, from, row: 'Speed Ramp'),
      );
      await gesture.moveTo(at(tester, to, row: 'Speed Ramp'));
      await gesture.up();
      await tester.pump();
    }

    await drag(3, 0);
    expect(controller.selected!.start, const Duration(seconds: 2));
    await drag(4.4, 9);
    expect(controller.selected!.end, const Duration(seconds: 8));
    expect(seeks.last, const Duration(microseconds: 6766667));
    controller.undo();
    controller.undo();
    await tester.pump();
    expect(controller.selected, edit);
    await drag(4, 9);
    expect(controller.selected!.start, const Duration(seconds: 6));
    expect(controller.selected!.end, const Duration(seconds: 8));
    await drag(6.8, 0);
    expect(controller.selected!.start, const Duration(seconds: 2));
    expect(controller.selected!.end, const Duration(seconds: 4));
    expect(controller.selected!.timing, edit.timing);
    await controller.flush();
  });

  testWidgets('timecode entry rejects overlaps and accepts exact adjacency', (
    tester,
  ) async {
    await show(tester, fields: true, width: 190);
    addTiming(0, 2);
    addTiming(8, 10);
    addTiming(3, 5, kind: TimeKind.stutter);
    watchTimePreviews(editingTime: true);
    await tester.pump();
    Future<void> submit(Finder field, String time) async {
      await tester.enterText(field, time);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('Exact frames in the recording'));
    await tester.pumpAndSettle();
    final start = _field('Start in recording');
    final end = _field('End in recording');
    await submit(start, '1.999999');
    expect(find.textContaining('Enter a time between'), findsOneWidget);
    await submit(start, '2.125001');
    expect(controller.selected!.start, const Duration(microseconds: 2125001));
    await submit(end, '8.000001');
    expect(find.textContaining('Enter a time between'), findsOneWidget);
    await submit(end, '8');
    expect(controller.selected!.end, const Duration(seconds: 8));
    expect(seeks, [
      controller.selected!.start,
      const Duration(milliseconds: 25600),
    ]);
    await controller.flush();
  });

  testWidgets(
    'a time edit moves to a start typed from the ruler and keeps its footage',
    (tester) async {
      await show(tester, fields: true, width: 320);
      // The cut starts at 0.5 s. Slow Motion over 1-2 s adds one second.
      controller.setFraming(
        start: const Duration(milliseconds: 500),
        end: _duration,
        crop: null,
      );
      addTiming(1, 2, kind: TimeKind.slowMotion);
      addTiming(5, 7, kind: TimeKind.speedUp);
      await tester.pumpAndSettle();
      final start = _field('Start');
      expect(_text(tester, start), '00:05.500');
      expect(find.text('Start in recording'), findsNothing);

      // The creator reads 0:05 on the ruler and wants the edit to begin there.
      await tester.enterText(start, '5');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final moved = controller.selected!;
      expect(
        controller.timelineSpan(moved).start,
        const Duration(seconds: 5, milliseconds: 500),
      );
      expect(moved.start, const Duration(milliseconds: 4500));
      expect(moved.end - moved.start, const Duration(seconds: 2));
      expect(seeks.last, controller.timelineSpan(moved).start);
      expect(_text(tester, start), '00:05.000');

      // The slowed section ends at 2.5 s on the video. An earlier start is
      // inside it and is rejected. Its exact end is accepted.
      await tester.enterText(start, '2.4');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        find.text('Enter a time between 00:02.500 and 00:08.500.'),
        findsOneWidget,
      );
      await tester.enterText(start, '2.5');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.selected!.start, const Duration(seconds: 2));
      expect(_text(tester, start), '00:02.500');
      await controller.flush();
    },
  );

  testWidgets('text times count from the start of the cut', (tester) async {
    await show(tester, fields: true, width: 320);
    controller.setFraming(
      start: const Duration(milliseconds: 1500),
      end: _duration,
      crop: null,
    );
    await tester.pumpAndSettle();
    final start = _field('Text start');
    final end = _field('Text end');
    expect(_text(tester, start), '00:00.500');
    expect(_text(tester, end), '00:04.500');

    await tester.enterText(start, '-0.5');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.selected!.start, const Duration(seconds: 1));
    expect(_text(tester, start), '-00:00.500');

    await tester.enterText(end, '3');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.selected!.end, const Duration(milliseconds: 4500));

    await tester.enterText(end, '9');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a time between -00:00.466 and 00:08.500.'),
      findsOneWidget,
    );

    // The layer picker names the same start.
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        theme: Themes.dark,
        home: Scaffold(
          body: LayerPicker(controller: controller, onSelect: (_) {}),
        ),
      ),
    );
    expect(find.text('#1 · Hello · -00:00.500'), findsOneWidget);
    await controller.flush();
  });

  testWidgets('dragging the second replay occurrence edits every occurrence', (
    tester,
  ) async {
    await show(tester);
    // Saved on the recording clock, so the text appears in both plays.
    final original = controller.selected!;
    addTiming(1, 7, kind: TimeKind.replay);
    await tester.pump();
    expect(find.bySemanticsLabel('Text end · Hello'), findsNWidgets(2));
    final finish = at(tester, 10);
    final drag = await tester.startGesture(at(tester, 12));
    await drag.moveTo(at(tester, 11));
    await tester.pump();
    await drag.moveTo(finish);
    await drag.up();
    await tester.pump();
    expect(controller.gestureActive, isFalse);
    final layer = controller.selected!;
    expect(controller.layers.where((l) => l.isText), [layer]);
    expect(layer.id, original.id);
    expect(layer.outputTime, isFalse);
    expect(layer.start, original.start);
    expect(layer.end, const Duration(seconds: 4));
    expect(controller.selection.span, 1);
    expect(controller.timelineSpan(layer).start, const Duration(seconds: 8));
    expect(controller.timelineSpan(layer).end, const Duration(seconds: 10));
    expect(
      [for (final span in controller.timeMap.timelineSpans(layer)) span.end],
      [const Duration(seconds: 4), const Duration(seconds: 10)],
    );
    controller.undo();
    expect(controller.layers.where((l) => l.isText), [original]);
    await controller.flush();
  });

  testWidgets(
    'selecting one play of a repeated layer selects all of them for delete and duplicate',
    (tester) async {
      await show(tester);
      final original = controller.selected!;
      addTiming(1, 7, kind: TimeKind.replay);
      controller.select(null);
      await tester.pump();
      final bars = find.bySemanticsLabel('Move text interval · Hello');
      expect(bars, findsNWidgets(2));
      await tester.tap(bars.last);
      await tester.pump();
      expect(controller.selected, original);
      expect(controller.selection.span, 1);
      // Bars are painted under their handles. The outline is the first
      // bordered box of the painted bar.
      Color outline(int pass) {
        final bar = find.byKey(ValueKey(('layer-bar', original.id, pass)));
        return tester
            .widgetList<DecoratedBox>(
              find.descendant(of: bar, matching: find.byType(DecoratedBox)),
            )
            .map((box) => (box.decoration as BoxDecoration).border)
            .whereType<Border>()
            .first
            .top
            .color;
      }

      final selected = Themes.dark.textColorPrimary;
      expect(outline(0), selected);
      expect(outline(1), selected);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          theme: Themes.dark,
          home: Scaffold(body: LayerActions(controller: controller)),
        ),
      );
      expect(find.byTooltip('Duplicate layer in all 2 plays'), findsOneWidget);
      await tester.tap(find.byTooltip('Delete layer from all 2 plays'));
      await tester.pump();
      expect(controller.layers.where((l) => l.isText), isEmpty);
      await controller.flush();
    },
  );

  testWidgets('a time edit copy that has no room in the cut says so', (
    tester,
  ) async {
    await show(tester);
    controller.setFraming(
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 6),
      crop: null,
    );
    addTiming(4, 6, kind: TimeKind.slowMotion);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: Themes.dark,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (_, _) => LayerActions(controller: controller),
          ),
        ),
      ),
    );
    const message =
        'No room left in the trimmed video, so the copy is outside it';
    await tester.tap(find.byTooltip('Duplicate layer'));
    await tester.pump();
    expect(controller.selected!.start, const Duration(seconds: 2));
    expect(find.text(message), findsNothing);
    await tester.tap(find.byTooltip('Duplicate layer'));
    await tester.pump();
    expect(controller.selected!.start, Duration.zero);
    expect(controller.timeMap.includes(controller.selected!), isFalse);
    expect(find.text(message), findsOneWidget);
    await controller.flush();
  });

  testWidgets(
    'coincident time edits, effects and audio remain independently selectable',
    (tester) async {
      final chosen = <Caption>[];
      await show(tester, width: 374.6, onSelect: chosen.add);
      sound();
      effect(EffectKind.punchZoom);
      addTiming(2, 6, kind: TimeKind.slowMotion);
      final time = controller.selected!.copyWith(bypassed: true);
      controller.update(time);
      controller.select(null);
      await tester.pump();
      final timing = find.bySemanticsLabel('Move time edit · Slow Motion');
      final effectBar = find.bySemanticsLabel(
        'Move effect interval · Punch Zoom',
      );
      final soundBar = find.bySemanticsLabel('Move sound interval · Pop');
      await tester.tap(timing);
      await tester.tap(effectBar);
      await tester.tap(soundBar);
      await tester.pump();
      expect(chosen.first, time);
      expect(chosen[1].effect, EffectKind.punchZoom);
      expect(chosen[2].soundId, 'pop');
      expect(seeks, isEmpty);
      await controller.flush();
    },
  );

  testWidgets('both beep handles can extend the tone past its sample', (
    tester,
  ) async {
    await show(tester, soundPeaks: (_) => const [1, 1, 1]);
    const name = 'Censor beep';
    controller.addSound(
      id: 'censor',
      label: name,
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 3),
      duration: const Duration(seconds: 1),
    );
    await tester.pump();
    final original = controller.selected!;
    Future<void> drag(double from, double to) async {
      final gesture = await tester.startGesture(at(tester, from, row: name));
      await gesture.moveTo(at(tester, to, row: name));
      await gesture.up();
      await tester.pump();
    }

    await drag(3, 8.5);
    final longer = controller.selected!;
    expect(longer.end, const Duration(milliseconds: 8500));
    expect(longer.validSound, isTrue);
    await drag(2, 0);
    expect(controller.selected!.start, Duration.zero);
    expect(controller.selected!.end, longer.end);
    expect(controller.selected!.validSound, isTrue);
    controller.undo();
    expect(controller.selected, longer);
    controller.undo();
    expect(controller.selected, original);
    controller.redo();
    expect(controller.selected, longer);
    await controller.flush();
  });

  testWidgets(
    'sound handles trim the source and moving the bar keeps the cut',
    (tester) async {
      await show(tester, soundPeaks: (_) => const [.2, 1, .3, .2, .8]);
      sound();
      final layer = controller.selected!;
      await tester.pump();
      expect(
        find.byKey(ValueKey(('sound-waveform', layer.id))),
        findsOneWidget,
      );
      expect(find.bySemanticsLabel('Sound start · Pop'), findsOneWidget);
      expect(find.bySemanticsLabel('Sound end · Pop'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Move sound interval · Pop'),
        findsOneWidget,
      );
      Future<void> drag(double a, double b) async {
        final drag = await tester.startGesture(at(tester, a, row: 'Pop'));
        await drag.moveTo(at(tester, b, row: 'Pop'));
        await drag.up();
        await tester.pump();
      }

      await drag(2, 0);
      expect(controller.selected, layer);
      await drag(2, 3.5);
      final cut = controller.selected!;
      expect(cut.start, const Duration(milliseconds: 3500));
      expect(cut.soundOffset, const Duration(milliseconds: 1500));
      expect(cut.end, layer.end);
      await drag(6, 9);
      final extended = controller.selected!;
      expect(extended.end, const Duration(seconds: 7));
      expect(extended.soundOffset, cut.soundOffset);
      expect(seeks.last, const Duration(microseconds: 6966667));
      await drag(5, 6);
      final moved = controller.selected!;
      expect(moved.start, const Duration(milliseconds: 4500));
      expect(moved.end, const Duration(seconds: 8));
      expect(moved.soundOffset, cut.soundOffset);
      await drag(4.5, 0);
      expect(controller.selected!.soundOffset, Duration.zero);
      expect(controller.selected!.start, const Duration(seconds: 3));
      controller.undo();
      expect(controller.selected, moved);
      controller.undo();
      expect(controller.selected, extended);
      await controller.flush();
    },
  );

  testWidgets(
    'exact sound edges use the remaining source and preserve subframe edits',
    (tester) async {
      await show(tester, fields: true, width: 190);
      sound();
      await tester.pump();
      expect(find.text('Sound start'), findsOneWidget);
      expect(find.text('Sound end'), findsOneWidget);
      final start = find.byType(TextField).first;
      final end = find.byType(TextField).last;
      Future<void> setTime(Finder field, String time) async {
        await tester.enterText(field, time);
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
      }

      await setTime(start, '1');
      expect(find.textContaining('Enter a time between'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await setTime(start, '3.125456');
      expect(
        controller.selected!.soundOffset,
        const Duration(microseconds: 1125456),
      );
      expect(seeks.single, controller.selected!.start);
      await setTime(end, '7.000001');
      expect(find.textContaining('Enter a time between'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await setTime(end, '3.130456');
      final trimmed = controller.selected!;
      expect(trimmed.end - trimmed.start, const Duration(milliseconds: 5));
      expect(trimmed.soundOffset, const Duration(microseconds: 1125456));
      expect(trimmed.visibleAt(seeks.last), isTrue);
      await controller.flush();
    },
  );

  testWidgets('overlapping audio cues have separate selectable waveforms', (
    tester,
  ) async {
    await show(tester, width: 374.6, soundPeaks: (_) => const [.2, .7, .4]);
    final text = controller.selected!;
    effect(EffectKind.punchZoom);
    sound();
    final pop = controller.selected!;
    controller.select(text.id);
    await tester.pump();
    // Waveforms are drawn under the bar, which takes the click.
    final wave = find.byKey(ValueKey(('sound-waveform', pop.id)));
    expect(wave, findsOneWidget);
    await tester.tapAt(tester.getCenter(wave));
    await tester.pump();
    expect(controller.selected, pop);
    expect(seeks.single, pop.start);
    sound(id: 'bell');
    final bell = controller.selected!;
    controller.select(null);
    await tester.pump();
    final bellWave = find.byKey(ValueKey(('sound-waveform', bell.id)));
    expect(tester.getCenter(bellWave).dy, isNot(tester.getCenter(wave).dy));
    await tester.tapAt(tester.getCenter(bellWave));
    await tester.pump();
    expect(controller.selected, bell);
    expect(seeks.last, bell.start);
    await controller.flush();
  });

  testWidgets('selecting an effect bar activates its timing controls', (
    tester,
  ) async {
    await show(tester);
    effect(EffectKind.fisheye);
    final layer = controller.selected!;
    controller.select(null);
    await tester.pump();
    await tester.tapAt(at(tester, 3, row: 'Fisheye'));
    await tester.pump();
    expect(controller.selected, layer);
    expect(seeks.single, layer.start);
    expect(find.bySemanticsLabel('Effect start · Fisheye'), findsOneWidget);
    expect(
      find.bySemanticsLabel('Move effect interval · Fisheye'),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('Effect end · Fisheye'), findsOneWidget);
    final drag = await tester.startGesture(at(tester, 6, row: 'Fisheye'));
    await drag.moveTo(at(tester, 7, row: 'Fisheye'));
    await drag.up();
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 7));
    expect(seeks.last, const Duration(microseconds: 6966667));
    controller.undo();
    expect(controller.selected, layer);
    await controller.flush();
  });

  testWidgets('disabled effect bars cannot change the active selection', (
    tester,
  ) async {
    await show(tester, enabled: false);
    effect(EffectKind.negative);
    controller.select(null);
    await tester.pump();
    await tester.tapAt(at(tester, 4, row: 'Negative'));
    await tester.pump();
    expect(controller.selected, isNull);
    expect(seeks, isEmpty);
    await controller.flush();
  });

  testWidgets('a one-frame flash stays reachable near the last pixel', (
    tester,
  ) async {
    await show(tester, width: 374.6);
    const start = Duration(microseconds: 9966667);
    controller.add(start: start, end: _duration, effect: EffectKind.whiteFlash);
    final flash = controller.selected!;
    controller.select(null);
    await tester.pump();
    expect(
      find.bySemanticsLabel('Move effect interval · White Flash'),
      findsOneWidget,
    );
    await tester.tapAt(at(tester, 9.99, row: 'White Flash'));
    await tester.pump();
    expect(controller.selected, flash);
    expect(seeks.single, start);
    await controller.flush();
  });

  testWidgets('effect timecodes preview the first and last visible frames', (
    tester,
  ) async {
    await show(tester, fields: true);
    effect(EffectKind.whiteFlash);
    await tester.pump();
    expect(find.text('Effect start'), findsOneWidget);
    expect(find.text('Effect end'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, '3');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, '3.2');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    final flash = controller.selected!;
    expect(flash.start, const Duration(seconds: 3));
    expect(flash.end, const Duration(milliseconds: 3200));
    expect(seeks, [flash.start, const Duration(microseconds: 3166667)]);
    expect(seeks.every(flash.visibleAt), isTrue);
    await controller.flush();
  });

  testWidgets('both edges align with the filmstrip and leave one frame', (
    tester,
  ) async {
    await show(tester);
    final drag = await tester.startGesture(
      at(tester, 2),
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveTo(at(tester, 3));
    await tester.pump();
    await drag.moveTo(at(tester, 4));
    await drag.up();
    await tester.pump();
    expect(controller.selected!.start, const Duration(seconds: 4));
    expect(controller.selected!.end, const Duration(seconds: 6));
    expect(seeks.last, const Duration(seconds: 4));
    controller.undo();
    await tester.pump();
    expect(controller.selected!.start, const Duration(seconds: 2));
    final end = await tester.startGesture(at(tester, 6));
    await end.moveTo(at(tester, .5));
    await end.up();
    await tester.pump();
    expect(controller.selected!.end, const Duration(microseconds: 2033333));
    expect(seeks.last, const Duration(seconds: 2));
    await controller.flush();
  });

  testWidgets('a small wobble seeks inside the exclusive end without editing', (
    tester,
  ) async {
    await show(tester);
    final click = await tester.startGesture(at(tester, 6));
    await click.moveBy(const Offset(-2, 0));
    await click.up();
    expect(seeks.single, const Duration(microseconds: 5966667));
    expect(controller.selected!.end, const Duration(seconds: 6));
    controller.undo();
    expect(controller.layers, isEmpty);
    await controller.flush();
  });

  testWidgets(
    'dragging the center retains duration and Escape cancels a gesture',
    (tester) async {
      await show(tester);
      final drag = await tester.startGesture(at(tester, 4));
      await drag.moveTo(at(tester, 10));
      await tester.pump();
      expect(controller.selected!.start, const Duration(seconds: 6));
      expect(controller.selected!.end, _duration);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await drag.up();
      await tester.pump();
      expect(controller.selected!.start, const Duration(seconds: 2));
      final move = await tester.startGesture(at(tester, 4));
      await move.moveTo(at(tester, .25));
      await move.up();
      await tester.pump();
      expect(controller.selected!.start, Duration.zero);
      expect(controller.selected!.end, const Duration(seconds: 4));
      controller.undo();
      expect(controller.selected!.start, const Duration(seconds: 2));
      await controller.flush();
    },
  );

  testWidgets('arrow keys nudge the focused handle, then autosave once', (
    tester,
  ) async {
    await show(tester);
    expect(find.bySemanticsLabel('Text start · Hello'), findsOneWidget);
    expect(find.bySemanticsLabel('Text end · Hello'), findsOneWidget);
    expect(find.bySemanticsLabel('Move text interval · Hello'), findsOneWidget);
    // Tab through the layer selector to the start handle.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selected!.start, const Duration(microseconds: 2033333));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selected!.start, const Duration(microseconds: 2066667));
    expect(store.writes, isEmpty);
    await tester.pump(const Duration(milliseconds: 500));
    expect(store.writes.single, controller.layers);
    expect(controller.dirty, isFalse);
    controller.undo();
    expect(controller.selected!.start, const Duration(seconds: 2));
    await controller.flush();
  });

  testWidgets('arrow keys nudge a result-time bar by frames of the edit', (
    tester,
  ) async {
    await show(tester);
    // A dragged trim start lands between two frames of the recording.
    const cut = Duration(microseconds: 1012300);
    controller.setFraming(start: cut, end: _duration, crop: null);
    controller.addTime(
      timing: TimeEdit.defaults(TimeKind.slowMotion),
      start: const Duration(seconds: 7),
      end: const Duration(seconds: 8),
    );
    controller.add(
      text: 'Result',
      start: const Duration(seconds: 3),
      end: const Duration(seconds: 4),
      outputTime: true,
    );
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.bySemanticsLabel('Text start · Result')))
        .requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    // The edited clip counts its frames from the cut start. The title
    // starts to show on frame 60, at 2 s, so the first press already moves
    // it to frame 61.
    expect(
      controller.selected!.start,
      cut + const Duration(microseconds: 2033333),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      controller.selected!.start,
      cut + const Duration(microseconds: 2066667),
    );
    await controller.flush();
  });

  testWidgets('disabled layers stay visible and cannot be dragged', (
    tester,
  ) async {
    await show(tester, enabled: false);
    await tester.dragFrom(at(tester, 3), const Offset(50, 0));
    expect(seeks, isEmpty);
    expect(controller.selected!.start, const Duration(seconds: 2));
    controller.select(null);
    await tester.pump();
    await tester.tap(find.text('#1 · Hello'));
    await tester.dragFrom(at(tester, 3), const Offset(50, 0));
    expect(controller.selected, isNull);
    expect(seeks, isEmpty);
    await controller.flush();
  });

  testWidgets(
    'a subpixel interval stays movable at a fractional window width',
    (tester) async {
      await show(tester, width: 374.6);
      const tiny = Duration(milliseconds: 34);
      final layer = controller.selected!;
      controller.update(layer.copyWith(end: layer.start + tiny));
      await tester.pump();
      final drag = await tester.startGesture(at(tester, 2));
      await drag.moveTo(at(tester, 10));
      await drag.up();
      await tester.pump();
      expect(controller.selected!.start, _duration - tiny);
      expect(controller.selected!.end, _duration);
      controller.update(controller.selected!.copyWith(start: Duration.zero));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await controller.flush();
    },
  );

  testWidgets('precise fields wrap and reject backwards edits', (tester) async {
    await show(tester, fields: true, width: 190);
    final start = find.byType(TextField).first;
    final end = find.byType(TextField).last;
    expect(tester.getTopLeft(end).dy, greaterThan(tester.getTopLeft(start).dy));
    await tester.enterText(start, '00:03.250123');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.selected!.start, const Duration(microseconds: 3250123));
    expect(seeks.single, controller.selected!.start);
    await tester.enterText(end, '2');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('Enter a time between'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 6));
    await tester.enterText(end, '5');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 5));
    expect(seeks.last, const Duration(microseconds: 4966667));
    await controller.flush();
  });

  Finder labeled(String prefix) => find.byWidgetPredicate(
    (w) => w is Semantics && (w.properties.label?.startsWith(prefix) ?? false),
  );

  Finder leftmost(WidgetTester tester, Finder finder) {
    var best = 0;
    for (var i = 1; i < finder.evaluate().length; i++) {
      if (tester.getRect(finder.at(i)).left <
          tester.getRect(finder.at(best)).left) {
        best = i;
      }
    }
    return finder.at(best);
  }

  bool reachable(WidgetTester tester, Finder handle) {
    final target = tester.renderObject(handle);
    final rect = tester.getRect(handle);
    for (var dx = rect.left + .5; dx < rect.right; dx += 1) {
      final result = HitTestResult();
      tester.binding.hitTestInView(
        result,
        Offset(dx, rect.center.dy),
        tester.view.viewId,
      );
      if (result.path.any((entry) => entry.target == target)) return true;
    }
    return false;
  }

  testWidgets('arrow keys leave a bar alone once another layer is selected', (
    tester,
  ) async {
    await show(tester, height: 240);
    final hello = controller.selected!;
    sound();
    final pop = controller.selected!;
    await tester.pumpAndSettle();
    // Clicking the bar gives its handle the arrow keys.
    await tester.tapAt(at(tester, 4));
    await tester.pump();
    expect(controller.selected, hello);
    await tester.tap(find.bySemanticsLabel('Select layer · Pop'));
    await tester.pump();
    expect(controller.selected, pop);
    seeks.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selected, pop);
    expect(controller.layers, unorderedEquals([hello, pop]));
    expect(seeks, isEmpty);
    await controller.flush();
  });

  testWidgets('a stray arrow press never splits a replayed caption', (
    tester,
  ) async {
    await show(tester, height: 240);
    final hello = controller.selected!;
    controller.addSound(
      id: 'pop',
      label: 'Pop',
      start: const Duration(seconds: 7),
      end: const Duration(seconds: 8),
      duration: const Duration(seconds: 5),
    );
    final pop = controller.selected!;
    addTiming(1, 7, kind: TimeKind.replay);
    await tester.pumpAndSettle();
    expect(controller.timeMap.timelineSpans(hello), hasLength(2));
    await tester.tapAt(at(tester, 4));
    await tester.pump();
    expect(controller.selected, hello);
    await tester.tap(find.bySemanticsLabel('Select layer · Pop'));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selected, pop);
    expect(controller.layers.where((l) => l.isText), [hello]);
    await controller.flush();
  });

  testWidgets('a click on the empty track takes the arrow keys from the bar', (
    tester,
  ) async {
    await show(tester);
    final hello = controller.selected!;
    controller.select(null);
    await tester.pump();
    await tester.tapAt(at(tester, 4));
    await tester.pump();
    expect(controller.selected, hello);
    seeks.clear();
    await tester.tapAt(at(tester, 9));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.selected, hello);
    expect(seeks, [const Duration(seconds: 9)]);
    await controller.flush();
  });

  testWidgets(
    'the first arrow press on an unselected bar selects it and the next moves it',
    (tester) async {
      await show(tester);
      final hello = controller.selected!;
      controller.select(null);
      await tester.pump();
      // Keyboard focus can reach a bar without selecting its layer.
      Focus.of(tester.element(find.bySemanticsLabel('Text start · Hello')))
          .requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controller.selected, hello);
      expect(seeks, [hello.start]);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controller.selected!.start, const Duration(microseconds: 2033333));
      await controller.flush();
    },
  );

  testWidgets(
    'nudging a later replay pass keeps the arrow keys on that layer',
    (tester) async {
      await show(tester, height: 240);
      final hello = controller.selected!;
      controller.add(
        text: 'CLUTCH',
        start: const Duration(seconds: 8),
        end: const Duration(seconds: 9),
      );
      final clutch = controller.selected!;
      addTiming(1, 7, kind: TimeKind.replay);
      await tester.pumpAndSettle();
      expect(
        find.bySemanticsLabel('Move text interval · Hello'),
        findsNWidgets(2),
      );
      await tester.tap(find.bySemanticsLabel('Move text interval · CLUTCH'));
      await tester.pump();
      // The second play of Hello runs from 8 to 12 seconds.
      await tester.tapAt(at(tester, 10));
      await tester.pump();
      expect(controller.selected!.id, hello.id);
      expect(controller.selection.span, 1);
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pump();
        expect(controller.selected!.id, hello.id);
      }
      expect(
        controller.timelineSpan(controller.selected!).start,
        const Duration(microseconds: 8100000),
      );
      expect(controller.layers.firstWhere((l) => l.id == clutch.id), clutch);
      await controller.flush();
    },
  );

  testWidgets('a focused edge pans the zoomed view and keeps the arrow keys', (
    tester,
  ) async {
    await show(
      tester,
      zoom: (start: Duration.zero, end: const Duration(seconds: 4)),
    );
    final hello = controller.selected!;
    controller.update(
      hello.copyWith(
        start: const Duration(seconds: 1),
        end: const Duration(seconds: 4),
      ),
    );
    await tester.pump();
    final click = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Text end · Hello')),
      kind: PointerDeviceKind.mouse,
    );
    await click.up();
    await tester.pump();
    for (final end in [4033333, 4066667]) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(controller.selected!.end, Duration(microseconds: end));
      expect(view!.value.span, const Duration(seconds: 4));
      expect(view!.value.containsTime(controller.selected!.end), isTrue);
    }
    await controller.flush();
  });

  testWidgets(
    'a focused edge keeps the arrow keys outside a fixed zoomed view',
    (tester) async {
      const window = (start: Duration.zero, end: Duration(seconds: 4));
      await show(tester, zoom: window, fixedView: true);
      final hello = controller.selected!;
      controller.update(
        hello.copyWith(
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 4),
        ),
      );
      await tester.pump();
      final end = find.bySemanticsLabel('Text end · Hello');
      final click = await tester.startGesture(
        tester.getCenter(end),
        kind: PointerDeviceKind.mouse,
      );
      await click.up();
      await tester.pump();
      for (final (key, time) in [
        (LogicalKeyboardKey.arrowRight, 4033333),
        (LogicalKeyboardKey.arrowRight, 4066667),
        (LogicalKeyboardKey.arrowLeft, 4033333),
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump();
        expect(controller.selected!.end, Duration(microseconds: time));
        expect(end.hitTestable(), findsNothing);
      }
      expect(view!.value, window);
      await controller.flush();
    },
  );

  testWidgets(
    'dragging an edge to the end of a zoomed view pans it at the same scale',
    (tester) async {
      await show(
        tester,
        zoom: (start: Duration.zero, end: const Duration(seconds: 4)),
      );
      final hello = controller.selected!;
      controller.update(
        hello.copyWith(
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 3),
        ),
      );
      final before = controller.selected!;
      await tester.pump();
      final drag = await tester.startGesture(
        at(tester, 3),
        kind: PointerDeviceKind.mouse,
      );
      // Hold the edge just inside the right end of the track.
      await drag.moveTo(at(tester, 3.95));
      await tester.pump();
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final window = view!.value;
      expect(window.span, const Duration(seconds: 4));
      expect(window.start, greaterThan(const Duration(milliseconds: 500)));
      // The edge stays under the pointer while the footage scrolls by.
      final underPointer = window.start + const Duration(milliseconds: 3950);
      expect(
        (controller.selected!.end - underPointer).abs(),
        lessThan(const Duration(milliseconds: 20)),
      );
      await drag.up();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(view!.value, window);
      controller.undo();
      expect(controller.selected, before);
      await controller.flush();
    },
  );

  testWidgets(
    'the right edge of a time edit stays in a zoomed view and pans it',
    (tester) async {
      await show(
        tester,
        height: 240,
        zoom: (start: Duration.zero, end: const Duration(seconds: 4)),
      );
      addTiming(1, 2, kind: TimeKind.slowMotion);
      await tester.pumpAndSettle();
      final slow = controller.selected!;
      // Half speed: the edit plays from 1 to 3 seconds.
      expect(controller.timelineSpan(slow).end, const Duration(seconds: 3));
      const rounding = Duration(milliseconds: 1);
      Duration end() => controller.timelineSpan(controller.selected!).end;
      final drag = await tester.startGesture(
        at(tester, 3, row: 'Slow Motion'),
        kind: PointerDeviceKind.mouse,
      );
      // Far past the right end of the track.
      await drag.moveTo(at(tester, 5, row: 'Slow Motion'));
      await tester.pump();
      expect(end(), lessThanOrEqualTo(view!.value.end + rounding));
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final window = view!.value;
      expect(window.span, const Duration(seconds: 4));
      expect(window.start, greaterThan(Duration.zero));
      expect(end(), greaterThan(const Duration(seconds: 4)));
      expect(end(), lessThanOrEqualTo(window.end + rounding));
      expect(
        end(),
        greaterThan(window.end - const Duration(milliseconds: 100)),
      );
      await drag.up();
      await tester.pump();
      controller.undo();
      expect(controller.selected, slow);
      await controller.flush();
    },
  );

  testWidgets('touching replay passes keep both of their edges reachable', (
    tester,
  ) async {
    await show(tester, height: 240);
    addTiming(2, 3, kind: TimeKind.replay);
    await tester.pumpAndSettle();
    final hello = controller.layers.firstWhere((l) => l.isText);
    final spans = controller.timeMap.timelineSpans(hello);
    expect(spans, hasLength(2));
    expect(spans.first.end, spans.last.start);
    for (final label in ['Text end · Hello', 'Text start · Hello']) {
      final handles = find.bySemanticsLabel(label);
      expect(handles, findsNWidgets(2));
      for (var i = 0; i < 2; i++) {
        expect(reachable(tester, handles.at(i)), isTrue, reason: label);
      }
    }
    await controller.flush();
  });

  // An older project keeps text on the recording clock, so it shows once
  // per play. Fitting a long recording leaves each play a few pixels.
  for (final kind in [TimeKind.replay, TimeKind.boomerang]) {
    for (final length in [30, 60, 119]) {
      testWidgets('touching ${kind.name} plays keep every edge reachable on '
          'a fitted $length second recording', (tester) async {
        await show(
          tester,
          width: 1210,
          height: 240,
          duration: Duration(seconds: length),
        );
        controller.add(
          text: 'Beat',
          start: const Duration(seconds: 22),
          end: const Duration(seconds: 23),
        );
        addTiming(22, 23, kind: kind);
        await tester.pumpAndSettle();
        final beat = controller.layers.firstWhere((l) => l.text == 'Beat');
        final plays = controller.timeMap.timelineSpans(beat).length;
        expect(plays, kind == TimeKind.boomerang ? 3 : 2);
        for (final label in ['Text start · Beat', 'Text end · Beat']) {
          final handles = find.bySemanticsLabel(label);
          expect(handles, findsNWidgets(plays));
          for (var i = 0; i < plays; i++) {
            final reason = '$label, play ${i + 1}';
            // The middle play of a Boomerang touches a play on both sides
            // and shares its few pixels with its own move target.
            final middle = i > 0 && i < plays - 1;
            expect(
              tester.getRect(handles.at(i)).width,
              middle ? greaterThan(1.0) : greaterThanOrEqualTo(4.0),
              reason: reason,
            );
            expect(reachable(tester, handles.at(i)), isTrue, reason: reason);
          }
        }
        await controller.flush();
      });
    }
  }

  testWidgets(
    'dragging the first replay pass keeps it in the row under the pointer',
    (tester) async {
      await show(tester, height: 240);
      final hello = controller.selected!;
      addTiming(2, 3, kind: TimeKind.replay);
      await tester.pumpAndSettle();
      final body = leftmost(
        tester,
        find.bySemanticsLabel('Move text interval · Hello'),
      );
      final start = tester.getCenter(body);
      final drag = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(20, 0));
      await tester.pump();
      expect(controller.selected!.id, hello.id);
      final pointer = start + const Offset(20, 0);
      // Dragging one play moves every play of the one layer, so all of its
      // bars stay in the row under the pointer.
      expect(controller.layers.where((l) => l.isText), hasLength(1));
      final bodies = find.bySemanticsLabel('Move text interval · Hello');
      final rows = [
        for (var i = 0; i < bodies.evaluate().length; i++)
          tester.getRect(bodies.at(i)),
      ];
      expect(rows, hasLength(2));
      expect(
        rows.every(
          (rect) => rect.top <= pointer.dy && rect.bottom >= pointer.dy,
        ),
        isTrue,
      );
      expect(controller.selected!.start, greaterThan(hello.start));
      await drag.up();
      await tester.pump();
      controller.undo();
      expect(controller.layers.where((l) => l.isText), [hello]);
      await controller.flush();
    },
  );

  for (final kind in [TimeKind.pause, TimeKind.freezeFrame]) {
    testWidgets('${kind.name} changes its length only at the right edge', (
      tester,
    ) async {
      await show(tester);
      const at3 = Duration(seconds: 3);
      controller.addTime(
        timing: TimeEdit.defaults(kind),
        start: at3,
        end: at3 + kind.duration,
      );
      final hold = controller.selected!.timing!.hold;
      await tester.pumpAndSettle();
      final before = controller.timelineSpan(controller.selected!);
      expect(before.start, at3);
      expect(before.end, at3 + hold);
      expect(labeled('Time edit start'), findsNothing);
      expect(labeled('Time edit end'), findsOneWidget);
      // The left edge belongs to the move handle.
      final move = labeled('Move time edit');
      final row = tester.getCenter(move).dy;
      final edge = Offset(at(tester, 3).dx - 3, row);
      expect(tester.getRect(move).contains(edge), isTrue);
      expect(
        tester
            .widget<MouseRegion>(
              find
                  .descendant(of: move, matching: find.byType(MouseRegion))
                  .first,
            )
            .cursor,
        SystemMouseCursors.move,
      );
      final drag = await tester.startGesture(
        edge,
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveTo(Offset(at(tester, 2.5).dx - 3, row));
      await tester.pump();
      await drag.up();
      await tester.pump();
      final after = controller.timelineSpan(controller.selected!);
      expect(after.start, const Duration(milliseconds: 2500));
      expect(after.end - after.start, hold);
      await controller.flush();
    });
  }

  testWidgets('a click inside the selected Pause seeks to that point', (
    tester,
  ) async {
    await show(tester, position: const Duration(seconds: 5));
    controller.addTime(
      timing: const TimeEdit(kind: TimeKind.pause, hold: Duration(seconds: 2)),
      start: const Duration(seconds: 5),
      end: const Duration(seconds: 5) + TimeKind.pause.duration,
    );
    final pause = controller.selected!;
    await tester.pumpAndSettle();
    expect(controller.timelineSpan(pause).end, const Duration(seconds: 7));
    seeks.clear();
    final click = await tester.startGesture(
      at(tester, 5.5, row: 'Pause'),
      kind: PointerDeviceKind.mouse,
    );
    await click.up();
    await tester.pump();
    expect(controller.selected, pause);
    expect(
      (seeks.single - const Duration(milliseconds: 5500)).abs(),
      lessThan(const Duration(milliseconds: 50)),
    );
    // The right edge still shows the last frame of the hold.
    seeks.clear();
    final edge = await tester.startGesture(
      at(tester, 7, row: 'Pause'),
      kind: PointerDeviceKind.mouse,
    );
    await edge.up();
    await tester.pump();
    expect(seeks, [const Duration(microseconds: 6966667)]);
    await controller.flush();
  });

  testWidgets(
    'bars and waveforms follow the ruler while handles reach past them',
    (tester) async {
      await show(tester, soundPeaks: (_) => const [.2, 1, .3, .2, .8]);
      final hello = controller.selected!;
      sound();
      final pop = controller.selected!;
      await tester.pumpAndSettle();
      final from = at(tester, 2).dx;
      final to = at(tester, 6).dx;
      for (final rect in [
        tester.getRect(find.byKey(ValueKey(('layer-bar', hello.id, 0)))),
        tester.getRect(find.byKey(ValueKey(('layer-bar', pop.id, 0)))),
        tester.getRect(find.byKey(ValueKey(('sound-waveform', pop.id)))),
      ]) {
        expect(rect.left, closeTo(from, .5));
        expect(rect.right, closeTo(to, .5));
      }
      final start = tester.getRect(find.bySemanticsLabel('Text start · Hello'));
      final end = tester.getRect(find.bySemanticsLabel('Text end · Hello'));
      // Edges reach 12 px past the bar.
      expect(start.left, closeTo(from - 12, .5));
      expect(end.right, closeTo(to + 12, .5));
      await controller.flush();
    },
  );

  testWidgets('holding an arrow key on a group bar is one undo step', (
    tester,
  ) async {
    await show(tester, height: 144);
    final title = controller.selected!;
    controller.addPreset('Intro', [
      title.copyWith(text: 'First', end: const Duration(seconds: 3)),
      title.copyWith(text: 'Second', start: const Duration(seconds: 4)),
    ]);
    await tester.pumpAndSettle();
    final before = controller.layers;
    final click = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Move group · Intro')),
      kind: PointerDeviceKind.mouse,
    );
    await click.up();
    await tester.pump();
    expect(controller.layers, before);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(
      controller.groupBounds?.start,
      const Duration(microseconds: 2200000),
    );
    controller.undo();
    expect(controller.layers, before);
    await controller.flush();
  });

  // A trim by mouse puts the cut start between two recording frames. With
  // time edits, the ruler shows the edited video, whose frames start at the
  // cut: edge previews, typed ends and key steps count them from there.
  group('frames of the edited video count from the cut', () {
    Duration ms(int value) => Duration(milliseconds: value);
    const cut = Duration(milliseconds: 15);
    final period = stepTimelineFrame(Duration.zero, 30, 1);

    void pause(Duration at, {Duration? hold}) => expect(
      controller.addTime(
        timing: hold == null
            ? TimeEdit.defaults(TimeKind.pause)
            : TimeEdit(kind: TimeKind.pause, hold: hold),
        start: at,
        end: at + TimeKind.pause.duration,
      ),
      isTrue,
    );

    void slowMotion(Duration start, Duration end) => expect(
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.slowMotion),
        start: start,
        end: end,
      ),
      isTrue,
    );

    // The frame the preview shows at a seek, against the last frame that
    // still lies inside [end].
    void expectLastFrameBefore(Duration end) {
      final map = controller.timeMap;
      final clock = PlaybackClock(map, 30);
      expect(
        clock.indexAt(seeks.last - map.start),
        outputFrame(end - map.start, 30) - 1,
      );
    }

    // Output frames inside the selected time edit, by the rule that also
    // switches the export on and off.
    int frames() {
      final map = controller.timeMap;
      final span = controller.timelineSpan(controller.selected!);
      return outputFrame(span.end - map.start, 30) -
          outputFrame(span.start - map.start, 30);
    }

    Future<void> focus(WidgetTester tester, String label) async {
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pumpAndSettle();
    }

    Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
      await tester.sendKeyEvent(key);
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Pause announces and moves one result frame inside trimmed slow motion',
      (tester) async {
        await show(tester, height: 260);
        pauseBetweenSlows(before: .125);
        controller.setFraming(start: ms(1500), end: ms(2500), crop: null);
        await tester.pumpAndSettle();
        const label = 'Move time edit · Pause';
        await focus(tester, label);
        final bar = find.bySemanticsLabel(label);
        final next = tester.getSemantics(bar).increasedValue;
        expect(next, contains('00:04.033'));
        for (var i = 1; i <= 4; i++) {
          await press(tester, LogicalKeyboardKey.arrowRight);
          if (i == 1) expect(tester.getSemantics(bar).value, next);
          final span = controller.timelineSpan(controller.selected!);
          expect(outputFrame(span.start - ms(1500), 30), 120 + i);
          expect(seeks.last, span.start);
          expect(frames(), 60);
        }
        await controller.flush();
      },
    );

    for (final (name, label, add) in [
      ('a Pause', 'Time edit end · Pause', () => pause(ms(1020))),
      (
        'a Slow Motion',
        'Time edit end · Slow Motion',
        () => slowMotion(ms(1020), ms(1520)),
      ),
      (
        'a title before a Pause',
        'Text end · Title',
        () {
          pause(ms(5000));
          controller.add(
            text: 'Title',
            outputTime: true,
            start: ms(1020),
            end: ms(2020),
          );
        },
      ),
    ]) {
      testWidgets('the right edge of $name previews its last frame', (
        tester,
      ) async {
        await show(tester);
        controller.setFraming(start: cut, end: ms(9000), crop: null);
        add();
        await tester.pumpAndSettle();
        await focus(tester, label);
        final end = controller.timelineSpan(controller.selected!).end;
        // The edge ends 5 ms into frame 60 of the video.
        expect(end - cut, ms(2005));
        expectLastFrameBefore(end);
      });
    }

    for (final offset in [-1, 0, 1]) {
      testWidgets('a Pause ending $offset µs from frame 60 previews its '
          'last included frame', (tester) async {
        await show(tester);
        controller.setFraming(start: cut, end: ms(9000), crop: null);
        pause(cut + ms(1000) + Duration(microseconds: offset));
        await tester.pumpAndSettle();
        await focus(tester, 'Time edit end · Pause');
        final clock = PlaybackClock(controller.timeMap, 30);
        expect(clock.indexAt(seeks.last - cut), offset > 0 ? 60 : 59);
        await controller.flush();
      });
    }

    testWidgets('a typed end previews the last frame inside it', (
      tester,
    ) async {
      await show(tester, fields: true, width: 320);
      controller.setFraming(start: cut, end: ms(9000), crop: null);
      pause(ms(5000));
      controller.add(
        text: 'Title',
        outputTime: true,
        start: ms(1020),
        end: ms(1520),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_field('Text end'), '00:02.005');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      final end = controller.timelineSpan(controller.selected!).end;
      expect(end, cut + ms(2005));
      expectLastFrameBefore(end);
      await controller.flush();
    });

    // The dimmed margins show the recording on its own frames, also when the
    // cut starts between two of them.
    testWidgets('an edge in a margin previews the last recording frame '
        'inside it', (tester) async {
      await show(tester);
      controller.setFraming(start: ms(1015), end: ms(7015), crop: null);
      pause(ms(5000));
      controller.add(
        text: 'Early',
        outputTime: true,
        start: ms(200),
        end: ms(510),
      );
      final late = controller.timeMap.timelineEnd - ms(7015);
      controller.add(
        text: 'Late',
        outputTime: true,
        start: late + ms(8200),
        end: late + ms(8710),
      );
      await tester.pumpAndSettle();
      // Recording frame 15 starts at 0.500 s, and frame 261 at 8.700 s.
      await focus(tester, 'Text end · Early');
      expect(seeks.last, ms(500));
      await focus(tester, 'Text end · Late');
      expect(seeks.last, late + ms(8700));
      await controller.flush();
    });

    testWidgets('without time edits an edge keeps the recording frames', (
      tester,
    ) async {
      await show(tester);
      controller.setFraming(start: cut, end: ms(9000), crop: null);
      controller.add(
        text: 'Title',
        outputTime: true,
        start: ms(1020),
        end: ms(2020),
      );
      await tester.pumpAndSettle();
      await focus(tester, 'Text end · Title');
      expect(seeks.last, ms(2000));
    });

    testWidgets('one microsecond includes a recording frame in either margin', (
      tester,
    ) async {
      await show(tester);
      controller.setFraming(start: ms(1015), end: ms(7015), crop: null);
      pause(ms(5000), hold: ms(1005));
      final shift = controller.timeMap.timelineEnd - ms(7015);
      for (final (label, frame) in [
        ('Early', ms(500)),
        ('Late', shift + ms(8700)),
      ]) {
        controller.add(
          text: label,
          outputTime: true,
          start: frame - ms(300),
          end: frame + const Duration(microseconds: 1),
        );
        await tester.pumpAndSettle();
        await focus(tester, 'Text end · $label');
        expect(seeks.last, frame);
      }
      await controller.flush();
    });

    testWidgets('a cut on a recording frame keeps the same frames', (
      tester,
    ) async {
      await show(tester);
      pause(ms(5000));
      controller.add(
        text: 'Title',
        outputTime: true,
        start: ms(1020),
        end: ms(2020),
      );
      await tester.pumpAndSettle();
      await focus(tester, 'Text end · Title');
      expect(seeks.last, ms(2000));
      expectLastFrameBefore(ms(2020));
    });

    testWidgets('each key press on a Pause end adds or removes one frame', (
      tester,
    ) async {
      await show(tester);
      controller.setFraming(start: cut, end: ms(9000), crop: null);
      // Added with the playhead on a frame of the video at 1.000 s.
      pause(ms(1015));
      await tester.pumpAndSettle();
      await focus(tester, 'Time edit end · Pause');
      expect(frames(), 30);
      final end = controller.timelineSpan(controller.selected!).end;
      expect(end, cut + ms(2000));
      await press(tester, LogicalKeyboardKey.arrowRight);
      final next = controller.timelineSpan(controller.selected!).end;
      expect(next, controller.timeMap.stepFrame(end, 30, 1));
      expect(next - cut, ms(2000) + period);
      expect(frames(), 31);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(
        controller.timelineSpan(controller.selected!).end - cut,
        ms(2000) - period,
      );
      expect(frames(), 29);
      await controller.flush();
    });

    // A Pause added with the playhead between two frames, and a title that
    // starts and ends between them. The first press already changes the
    // frame where each edge switches the picture.
    testWidgets('each key press on an edge between frames changes one '
        'frame', (tester) async {
      await show(tester);
      const between = Duration(microseconds: 2007100);
      pause(between);
      controller.add(
        text: 'Title',
        outputTime: true,
        start: between,
        end: between + const Duration(microseconds: 1234567),
      );
      await tester.pumpAndSettle();
      for (final (label, end) in [
        ('Time edit end · Pause', true),
        ('Text start · Title', false),
        ('Text end · Title', true),
      ]) {
        await focus(tester, label);
        int frame() {
          final span = controller.timelineSpan(controller.selected!);
          return outputFrame(end ? span.end : span.start, 30);
        }

        var expected = frame();
        for (final direction in [1, 1, -1, -1, -1, -1]) {
          await press(
            tester,
            direction > 0
                ? LogicalKeyboardKey.arrowRight
                : LogicalKeyboardKey.arrowLeft,
          );
          expected += direction;
          expect(frame(), expected, reason: '$label, $direction');
        }
      }
      await controller.flush();
    });

    testWidgets('a key press moves a Slow Motion start by one video frame', (
      tester,
    ) async {
      await show(tester);
      controller.setFraming(start: cut, end: ms(9000), crop: null);
      slowMotion(ms(2015), ms(3015));
      await tester.pumpAndSettle();
      await focus(tester, 'Time edit start · Slow Motion');
      await press(tester, LogicalKeyboardKey.arrowRight);
      Duration start() => controller.timelineSpan(controller.selected!).start;
      expect(start() - cut, ms(2000) + period);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(start() - cut, ms(2000));
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(start() - cut, ms(2000) - period);
      await controller.flush();
    });

    // At 0.5x one microsecond of recording lasts two on the video. The
    // recording end must not put the video end just past a frame.
    testWidgets('every Left press on a slow end removes one frame', (
      tester,
    ) async {
      await show(tester);
      slowMotion(ms(1000), ms(2000));
      await tester.pumpAndSettle();
      await focus(tester, 'Time edit end · Slow Motion');
      expect(frames(), 60);
      for (var i = 1; i <= 4; i++) {
        await press(tester, LogicalKeyboardKey.arrowLeft);
        final end = controller.timelineSpan(controller.selected!).end;
        expect(frames(), 60 - i, reason: 'press $i ends at $end');
        // The bar ends on the frame boundary the edit switches on.
        expect(outputFrame(end, 30), (end.inMicroseconds * 30 / 1e6).round());
      }
      for (var i = 3; i >= 0; i--) {
        await press(tester, LogicalKeyboardKey.arrowRight);
        expect(frames(), 60 - i);
      }
      await controller.flush();
    });
    testWidgets('a slow end saved just past a frame steps by one frame', (
      tester,
    ) async {
      await show(tester);
      // Earlier builds rounded this end up, just past the start of frame 89.
      slowMotion(ms(1000), const Duration(microseconds: 1983334));
      await tester.pumpAndSettle();
      await focus(tester, 'Time edit end · Slow Motion');
      expect(frames(), 60);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(frames(), 61);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(frames(), 60);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(frames(), 59);
      await controller.flush();
    });
  });

  // A bar ends the gesture it began on every way out of a drag, so a lost
  // pointer never blocks autosave, the shortcuts or Esc.
  group('a bar drag always ends its gesture', () {
    Future<(TestGesture, List<Caption>, List<Caption>)> grab(
      WidgetTester tester,
    ) async {
      final before = controller.layers;
      final drag = await tester.startGesture(
        tester.getCenter(find.bySemanticsLabel('Move text interval · Hello')),
        kind: PointerDeviceKind.mouse,
      );
      await drag.moveBy(const Offset(-40, 0));
      await tester.pump();
      expect(controller.gestureActive, isTrue);
      expect(controller.layers, isNot(before));
      return (drag, before, controller.layers);
    }

    testWidgets('the next hover of a mouse that lost its button up', (
      tester,
    ) async {
      await show(tester);
      final (drag, before, moved) = await grab(tester);
      // The window lost the mouse: no up arrives, then the mouse moves
      // without its button.
      await tester.sendEventToBinding(
        TestPointer(99, PointerDeviceKind.mouse).hover(const Offset(5, 5)),
      );
      await tester.pump();
      expect(controller.gestureActive, isFalse);
      expect(controller.layers, moved);
      controller.undo();
      expect(controller.layers, before);
      await drag.up();
      await controller.flush();
    });

    testWidgets('the next press of that mouse, which starts a new drag', (
      tester,
    ) async {
      await show(tester);
      final (lost, before, moved) = await grab(tester);
      final next = await tester.startGesture(
        tester.getCenter(find.bySemanticsLabel('Move text interval · Hello')),
        kind: PointerDeviceKind.mouse,
      );
      expect(controller.layers, moved);
      expect(controller.gestureActive, isTrue);
      await next.moveBy(const Offset(-40, 0));
      await next.up();
      await tester.pumpAndSettle();
      expect(controller.gestureActive, isFalse);
      expect(controller.layers, isNot(moved));
      controller.undo();
      expect(controller.layers, moved);
      controller.undo();
      expect(controller.layers, before);
      await lost.up();
      await controller.flush();
    });

    testWidgets('the timeline closing during the drag', (tester) async {
      await show(tester);
      final (drag, before, moved) = await grab(tester);
      await tester.pumpWidget(const SizedBox());
      expect(controller.gestureActive, isFalse);
      expect(controller.layers, moved);
      controller.undo();
      expect(controller.layers, before);
      await drag.up();
      await controller.flush();
    });

    testWidgets('a new controller during the drag', (tester) async {
      await show(tester);
      final first = controller;
      final second = CaptionController(store: _Store());
      addTearDown(second.dispose);
      await second.open(
        const VideoInfo(
          path: 'other.mp4',
          duration: _duration,
          averageFrameRate: 30,
          hasAudio: false,
        ),
      );
      final current = ValueNotifier(first);
      addTearDown(current.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          theme: Themes.dark,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 702 + CaptionTimeline.scrollGutter,
                height: 180,
                child: ValueListenableBuilder(
                  valueListenable: current,
                  builder: (_, controller, _) => ListenableBuilder(
                    listenable: controller,
                    builder: (_, _) => CaptionTimeline(
                      controller: controller,
                      duration: controller.timelineDuration,
                      position: Duration.zero,
                      frameRate: 30,
                      enabled: true,
                      onSeek: seeks.add,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final (drag, before, moved) = await grab(tester);
      current.value = second;
      await tester.pump();
      expect(first.gestureActive, isFalse);
      expect(first.layers, moved);
      first.undo();
      expect(first.layers, before);
      await drag.up();
      await tester.pump();
      expect(second.gestureActive, isFalse);
      await first.flush();
    });
  });

  // A sound cut by the end of the video ends there, so nothing can move or
  // grow it to the right. Trying changes nothing: it keeps the length and
  // the hidden Pause it remembers, and adds no undo step.
  testWidgets('a key or drag that cannot move a cut sound keeps its full '
      'length', (tester) async {
    await show(tester);
    Duration ms(int value) => Duration(milliseconds: value);
    expect(
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.pause),
        start: ms(9500),
        end: ms(9500) + TimeKind.pause.duration,
      ),
      isTrue,
    );
    final pause = controller.selected!;
    expect(
      controller.addSound(
        id: 'pop',
        label: 'Pop',
        start: ms(9500),
        end: ms(10500),
        duration: ms(5000),
        outputTime: true,
      ),
      isTrue,
    );
    final whole = controller.selected!;
    void turnOff(bool off) {
      final selected = controller.selected!.id;
      controller.select(pause.id);
      controller.update(controller.selected!.copyWith(bypassed: off));
      controller.select(selected);
    }

    turnOff(true);
    await tester.pumpAndSettle();
    final cut = controller.selected!;
    expect((cut.start, cut.end), (ms(9500), ms(10000)));
    expect(cut.uncut?.length, ms(1000));
    final revision = controller.historyRevision;

    for (final label in ['Sound end · Pop', 'Move sound interval · Pop']) {
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.selected, cut, reason: label);
    }
    final edge = await tester.startGesture(
      tester.getCenter(find.bySemanticsLabel('Sound end · Pop')),
      kind: PointerDeviceKind.mouse,
    );
    await edge.moveBy(const Offset(40, 0));
    await tester.pump();
    await edge.up();
    await tester.pumpAndSettle();
    expect(controller.selected, cut);
    expect(controller.historyRevision, revision);

    turnOff(false);
    expect(controller.selected, whole);
    await controller.flush();
  });
}

Finder _field(String label) => find.byWidgetPredicate(
  (widget) => widget is TextField && widget.decoration?.labelText == label,
);

String _text(WidgetTester tester, Finder field) =>
    tester.widget<TextField>(field).controller!.text;

class _Store extends CaptionStore {
  final writes = <List<Caption>>[];

  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 123, modifiedAtUs: 123);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {
    writes.add(project.layers);
  }
}
