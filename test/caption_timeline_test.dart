import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_timeline.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit_monitor.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'punk_glyph_finder.dart';

const _duration = Duration(seconds: 10);

void main() {
  late CaptionController controller;
  late _Store store;
  final seeks = <Duration>[];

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
  }) async {
    seeks.clear();
    store = _Store();
    controller = CaptionController(store: store);
    addTearDown(controller.dispose);
    await controller.open(
      const VideoInfo(
        path: 'source.mp4',
        duration: _duration,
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
              width: width,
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
                      listenable: controller,
                      builder: (_, _) => CaptionTimeline(
                        controller: controller,
                        duration: controller.timelineDuration,
                        position: position,
                        frameRate: 30,
                        enabled: enabled,
                        onSeek: seeks.add,
                        onSelect: onSelect,
                        onInspect: onInspect,
                        onCheck: onCheck,
                        soundPeaks: soundPeaks,
                      ),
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
    final width = box.width - gutter - 2 * inset;
    final y = tester.getCenter(find.bySemanticsLabel('Select layer · $row')).dy;
    return Offset(
      box.left +
          gutter +
          inset +
          seconds *
              width *
              1000000 /
              controller.timelineDuration.inMicroseconds,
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

  testWidgets('selecting a sticker ignores its entrance animation', (
    tester,
  ) async {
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
      (fading.copyWith(end: position), sticker.start),
      (fading.copyWith(start: later), later),
    ]) {
      controller.update(layer);
      await tester.pump();
      seeks.clear();
      await tester.tap(findPunkGlyph(PunkGlyph.sticker));
      await tester.pump();
      expect(seeks, [expected]);
    }
    await controller.flush();
  });

  testWidgets('the layer icon shares row selection and the title keeps focus', (
    tester,
  ) async {
    await show(tester);
    final layer = controller.selected!;
    controller.select(null);
    await tester.pump();
    final icon = findPunkGlyph(PunkGlyph.text);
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
      expect(box.size, const Size.square(19));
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

    await tester.tapAt(track);
    await tester.tapAt(at(tester, 9));
    expect(chosen, [layer, layer]);
    expect(seeks, [layer.start, const Duration(seconds: 9)]);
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
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(long));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    expect(find.text(name), findsOneWidget);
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

  testWidgets('a rejected group drag identifies the visible pause interval', (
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
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.groupStart, const Duration(seconds: 2));
    expect(find.textContaining('00:04.000 – 00:05.000'), findsOneWidget);
    await controller.flush();
  });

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
      await tester.tap(find.text('Greeting'));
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
      expect(controller.groupStart, const Duration(seconds: 4));
      expect(controller.groupEnd, const Duration(seconds: 8));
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
      expect(find.text('Pop'), findsOneWidget);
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
      expect(controller.groupStart, const Duration(seconds: 3));
      controller.undo();
      await tester.pump();
      expect(controller.layers, before);
      await drag.up();
      await tester.pump();
      expect(controller.layers, before);
      expect(controller.canRedo, isTrue);
      controller.redo();
      expect(controller.groupStart, const Duration(seconds: 3));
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

    final start = find.byType(TextField).first;
    final end = find.byType(TextField).last;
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

  testWidgets('dragging the second replay occurrence preserves the first', (
    tester,
  ) async {
    await show(tester);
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
    expect(controller.selected!.id, original.id);
    expect(controller.selected!.outputTime, isTrue);
    expect(controller.selected!.start, const Duration(seconds: 8));
    expect(controller.selected!.end, const Duration(seconds: 10));
    final first = controller.layers.firstWhere(
      (l) => l.isText && l.id != original.id,
    );
    expect(first.start, original.start);
    expect(first.end, original.end);
    controller.undo();
    expect(controller.layers.where((l) => l.isText), [original]);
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
    final wave = find.byKey(ValueKey(('sound-waveform', pop.id)));
    expect(wave, findsOneWidget);
    await tester.tap(wave);
    await tester.pump();
    expect(controller.selected, pop);
    expect(seeks.single, pop.start);
    sound(id: 'bell');
    final bell = controller.selected!;
    controller.select(null);
    await tester.pump();
    final bellWave = find.byKey(ValueKey(('sound-waveform', bell.id)));
    expect(tester.getCenter(bellWave).dy, isNot(tester.getCenter(wave).dy));
    await tester.tap(bellWave);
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
}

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
