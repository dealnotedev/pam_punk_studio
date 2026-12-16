import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/crop_controls.dart';
import 'package:pam_punk_studio/src/editor/crop_overlay.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

void main() {
  const landscape = (width: 1600, height: 900);
  late final frame = find.bySemanticsLabel('Crop frame');
  late ValueNotifier<VideoCrop> crop;

  Future<void> show(
    WidgetTester tester, {
    ({int width, int height}) source = landscape,
    VideoCrop initial = VideoCrop.square,
  }) async {
    crop = ValueNotifier(initial);
    addTearDown(crop.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        home: Center(
          child: SizedBox(
            width: 640,
            height: 480,
            child: ValueListenableBuilder(
              valueListenable: crop,
              builder: (context, value, _) => CropOverlay(
                source: source,
                crop: value,
                onChanged: (next) => crop.value = next,
                label: 'Crop frame',
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets(
    'repositioning takes focus and Enter or Escape resolves the draft',
    (tester) async {
      final framing = CropController()..select(VideoCrop.square);
      final trigger = FocusNode();
      addTearDown(framing.dispose);
      addTearDown(trigger.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
          home: Scaffold(
            body: Column(
              children: [
                TextButton(
                  autofocus: true,
                  focusNode: trigger,
                  onPressed: () => framing.select(VideoCrop.square),
                  child: const Text('Reposition'),
                ),
                Expanded(
                  child: ValueListenableBuilder(
                    valueListenable: framing.draft,
                    builder: (context, draft, _) => draft == null
                        ? const SizedBox.shrink()
                        : CropOverlay(
                            source: landscape,
                            crop: draft,
                            onChanged: framing.move,
                            onApply: framing.apply,
                            onCancel: framing.cancel,
                            label: 'Crop frame',
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pumpAndSettle();
      }

      expect(trigger.hasFocus, isTrue);
      await press(LogicalKeyboardKey.enter);
      expect(tester.getSemantics(frame), isSemantics(isFocused: true));
      await press(LogicalKeyboardKey.arrowRight);
      expect(framing.draft.value!.origin(landscape).x, 351);
      await press(LogicalKeyboardKey.enter);
      expect(framing.applied!.origin(landscape).x, 351);
      expect(frame, findsNothing);
      expect(trigger.hasFocus, isTrue);
      await press(LogicalKeyboardKey.enter);
      await press(LogicalKeyboardKey.arrowLeft);
      expect(framing.draft.value!.origin(landscape).x, 350);
      await press(LogicalKeyboardKey.escape);
      expect(framing.applied!.origin(landscape).x, 351);
      expect(frame, findsNothing);
      expect(trigger.hasFocus, isTrue);
    },
  );

  testWidgets('the crop moves with the pointer inside the fitted video', (
    tester,
  ) async {
    await show(tester);
    final player = tester.getRect(find.byType(CropOverlay));
    // The source fits in 640 × 360 with a 60 px bar above and below.
    expect(
      tester.getRect(frame),
      Rect.fromCenter(center: player.center, width: 360, height: 360),
    );
    await tester.dragFrom(
      player.topCenter + const Offset(0, 20),
      const Offset(40, 0),
    );
    expect(crop.value, VideoCrop.square);
    final drag = await tester.startGesture(
      player.center,
      kind: PointerDeviceKind.mouse,
    );
    await drag.moveBy(const Offset(70, 40));
    await tester.pump();
    expect(crop.value.origin(landscape), (x: 525, y: 0));
    expect(tester.getCenter(frame), player.center + const Offset(70, 0));
    await drag.moveBy(const Offset(200, 0));
    await tester.pump();
    expect(tester.getRect(frame).right, player.right);
    await drag.moveBy(const Offset(-600, 0));
    await drag.up();
    await tester.pump();
    expect(tester.getRect(frame).left, player.left);
  });

  testWidgets('9:16 on UHD stays vertically centered during diagonal drags', (
    tester,
  ) async {
    const source = (width: 3840, height: 2160);
    await show(tester, source: source, initial: VideoCrop.vertical);
    final center = tester.getCenter(frame);
    await tester.drag(frame, const Offset(90, 40));
    await tester.pump();
    expect(tester.getCenter(frame), center + const Offset(90, 0));
    expect(crop.value.y, .5);
    expect(
      tester.getSemantics(frame),
      isSemantics(
        hasScrollLeftAction: true,
        hasScrollRightAction: true,
        hasScrollUpAction: false,
        hasScrollDownAction: false,
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(crop.value.origin(source), (x: 1858, y: 8));
    await tester.drag(frame, const Offset(-90, -60));
    await tester.pump();
    expect(crop.value, VideoCrop.vertical);
  });

  testWidgets(
    'center snap releases at the raw pointer position in either direction',
    (tester) async {
      await show(tester, initial: VideoCrop.square.positioned(.25, .5));
      final player = tester.getRect(find.byType(CropOverlay));
      final drag = await tester.startGesture(tester.getCenter(frame));
      // The starting frame is 70 logical pixels left of the center.
      await drag.moveBy(const Offset(65, 0));
      await tester.pump();
      expect(crop.value, VideoCrop.square);
      expect(tester.getCenter(frame), player.center);
      await drag.moveBy(const Offset(10, 0));
      await tester.pump();
      expect(crop.value, VideoCrop.square);
      await drag.moveBy(const Offset(3, 0));
      await tester.pump();
      expect(tester.getCenter(frame), player.center + const Offset(8, 0));
      await drag.moveBy(const Offset(-12, 0));
      await tester.pump();
      expect(crop.value, VideoCrop.square);
      await drag.moveBy(const Offset(-4, 0));
      await drag.up();
      await tester.pump();
      expect(tester.getCenter(frame), player.center - const Offset(8, 0));
    },
  );

  testWidgets(
    'a wide crop moves vertically and keyboard nudges preserve pixel precision',
    (tester) async {
      const portrait = (width: 1296, height: 1600);
      await show(tester, source: portrait, initial: VideoCrop.wide);
      final player = tester.getRect(find.byType(CropOverlay));
      expect(tester.getSize(frame), const Size(384, 216));
      await tester.drag(frame, const Offset(100, 66));
      await tester.pump();
      expect(crop.value.origin(portrait), (x: 8, y: 660));
      expect(crop.value.x, .5);
      expect(
        tester.getSemantics(frame),
        isSemantics(
          isFocused: true,
          hasScrollLeftAction: false,
          hasScrollRightAction: false,
          hasScrollUpAction: true,
          hasScrollDownAction: true,
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(crop.value.origin(portrait), (x: 8, y: 659));
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      expect(crop.value.origin(portrait), (x: 8, y: 669));
      await tester.sendKeyEvent(LogicalKeyboardKey.home);
      await tester.pump();
      expect(crop.value, VideoCrop.wide);
      expect(tester.getCenter(frame), player.center);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(crop.value.origin(portrait), (x: 8, y: 441));
    },
  );

  testWidgets('Escape cancels a drag and a reset interrupts a pending drag', (
    tester,
  ) async {
    const source = (width: 1600, height: 1280);
    final initial = VideoCrop.vertical.positioned(.25, .5);
    await show(tester, source: source, initial: initial);
    final player = tester.getRect(find.byType(CropOverlay));
    expect(tester.getSize(frame), const Size(270, 480));
    final first = await tester.startGesture(tester.getCenter(frame));
    await first.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(crop.value, isNot(initial));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await first.up();
    await tester.pump();
    expect(crop.value, initial);

    final second = await tester.startGesture(tester.getCenter(frame));
    await second.moveBy(const Offset(20, 0));
    await tester.pump();
    crop.value = VideoCrop.vertical;
    await tester.pump();
    await second.moveBy(const Offset(60, 0));
    await second.up();
    await tester.pump();
    expect(crop.value, VideoCrop.vertical);
    expect(tester.getCenter(frame), player.center);
  });
}
