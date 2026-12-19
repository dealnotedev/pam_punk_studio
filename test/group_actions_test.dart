import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/punk_dialog.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/group_actions.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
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
  late Set<int> checked;
  late bool inspected;

  Future<void> load(
    WidgetTester tester, {
    int count = 2,
    bool compact = false,
    VoidCallback? onSavePreset,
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
                  onSavePreset: onSavePreset,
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

  CustomButton button(WidgetTester tester, String text) =>
      tester.widget<CustomButton>(find.widgetWithText(CustomButton, text));

  testWidgets('Enter groups checked layers and clears the selection', (
    tester,
  ) async {
    await load(tester);
    expect(find.byTooltip('Create group'), findsNothing);
    await tap(tester, 'Group (2)');
    expect(find.text('Create group'), findsOneWidget);
    expect(button(tester, 'Cancel').style, CustomButtonStyle.outlined);
    expect(button(tester, 'Create').style, CustomButtonStyle.primary);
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

  for (final compact in [false, true]) {
    testWidgets(
      'checked layers join the selected group in one step (compact: $compact)',
      (tester) async {
        await load(tester, count: 0, compact: compact);
        final pair = controller.layers.map((l) => l.id).toSet();
        expect(controller.groupLayers(pair, 'Pals'), isTrue);
        final member = controller.selected!;
        controller.add(start: Duration.zero, end: const Duration(seconds: 2));
        final extra = controller.selected!;
        checked = {extra.id};
        controller.select(member.id);
        await tester.pumpAndSettle();
        expect(
          tester.getSize(find.byType(GroupActions)).width,
          lessThanOrEqualTo(compact ? 112 : 178),
        );
        await tester.tap(find.byTooltip('Add to group · Pals'));
        await tester.pumpAndSettle();
        expect(checked, isEmpty);
        expect(controller.selected!.id, member.id);
        expect(controller.selectedGroup.map((l) => l.id), contains(extra.id));
        expect(controller.selectedGroup, hasLength(3));
        controller.undo();
        expect(controller.selectedGroup, hasLength(2));
        await controller.flush();
      },
    );
  }

  testWidgets('grouping a layer that shows in every play says it splits', (
    tester,
  ) async {
    await load(tester, count: 1);
    final legacy = checked.single;
    expect(
      controller.addTime(
        timing: const TimeEdit(kind: TimeKind.replay),
        start: Duration.zero,
        end: const Duration(seconds: 1),
      ),
      isTrue,
    );
    checked.add(controller.selected!.id);
    controller.select(legacy);
    await tester.pumpAndSettle();
    await tap(tester, 'Group (2)');
    expect(
      find.text(
        'One layer shows in every play of a replay. Grouping makes it one '
        'layer per play, and each play then changes on its own.',
      ),
      findsOneWidget,
    );
    await tap(tester, 'Create');
    expect(controller.layers.where((l) => l.groupId != null), hasLength(3));

    // Adding another one to the group asks first.
    final other = controller.layers.firstWhere((l) => l.groupId == null).id;
    controller.select(controller.layers.firstWhere((l) => l.isTime).id);
    checked.add(other);
    await tester.pumpAndSettle();
    await tap(tester, 'Add to group (1)');
    expect(find.text('Add to group · Group 1'), findsOneWidget);
    await tap(tester, 'Cancel');
    expect(controller.layers.where((l) => l.groupId == null), hasLength(1));
    await tap(tester, 'Add to group (1)');
    await tester.tap(find.widgetWithText(CustomButton, 'Add to group'));
    await tester.pumpAndSettle();
    expect(controller.layers.where((l) => l.groupId == null), isEmpty);
    await controller.flush();
  });

  testWidgets('a member leaves its group from the group menu', (tester) async {
    await load(tester, count: 0);
    final ids = controller.layers.map((l) => l.id).toSet();
    controller.add(start: Duration.zero, end: const Duration(seconds: 2));
    expect(
      controller.groupLayers({...ids, controller.selected!.id}, 'Trio'),
      isTrue,
    );
    final member = controller.selected!;
    await tester.pumpAndSettle();
    await tap(tester, 'Group');
    await tester.tap(find.textContaining('Remove from group · '));
    await tester.pumpAndSettle();
    expect(controller.selected!.id, member.id);
    expect(controller.selected!.groupId, isNull);
    expect(controller.layers.where((l) => l.groupName == 'Trio'), hasLength(2));
    controller.undo();
    expect(controller.selected!.groupName, 'Trio');
    await controller.flush();
  });

  testWidgets(
    'an old confirmation cannot remove a newly selected group with the same name',
    (tester) async {
      await load(tester);
      await tap(tester, 'Group (2)');
      await tester.sendKeyEvent(LogicalKeyboardKey.numpadEnter);
      await tester.pumpAndSettle();
      final first = controller.selected!;
      controller.add(start: Duration.zero, end: const Duration(seconds: 2));
      controller.duplicate();
      final pair = controller.layers.skip(2).map((layer) => layer.id).toSet();
      expect(controller.groupLayers(pair, 'Group 1'), isTrue);
      final before = controller.layers;
      controller.select(first.id);
      await tester.pumpAndSettle();
      await tap(tester, 'Group');
      expect(
        tester.widget<Text>(find.text('Remove group')).style!.color,
        Themes.dark.colorScheme.error,
      );
      expect(
        tester.widget<Text>(find.text('Ungroup')).style!.color,
        isNot(Themes.dark.colorScheme.error),
      );
      await tap(tester, 'Remove group');
      controller.select(pair.first);
      await tester.pumpAndSettle();
      await tap(tester, 'Remove all layers');
      expect(controller.layers, before);
      expect(controller.selected!.id, pair.first);
      await controller.flush();
    },
  );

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
    await tap(tester, 'Create');
    await tap(tester, 'Group');
    await tap(tester, 'Edit group');
    expect(inspected, isTrue);
    await tap(tester, 'Group');
    await tap(tester, 'Rename group');
    expect(find.text('Rename group'), findsOneWidget);
    final input = find.byType(TextField);
    await tester.enterText(input, '   ');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(input, findsOneWidget);
    expect(button(tester, 'Rename').onTap, isNull);
    await tester.enterText(input, 'Highlight');
    await tester.pumpAndSettle();
    await tap(tester, 'Rename');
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
    expect(find.text('Remove group and layers?'), findsOneWidget);
    expect(find.widgetWithText(PunkDialogItem, 'Group 1'), findsOneWidget);
    expect(find.textContaining('2 layers from the timeline'), findsOneWidget);
    expect(button(tester, 'Cancel').style, CustomButtonStyle.primary);
    expect(
      button(tester, 'Remove all layers').style,
      CustomButtonStyle.outlined,
    );
    expect(controller.selectedGroup, hasLength(2));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.selectedGroup, hasLength(2));
    await tap(tester, 'Group');
    await tap(tester, 'Remove group');
    await tap(tester, 'Remove all layers');
    expect(controller.layers, isEmpty);
    controller.undo();
    expect(controller.selectedGroup, hasLength(2));
    await controller.flush();
  });

  for (final compact in [false, true]) {
    testWidgets(
      'checked layers and groups offer Save as preset (compact: $compact)',
      (tester) async {
        var saves = 0;
        await load(tester, compact: compact, onSavePreset: () => saves++);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('Save as preset'));
        await tester.pumpAndSettle();
        expect(saves, 1);
        await tap(tester, compact ? '2' : 'Group (2)');
        await tap(tester, 'Create');
        await tap(tester, 'Group');
        await tap(tester, 'Save as preset');
        expect(saves, 2);
        await tap(tester, 'Group');
        await tap(tester, 'Duplicate group');
        expect(controller.layers, hasLength(4));
        expect(controller.groupSelected, isTrue);
        expect(controller.selectedGroup, hasLength(2));
        await controller.flush();
      },
    );
  }

  testWidgets('removing a group of one layer uses the singular', (
    tester,
  ) async {
    await load(tester, count: 0);
    final solo = controller.layers.first.copyWith(id: 0);
    expect(controller.addPreset('Solo', [solo]), isTrue);
    await tester.pumpAndSettle();
    await tap(tester, 'Group');
    await tap(tester, 'Remove group');
    expect(
      find.textContaining('This removes 1 layer from the timeline.'),
      findsOneWidget,
    );
    await tap(tester, 'Remove all layers');
    expect(controller.layers, hasLength(2));
    await controller.flush();
  });
}
