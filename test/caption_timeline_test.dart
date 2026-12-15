import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_timeline.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _duration = Duration(seconds: 10);
const _width = 518.0;

void main() {
  late CaptionController controller;
  late _Store store;
  final seeks = <Duration>[];

  Future<void> show(
    WidgetTester tester, {
    bool fields = false,
    bool enabled = true,
    double width = _width,
    ValueChanged<Caption>? onSelect,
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
              child: fields
                  ? ListenableBuilder(
                      listenable: controller,
                      builder: (_, _) => CaptionTimes(
                        controller: controller,
                        layer: controller.selected!,
                        onSeek: seeks.add,
                      ),
                    )
                  : CaptionTimeline(
                      controller: controller,
                      duration: _duration,
                      position: Duration.zero,
                      frameRate: 30,
                      enabled: enabled,
                      onSeek: seeks.add,
                      onSelect: onSelect,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Offset at(WidgetTester tester, double seconds) {
    final box = tester.getRect(find.byType(CaptionTimeline));
    return box.centerLeft +
        Offset(
          ClipTimeline.trackInset +
              seconds *
                  (box.width - ClipTimeline.trackInset * 2) /
                  _duration.inSeconds,
          0,
        );
  }

  void effect(EffectKind kind, {int from = 2, int to = 6}) {
    controller.add(
      start: Duration(seconds: from),
      end: Duration(seconds: to),
      effect: kind,
    );
  }

  testWidgets('effect markers select a layer even after closing the drawer', (
    tester,
  ) async {
    await show(tester);
    effect(EffectKind.fisheye);
    final layer = controller.selected!;
    controller.select(null);
    await tester.pump();
    expect(tester.getSize(find.byType(CaptionTimeline)).height, 20);
    await tester.tapAt(at(tester, 3));
    await tester.pump();
    expect(controller.selected, layer);
    expect(seeks.single, layer.start);
    expect(find.bySemanticsLabel('Effect start'), findsOneWidget);
    expect(find.bySemanticsLabel('Move effect interval'), findsOneWidget);
    expect(find.bySemanticsLabel('Effect end'), findsOneWidget);
    final drag = await tester.startGesture(at(tester, 6));
    await drag.moveTo(at(tester, 7));
    await drag.up();
    await tester.pump();
    expect(controller.selected!.end, const Duration(seconds: 7));
    expect(seeks.last, const Duration(microseconds: 6966667));
    controller.undo();
    expect(controller.selected, layer);
    await controller.flush();
  });

  testWidgets('coincident effects are each selectable in the marker menu', (
    tester,
  ) async {
    final picked = <Caption>[];
    await show(tester, onSelect: picked.add);
    effect(EffectKind.punchZoom);
    effect(EffectKind.shake, from: 3, to: 4);
    final shake = controller.selected!;
    effect(EffectKind.comicBook, from: 7, to: 9);
    final comic = controller.selected!;
    controller.select(null);
    await tester.pumpAndSettle();
    await tester.tapAt(at(tester, 8));
    await tester.pumpAndSettle();
    expect(picked.single, comic);
    await tester.tapAt(at(tester, 3));
    await tester.pumpAndSettle();
    final item = find.textContaining('2. Shake');
    expect(item, findsOneWidget);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(picked, [comic, shake]);
    expect(seeks, isEmpty);
    await controller.flush();
  });

  testWidgets('disabled effect markers cannot change the active selection', (
    tester,
  ) async {
    await show(tester, enabled: false);
    effect(EffectKind.negative);
    controller.select(null);
    await tester.pump();
    await tester.tapAt(at(tester, 4));
    await tester.pump();
    expect(controller.selected, isNull);
    expect(seeks, isEmpty);
    await controller.flush();
  });

  testWidgets('a one-frame flash stays reachable near the last pixel', (
    tester,
  ) async {
    await show(tester, width: 190.6);
    const start = Duration(microseconds: 9966667);
    controller.add(start: start, end: _duration, effect: EffectKind.whiteFlash);
    final flash = controller.selected!;
    controller.select(null);
    await tester.pump();
    expect(
      find.bySemanticsLabel('White Flash · 00:09.966 – 00:10.000'),
      findsOneWidget,
    );
    await tester.tapAt(at(tester, 9.99));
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

  testWidgets('arrow keys nudge the focused marker, then autosave once', (
    tester,
  ) async {
    await show(tester);
    expect(find.bySemanticsLabel('Text start'), findsOneWidget);
    expect(find.bySemanticsLabel('Text end'), findsOneWidget);
    expect(find.bySemanticsLabel('Move text interval'), findsOneWidget);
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

  testWidgets('disabled and unselected layers cannot be dragged', (
    tester,
  ) async {
    await show(tester, enabled: false);
    await tester.dragFrom(at(tester, 3), const Offset(50, 0));
    expect(seeks, isEmpty);
    expect(controller.selected!.start, const Duration(seconds: 2));
    controller.select(null);
    await tester.pump();
    expect(tester.getSize(find.byType(CaptionTimeline)).height, 0);
    await controller.flush();
  });

  testWidgets(
    'a subpixel interval stays movable at a fractional window width',
    (tester) async {
      await show(tester, width: 190.6);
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
  Future<List<Caption>> read(ClipFileKey key) async => [];

  @override
  Future<void> write(ClipFileKey key, List<Caption> layers) async {
    writes.add(layers);
  }
}
