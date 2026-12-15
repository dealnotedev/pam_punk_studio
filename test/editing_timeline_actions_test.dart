import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/clip_timeline.dart';
import 'package:pam_punk_studio/src/editor/crop_controls.dart';
import 'package:pam_punk_studio/src/editor/editing_timeline.dart';
import 'package:pam_punk_studio/src/editor/editing_workspace.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

class _MemoryStore extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}

void main() {
  late CaptionController controller;
  late CropController framing;
  final tools = <EditorTool>[];
  final inspected = <Caption>[];

  Future<void> show(WidgetTester tester, {double width = 440}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 620);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tools.clear();
    inspected.clear();
    controller = CaptionController(store: _MemoryStore());
    addTearDown(controller.dispose);
    framing = CropController();
    addTearDown(framing.dispose);
    await controller.open(
      const VideoInfo(
        path: 'clip.mp4',
        duration: Duration(seconds: 12),
        hasAudio: true,
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              height: 280,
              child: ListenableBuilder(
                listenable: framing,
                builder: (context, _) => EditingTimeline(
                  crop: CropControls(controller: framing, enabled: true),
                  controller: controller,
                  onTool: tools.add,
                  trimOpen: false,
                  onSelect: (layer) => controller.select(layer.id),
                  onInspect: inspected.add,
                  onInspectGroup: () {},
                  onSeek: (_) {},
                  filmstrip: ClipTimeline(
                    duration: controller.duration,
                    position: Duration.zero,
                    start: Duration.zero,
                    end: controller.duration,
                    enabled: true,
                    thumbnails: const [],
                    onStart: (_) {},
                    onEnd: (_) {},
                    onSeek: (_) {},
                    onStep: (_, _) {},
                    onPreviewStart: () {},
                    onPreviewEnd: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('only the precise trim button opens timing controls', (
    tester,
  ) async {
    await show(tester, width: 1240);
    final add = find.text('Add layer');
    final playhead = find.text('00:00.000');
    final strip = find.byType(ClipTimeline);
    expect(find.text('No layers'), findsNothing);
    expect(find.text('Timeline'), findsNothing);
    expect(find.text('Drop an image or sound here'), findsNothing);
    final start = tester.getCenter(add);
    final clock = tester.getCenter(playhead);
    final filmstrip = tester.getRect(strip);
    for (final width in [416.0, 1240.0]) {
      tester.view.physicalSize = Size(width, 620);
      await tester.pumpAndSettle();
      expect(find.text('Video'), findsNothing);
      expect(find.text('Trim'), findsNothing);
      expect(playhead, findsOneWidget);
      final bounds = tester.getRect(strip);
      expect(tester.getRect(playhead).right, lessThan(bounds.left));
      expect(
        tester.getCenter(playhead).dy,
        inInclusiveRange(bounds.top, bounds.bottom),
      );
      await tester.tap(playhead);
      await tester.pumpAndSettle();
      expect(tools, isEmpty);
      expect(find.byType(TrimControls), findsNothing);
      expect(
        find.byTooltip('Edit start, playhead and end times'),
        findsNothing,
      );
      expect(find.byTooltip('Precise trim').hitTestable(), findsOneWidget);
    }
    await tester.tap(find.byTooltip('Precise trim'));
    expect(tools, [EditorTool.trim]);
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Text'));
    await tester.pumpAndSettle();
    expect(tools, [EditorTool.trim, EditorTool.text]);
    controller.add(
      text: 'Hello',
      start: Duration.zero,
      end: controller.duration,
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('1 layer'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(tester.getCenter(add), start);
    expect(tester.getCenter(playhead), clock);
    expect(tester.getRect(strip), filmstrip);
    await controller.flush();
  });

  testWidgets('scrolled layers reach the divider and the bottom of the panel', (
    tester,
  ) async {
    await show(tester, width: 1240);
    for (var i = 1; i <= 8; i++) {
      controller.add(
        text: 'Layer $i',
        start: Duration.zero,
        end: controller.duration,
      );
    }
    await tester.pumpAndSettle();
    final divider = tester.getCenter(find.byType(Divider).last).dy;
    final bottom = tester.getRect(find.byType(EditingTimeline)).bottom;
    Finder button(int i) => find.byTooltip('Select layer · Layer $i');
    final first = tester.getCenter(button(8));

    Future<void> scrollTo(int layer, double y) async {
      await tester.sendEventToBinding(
        PointerScrollEvent(
          position: first,
          scrollDelta: Offset(0, tester.getCenter(button(layer)).dy - y),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getCenter(button(layer)).dy, closeTo(y, .01));
      expect(button(layer).hitTestable(), findsOneWidget);
    }

    await scrollTo(7, divider + 2);
    await scrollTo(3, bottom - 2);
    controller.select(controller.layers.first.id);
    await tester.pumpAndSettle();
    expect(tester.getRect(button(1)).bottom, lessThan(bottom));
    controller.select(controller.layers.last.id);
    await tester.pumpAndSettle();
    expect(tester.getCenter(button(8)), first);
    await controller.flush();
  });

  testWidgets('only the row pencil opens the settings for that layer', (
    tester,
  ) async {
    await show(tester, width: 1440);
    for (final name in ['First', 'Second']) {
      controller.add(
        text: name,
        start: Duration.zero,
        end: controller.duration,
      );
    }
    await tester.pumpAndSettle();
    expect(controller.selected!.text, 'Second');
    for (final width in [1440.0, 440.0]) {
      tester.view.physicalSize = Size(width, 620);
      await tester.pumpAndSettle();
      expect(find.text('Edit layer'), findsNothing);
      expect(find.byTooltip('Edit layer'), findsNothing);
      expect(find.byTooltip('Duplicate layer').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Edit layer · First'));
      await tester.pumpAndSettle();
      expect(inspected.last.text, 'First');
    }
    expect(inspected, hasLength(2));
    await controller.flush();
  });

  testWidgets(
    'the layer timeline applies a crop in one tap beside precise trim',
    (tester) async {
      await show(tester, width: 1240);
      final trim = find.byTooltip('Precise trim');
      final redo = find.byTooltip('Redo');
      final crop = find.byType(CropControls);
      final original = tester.getRect(crop);
      expect(original.center.dy, closeTo(tester.getCenter(trim).dy, 1));
      expect(original.left, greaterThan(tester.getRect(redo).right));
      expect(
        tester.getRect(trim).left - original.right,
        inInclusiveRange(1, 16),
      );
      for (final label in [
        'Original',
        'Square · 1:1',
        'Landscape · 16:9',
        'Portrait · 9:16',
      ]) {
        final option = find.bySemanticsLabel(label);
        expect(option.hitTestable(), findsOneWidget);
        final hint = tester.widget<Tooltip>(
          find.descendant(of: option, matching: find.byType(Tooltip)),
        );
        expect(hint.message, label);
      }
      await tester.tap(find.bySemanticsLabel('Portrait · 9:16'));
      await tester.pumpAndSettle();
      expect(framing.applied, VideoCrop.vertical);
      expect(framing.editing, isFalse);
      expect(tester.getRect(crop), original);
      await tester.tap(find.bySemanticsLabel('Portrait · 9:16'));
      await tester.pumpAndSettle();
      expect(framing.editing, isTrue);
      expect(tester.getRect(crop), original);
      expect(trim.hitTestable(), findsOneWidget);
      expect(find.text('Add layer').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Add layer'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Original'));
      await tester.pumpAndSettle();
      expect(framing.applied, isNull);
      expect(framing.editing, isFalse);
      expect(tools, isEmpty);
    },
  );

  testWidgets(
    'the first timeline control opens all six layer tools by keyboard',
    (tester) async {
      await show(tester);
      final add = find.byTooltip('Add layer');
      expect(add.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.text('Add layer'), findsOneWidget);
      for (final label in [
        'Text',
        'Stickers',
        'Effects',
        'Speed & Time',
        'Sound FX',
        'Fun Presets',
      ]) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Precise trim'), findsNothing);
      expect(tools, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(tools, [EditorTool.stickers]);
      expect(find.text('Stickers'), findsNothing);
    },
  );

  testWidgets(
    'grouping keeps insertion and history available on a narrow timeline',
    (tester) async {
      await show(tester);
      for (final name in ['First', 'Second']) {
        controller.add(
          text: name,
          start: Duration.zero,
          end: const Duration(seconds: 2),
        );
      }
      await tester.pumpAndSettle();
      final add = find.bySemanticsLabel('Add layer');
      final undo = find.byTooltip('Undo');
      final redo = find.byTooltip('Redo');
      final origin = tester.getCenter(add);
      for (final name in ['First', 'Second']) {
        await tester.tap(find.bySemanticsLabel('Group layer · $name'));
        await tester.pumpAndSettle();
      }
      expect(find.byTooltip('Create group').hitTestable(), findsOneWidget);
      await tester.tap(add);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(tools, isEmpty);
      await tester.tap(find.byTooltip('Create group'));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, hasLength(2));
      expect(tester.getCenter(add), origin);
      expect(tester.getCenter(undo).dx, lessThan(tester.getCenter(redo).dx));
      await tester.tap(undo);
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, isEmpty);
      await tester.tap(redo);
      await tester.pumpAndSettle();
      expect(controller.selectedGroup, hasLength(2));
      for (final width in [
        416.0,
        560.0,
        568.0,
        570.0,
        680.0,
        780.0,
        990.0,
        1080.0,
        1240.0,
        1440.0,
      ]) {
        tester.view.physicalSize = Size(width, 620);
        await tester.pumpAndSettle();
        for (final button in [
          add,
          undo,
          redo,
          find.byTooltip('Duplicate layer'),
          find.byTooltip('Precise trim'),
          find.bySemanticsLabel('Original'),
          find.bySemanticsLabel('Square · 1:1'),
          find.bySemanticsLabel('Landscape · 16:9'),
          find.bySemanticsLabel('Portrait · 9:16'),
        ]) {
          expect(button.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        expect(find.byType(TrimControls), findsNothing);
        if (width == 416) {
          await tester.tap(find.bySemanticsLabel('Square · 1:1'));
          await tester.pumpAndSettle();
          expect(framing.applied, VideoCrop.square);
          expect(controller.selectedGroup, hasLength(2));
        }
      }
      expect(
        tester.getCenter(add).dx,
        lessThan(tester.getCenter(find.bySemanticsLabel('2 layers')).dx),
      );
      await controller.flush();
    },
  );
}
