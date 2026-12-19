import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_pack.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_overlay.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

const _layer = Caption(
  id: 1,
  text: 'One',
  start: Duration.zero,
  end: Duration(seconds: 1),
  width: .6,
);
const _center = Offset(400, 300);

void main() {
  testWidgets(
    'dragging a selected layer through a covering sticker leaves the sticker in place',
    (tester) async {
      const sticker = Caption(
        id: 2,
        text: 'Pam',
        stickerId: 'pam',
        width: .4,
        start: Duration.zero,
        end: Duration(seconds: 1),
      );
      final video = _Video()
        ..layers = [_layer, sticker]
        ..selected = 1
        ..onDoubleTap = (_) {};
      await video.mount(tester);
      final mouse = await tester.startGesture(
        _center,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(30, 20));
      await tester.pump();
      await mouse.moveBy(const Offset(30, 20));
      await mouse.up();
      await tester.pump(kDoubleTapMinTime);
      expect(video.selected, 1);
      expect(video.layers.first.x, closeTo(.6, .001));
      expect(video.layers.last, sticker);
      expect(video.starts, 1);
      expect(video.ends, 1);
      await tester.tapAt(_center);
      await tester.pump(kDoubleTapMinTime);
      expect(video.selected, 2);
    },
  );

  testWidgets(
    'a paused result layer can be selected and moved on the held frame',
    (tester) async {
      final video = _Video()
        ..position = const Duration(milliseconds: 300)
        ..layers = [
          _layer,
          const Caption(
            id: 7,
            outputTime: true,
            text: 'Pam',
            stickerId: 'pam',
            width: .3,
            start: Duration.zero,
            end: Duration(seconds: 1),
          ),
        ];
      await video.mount(tester);
      expect(find.byKey(const ValueKey('caption-scale')), findsNothing);
      await tester.tapAt(_center);
      await tester.pump();
      expect(video.selected, 7);
      await tester.dragFrom(_center, const Offset(60, 0));
      await tester.pump();
      expect(video.layers.last.x, closeTo(.6, .001));
      expect(video.layers.last.outputTime, isTrue);
      expect(video.position, const Duration(milliseconds: 300));
      expect(video.taps, 0);
      expect(video.starts, 1);
      await tester.tapAt(_center + const Offset(0, 154));
      expect(video.taps, 1);
    },
  );

  testWidgets(
    'a sticker scales proportionally and its rotation handle follows motion',
    (tester) async {
      final video = _Video()
        ..selected = 7
        ..position = const Duration(milliseconds: 150)
        ..layers = [
          const Caption(
            id: 7,
            text: 'Pam',
            stickerId: 'pam',
            start: Duration.zero,
            end: Duration(seconds: 2),
            width: .32,
            entrance: CaptionMotion.spin,
          ),
        ];
      await video.mount(tester);
      expect(find.byKey(const ValueKey('caption-width')), findsNothing);
      final handle = find.byKey(const ValueKey('caption-scale'));
      final point = tester.getCenter(handle);
      await tester.drag(handle, (point - _center) * .5);
      await tester.pump();
      expect(video.layer.width, closeTo(.48, .001));
      expect(video.layer.fontSize, 76);
      expect(video.starts, 1);
      expect(video.ends, 1);
    },
  );
  testWidgets('only the top visible layer at a rotated hit point is selected', (
    tester,
  ) async {
    final video = _Video()
      ..layers = [
        _layer,
        _layer.copyWith(id: 2, angle: math.pi / 2),
        _layer.copyWith(id: 3, start: const Duration(milliseconds: 200)),
      ];
    await video.mount(tester);
    await tester.tapAt(_center);
    expect(video.selected, 2);
    await tester.tapAt(_center + const Offset(110, 0));
    expect(video.selected, 1);
    await tester.tapAt(_center + const Offset(0, 100));
    expect(video.selected, 2);
    await tester.tapAt(_center + const Offset(130, 120));
    expect(video.taps, 1);
  });

  testWidgets(
    'the player receives taps while editing is closed or after a layer ends',
    (tester) async {
      final video = _Video()..editing = false;
      await video.mount(tester);
      await tester.tapAt(_center);
      video.editing = true;
      video.position = _layer.end;
      await video.mount(tester);
      await tester.tapAt(_center);
      expect(video.taps, 2);
      expect(video.selected, isNull);
    },
  );

  testWidgets('invisible unselected layers leave the player interactive', (
    tester,
  ) async {
    final video = _Video()
      ..layers = [
        _layer.copyWith(entrance: CaptionMotion.fade),
        _layer.copyWith(id: 2, opacity: 0),
        _layer.copyWith(id: 3, text: '  '),
      ];
    await video.mount(tester);
    await tester.tapAt(_center);
    expect(video.taps, 1);
    expect(video.selected, isNull);
  });

  testWidgets('a hidden layer is skipped until it is selected', (tester) async {
    final video = _Video()..layers = [_layer.copyWith(bypassed: true)];
    await video.mount(tester);
    expect(find.byKey(const ValueKey(1)), findsNothing);
    await tester.tapAt(_center);
    expect(video.taps, 1);
    expect(video.selected, isNull);
    video.selected = _layer.id;
    await video.mount(tester);
    expect(find.byKey(const ValueKey(1)), findsOneWidget);
  });

  testWidgets('double-clicking a caption requests text entry', (tester) async {
    int? focus;
    final video = _Video()..onDoubleTap = (id) => focus = id;
    await video.mount(tester);
    await tester.tapAt(_center);
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      video.selected,
      1,
      reason: 'Selection should be ready on the first frame',
    );
    expect(focus, isNull);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tapAt(_center);
    await tester.pump(kDoubleTapMinTime);
    expect(video.selected, 1);
    expect(focus, 1);
    expect(video.taps, 0);
  });

  testWidgets('a cancelled or interrupted drag never commits a layer', (
    tester,
  ) async {
    for (final teardown in [false, true]) {
      final video = _Video();
      await video.mount(tester);
      final mouse = await tester.startGesture(
        _center,
        kind: PointerDeviceKind.mouse,
      );
      await mouse.moveBy(const Offset(45, 20));
      await tester.pump();
      if (teardown) await tester.pumpWidget(const SizedBox());
      await mouse.cancel();
      await tester.pump();
      expect(video.starts, 1);
      expect(video.ends, 0);
      expect(video.cancels, 1);
    }
  });

  testWidgets('a mouse drag uses the video rectangle and forms one edit', (
    tester,
  ) async {
    final video = _Video();
    await video.mount(tester);
    final mouse = await tester.startGesture(
      _center,
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(30, 20));
    await tester.pump();
    await mouse.moveBy(const Offset(30, 20));
    await mouse.up();
    expect(video.selected, 1);
    expect(video.layer.x, closeTo(.6, .001));
    expect(video.layer.y, closeTo(.6, .001));
    expect(video.starts, 1);
    expect(video.ends, 1);
    expect(video.taps, 0);
  });

  testWidgets(
    'selected handles change wrap width, proportional size and angle',
    (tester) async {
      final video = _Video()..selected = 1;
      await video.mount(tester);
      await tester.drag(
        find.byKey(const ValueKey('caption-width')),
        const Offset(30, 0),
      );
      await tester.pump();
      expect(video.layer.width, closeTo(.5, .001));
      expect(video.layer.fontSize, _layer.fontSize);
      await tester.drag(
        find.byKey(const ValueKey('caption-scale')),
        const Offset(35, 20),
      );
      await tester.pump();
      expect(video.layer.width, greaterThan(.5));
      expect(video.layer.fontSize, greaterThan(_layer.fontSize));
      final handle = tester.getCenter(
        find.byKey(const ValueKey('caption-rotate')),
      );
      final radius = (_center - handle).distance;
      await tester.dragFrom(handle, Offset(radius, radius));
      expect(video.layer.angle, closeTo(math.pi / 2, .001));
      expect(video.starts, 3);
      expect(video.ends, 3);
    },
  );
}

class _Video {
  var layers = [_layer];
  Caption get layer => layers.single;
  var editing = true;
  var position = Duration.zero;
  int? selected;
  ValueChanged<int>? onDoubleTap;
  var taps = 0;
  var starts = 0;
  var ends = 0;
  var cancels = 0;

  Future<void> mount(WidgetTester tester) => tester.pumpWidget(
    MaterialApp(
      theme: Themes.dark,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Center(
        child: SizedBox(
          width: 600,
          height: 400,
          child: StatefulBuilder(
            builder: (context, setState) => Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => taps++,
                ),
                CaptionOverlay(
                  captions: layers,
                  stickers: {
                    for (final source in stickerPack) source.id: source,
                  },
                  position: position,
                  canvasSize: const Size(1200, 800),
                  selectedId: selected,
                  editing: editing,
                  onSelect: (id) => setState(() => selected = id),
                  onChanged: (value) => setState(
                    () => layers = [
                      for (final layer in layers)
                        layer.id == value.id ? value : layer,
                    ],
                  ),
                  onDoubleTap: onDoubleTap,
                  onEditStart: () => starts++,
                  onEditEnd: () => ends++,
                  onEditCancel: () => cancels++,
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
