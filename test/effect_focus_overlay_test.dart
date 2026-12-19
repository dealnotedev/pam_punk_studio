import 'dart:ui' show SemanticsAction;

import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_focus_overlay.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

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

  Future<Rect> show(WidgetTester tester) async {
    controller = CaptionController(store: _Store());
    addTearDown(controller.dispose);
    await controller.open(
      const VideoInfo(
        path: 'clip.mp4',
        duration: Duration(seconds: 8),
        hasAudio: true,
      ),
    );
    controller.add(
      start: Duration.zero,
      end: const Duration(seconds: 2),
      effect: EffectKind.punchZoom,
    );
    void move(Offset point, {Object? coalesceKey}) => controller.update(
      controller.selected!.copyWith(x: point.dx, y: point.dy),
      coalesceKey: coalesceKey,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              key: const ValueKey('video'),
              width: 600,
              height: 400,
              child: ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final layer = controller.selected!;
                  return EffectFocusOverlay(
                    focus: Offset(layer.x, layer.y),
                    onStart: controller.beginGesture,
                    onMove: move,
                    onEnd: controller.endGesture,
                    onCancel: controller.cancelGesture,
                    tracking: () => controller.gestureActive,
                    onNudge: (delta) {
                      final current = controller.selected!;
                      move(
                        Offset(current.x, current.y) + delta,
                        coalesceKey: 'focus',
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.getRect(find.byKey(const ValueKey('video')));
  }

  testWidgets('dragging the zoom center on the video is one undo step', (
    tester,
  ) async {
    final video = await show(tester);
    final marker = find.bySemanticsLabel('Zoom center');
    expect(tester.getCenter(marker), video.center);
    final drag = await tester.startGesture(video.center);
    for (var i = 0; i < 5; i++) {
      await drag.moveBy(const Offset(-30, -20));
      await tester.pump();
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.selected!.x, closeTo(.25, .001));
    expect(controller.selected!.y, closeTo(.25, .001));
    expect(tester.getCenter(marker), video.topLeft + const Offset(150, 100));
    controller.undo();
    expect((controller.selected!.x, controller.selected!.y), (.5, .5));
    await controller.flush();
  });

  testWidgets('a drag cancelled with Esc stops editing the zoom center', (
    tester,
  ) async {
    final video = await show(tester);
    final drag = await tester.startGesture(video.center);
    await drag.moveBy(const Offset(-30, -20));
    await tester.pump();
    expect(controller.selected!.x, lessThan(.5));
    // Esc in the workspace cancels the running gesture.
    controller.cancelGesture();
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await drag.moveBy(const Offset(-30, -20));
      await tester.pump();
    }
    await drag.up();
    await tester.pumpAndSettle();
    expect((controller.selected!.x, controller.selected!.y), (.5, .5));
    // No pointer move after Esc left an undo step: one undo removes the
    // effect that was added.
    controller.undo();
    expect(controller.layers, isEmpty);
    await controller.flush();
  });

  testWidgets('a click on the video moves the zoom center there', (
    tester,
  ) async {
    final video = await show(tester);
    await tester.tapAt(video.topLeft + const Offset(540, 360));
    await tester.pumpAndSettle();
    expect(controller.selected!.x, closeTo(.9, .001));
    expect(controller.selected!.y, closeTo(.9, .001));
    controller.undo();
    expect((controller.selected!.x, controller.selected!.y), (.5, .5));
    await controller.flush();
  });

  testWidgets('arrow keys nudge the focused zoom center', (tester) async {
    final video = await show(tester);
    await tester.tapAt(video.center);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(controller.selected!.x, closeTo(.52, .001));
    expect(controller.selected!.y, closeTo(.49, .001));
    expect(
      tester.getSemantics(find.bySemanticsLabel('Zoom center')),
      matchesSemantics(
        label: 'Zoom center',
        value: '52%, 49%',
        increasedValue: '53%, 49%',
        decreasedValue: '51%, 49%',
        hint: 'Drag it or click the video to move it. Arrow keys nudge it.',
        isSlider: true,
        isFocusable: true,
        isFocused: true,
        hasFocusAction: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
        customActions: const [
          CustomSemanticsAction(label: 'Move up'),
          CustomSemanticsAction(label: 'Move down'),
        ],
      ),
    );
    // A screen reader moves it without keyboard focus.
    final node = tester.getSemantics(find.bySemanticsLabel('Zoom center'));
    node.owner!.performAction(node.id, SemanticsAction.increase);
    await tester.pumpAndSettle();
    expect(controller.selected!.x, closeTo(.53, .001));
    await controller.flush();
  });
}
