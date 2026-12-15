import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/group_actions.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

class _Store extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 1, modifiedAtUs: 0);
  @override
  Future<List<Caption>> read(ClipFileKey key) async => const [];
  @override
  Future<void> write(ClipFileKey key, List<Caption> layers) async {}
}

void main() {
  late CaptionController controller;
  late Set<int> checked;
  late bool inspected;

  Future<void> load(
    WidgetTester tester, {
    int count = 2,
    bool compact = false,
  }) async {
    controller = CaptionController(store: _Store());
    addTearDown(controller.dispose);
    await controller.open(
      const VideoInfo(
        path: 'clip.mp4',
        duration: Duration(seconds: 8),
        hasAudio: true,
      ),
    );
    controller.add(start: Duration.zero, end: const Duration(seconds: 1));
    controller.duplicate();
    checked = controller.layers.take(count).map((l) => l.id).toSet();
    inspected = false;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: Themes.dark,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => ListenableBuilder(
                listenable: controller,
                builder: (context, _) => GroupActions(
                  controller: controller,
                  checked: checked,
                  compact: compact,
                  onClear: () => setState(checked.clear),
                  onInspectGroup: () => inspected = true,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final size = tester.getSize(find.byType(GroupActions));
    expect(size.width, lessThanOrEqualTo(compact ? 112 : 178));
    expect(size.height, lessThanOrEqualTo(36));
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('Enter groups checked layers and clears the selection', (
    tester,
  ) async {
    await load(tester);
    expect(find.byTooltip('Create group'), findsNothing);
    await tap(tester, 'Group (2)');
    final input = find.byType(TextField);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    final field = tester.widget<TextField>(input).controller!;
    expect(field.selection.textInside(field.text), 'Group 1');
    await tester.enterText(input, '  Countdown  ');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(input, findsNothing);
    expect(checked, isEmpty);
    expect(controller.selectedGroup.map((l) => l.groupName), [
      'Countdown',
      'Countdown',
    ]);
    controller.undo();
    expect(controller.selectedGroup, isEmpty);
    await controller.flush();
  });

  testWidgets('one checked layer can be cleared but cannot form a group', (
    tester,
  ) async {
    await load(tester, count: 1, compact: true);
    expect(
      find.byTooltip('Select at least two layers to group them'),
      findsOneWidget,
    );
    await tap(tester, '1');
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.byTooltip('Clear selection'));
    await tester.pumpAndSettle();
    expect(checked, isEmpty);
    expect(controller.selectedGroup, isEmpty);
    await controller.flush();
  });

  testWidgets('group menu opens the inspector and keeps rename reversible', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 378);
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await load(tester, compact: true);
    await tap(tester, '2');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(checked, hasLength(2));
    await tap(tester, '2');
    await tap(tester, 'Create group');
    await tap(tester, 'Group');
    await tap(tester, 'Edit group');
    expect(inspected, isTrue);
    await tap(tester, 'Group');
    await tap(tester, 'Rename group');
    final input = find.byType(TextField);
    await tester.enterText(input, '   ');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(input, findsOneWidget);
    await tester.enterText(input, 'Highlight');
    await tester.pumpAndSettle();
    await tap(tester, 'Rename group');
    expect(controller.selected!.groupName, 'Highlight');
    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.selected!.groupName, 'Group 1');
    await tap(tester, 'Group');
    await tap(tester, 'Ungroup');
    expect(controller.selectedGroup, isEmpty);
    expect(controller.layers, hasLength(2));
    controller.undo();
    await tester.pumpAndSettle();
    await tap(tester, 'Group');
    await tap(tester, 'Remove group');
    expect(controller.layers, isEmpty);
    controller.undo();
    expect(controller.selectedGroup, hasLength(2));
    await controller.flush();
  });
}
