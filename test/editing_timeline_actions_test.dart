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
import 'package:pam_punk_studio/src/export/encoding_plan.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

class _MemoryStore extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<List<Caption>> read(ClipFileKey key) async => const [];

  @override
  Future<void> write(ClipFileKey key, List<Caption> layers) async {}
}

void main() {
  late CaptionController controller;
  late CropController framing;
  final added = <EditorTool>[];

  Future<void> show(WidgetTester tester, {double width = 440}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 620);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    added.clear();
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
                  onAdd: added.add,
                  onSelect: (layer) => controller.select(layer.id),
                  onInspect: (_) {},
                  onInspectGroup: () {},
                  onTrim: () {},
                  onSeek: (_) {},
                  onReset: () {},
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

  testWidgets('the layer timeline can adjust, cancel and recenter a crop', (
    tester,
  ) async {
    await show(tester, width: 1240);
    final menu = find.byTooltip('Crop video');
    expect(
      tester.getCenter(menu).dy,
      closeTo(tester.getCenter(find.byTooltip('Add layer')).dy, 1),
    );
    Future<void> select(String ratio) async {
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(MenuItemButton, ratio));
      await tester.pumpAndSettle();
    }

    await select('9:16');
    final shifted = VideoCrop.vertical.positioned(.8, .5);
    framing.move(shifted);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(framing.applied, shifted);
    await select('1:1');
    await tester.tap(find.byTooltip('Cancel crop (Esc)'));
    await tester.pumpAndSettle();
    expect(framing.applied, shifted);
    await tester.tap(find.byTooltip('Adjust crop'));
    await tester.pumpAndSettle();
    expect(framing.draft.value, shifted);
    await tester.tap(find.text('Center crop'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(framing.applied, VideoCrop.vertical);
    expect(find.byTooltip('Add layer'), findsOneWidget);
    expect(added, isEmpty);
  });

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
      expect(find.text('Trim clip'), findsOneWidget);
      expect(added, isEmpty);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(added, [EditorTool.stickers]);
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
      final add = find.byTooltip('Add layer');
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
      expect(added, isEmpty);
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
      for (final width in [416.0, 560.0, 780.0, 1080.0, 1440.0]) {
        tester.view.physicalSize = Size(width, 620);
        await tester.pumpAndSettle();
        for (final button in [
          add,
          undo,
          redo,
          find.byTooltip('Duplicate layer'),
          find.byTooltip('Crop video'),
        ]) {
          expect(button.hitTestable(), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
      expect(
        tester.getCenter(add).dx,
        lessThan(tester.getCenter(find.text('2 layers')).dx),
      );
      await controller.flush();
    },
  );
}
