import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/src/app/ui/menu.dart';
import 'package:pam_punk_studio/src/app/ui/punk_dropdown.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';

import 'punk_glyph_finder.dart';

void main() {
  testWidgets('context menu skips dividers and closes before selecting', (
    tester,
  ) async {
    final controller = PunkContextMenuController();
    final events = <String>[];
    await tester.pumpWidget(
      _app(
        PunkContextMenu<String>(
          controller: controller,
          onOpen: () => events.add('open'),
          onClose: () => events.add('close'),
          onSelected: events.add,
          items: const [
            PunkMenuItem(value: 'play', label: 'Play'),
            PunkMenuItem(
              value: 'tags',
              label: 'Edit tags…',
              dividerBefore: true,
            ),
          ],
          child: const Text('Clip'),
        ),
      ),
    );
    controller.open(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(find.byType(PunkDivider), findsOneWidget);
    expect(events, ['open']);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(events, ['open', 'close', 'tags']);
    expect(controller.isOpen, isFalse);
    controller.open(const Offset(20, 20));
    await tester.pumpAndSettle();
    await _press(tester, LogicalKeyboardKey.escape);
    expect(events, ['open', 'close', 'tags', 'open', 'close']);
  });

  testWidgets('context menu placement uses the actual width up to the edge', (
    tester,
  ) async {
    final controller = PunkContextMenuController();
    await tester.pumpWidget(
      _app(
        PunkContextMenu<String>(
          controller: controller,
          title: 'Clip',
          onSelected: (_) {},
          items: const [PunkMenuItem(value: 'play', label: 'Play')],
          child: const SizedBox.expand(),
        ),
      ),
    );
    final panel = find
        .ancestor(of: find.text('Clip'), matching: find.byType(Material))
        .first;
    // The short menu fits to the right even though its maximum width does not.
    const nearRight = Offset(600, 50);
    controller.open(nearRight);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(panel), nearRight);
    controller.close();
    await tester.pumpAndSettle();

    const corner = Offset(798, 598);
    controller.open(corner);
    await tester.pumpAndSettle();
    expect(tester.getBottomRight(panel), corner);
  });

  testWidgets('a clipped context menu title stays ellipsized on hover', (
    tester,
  ) async {
    final controller = PunkContextMenuController();
    final file = 'video' * 20;
    await tester.pumpWidget(
      _app(
        PunkContextMenu<String>(
          controller: controller,
          title: file,
          onSelected: (_) {},
          items: const [PunkMenuItem(value: 'play', label: 'Play')],
          child: const Text('Clip'),
        ),
      ),
    );
    controller.open(const Offset(795, 580));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.text(file)).overflow,
      TextOverflow.ellipsis,
    );
    expect(tester.getSize(find.text(file)).width, lessThan(320));
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer();
    await mouse.moveTo(tester.getCenter(find.text(file)));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.byTooltip(file), findsNothing);
    expect(find.text(file, findRichText: true), findsOneWidget);
    expect(find.text('Play').hitTestable(), findsOneWidget);
    await mouse.removePointer();
  });

  testWidgets('choice menus keep the arrow at the right edge', (tester) async {
    const items = [
      PunkMenuItem(value: 1, label: 'None'),
      PunkMenuItem(value: 2, label: 'Impacts', icon: PunkGlyph.lightning),
      PunkMenuItem(value: 3, label: 'A long label that exceeds the menu width'),
    ];
    for (final item in items) {
      await tester.pumpWidget(
        _app(
          SizedBox(
            width: 240,
            child: PunkMenu<int>.choice(
              value: item.value,
              items: items,
              onSelected: (_) {},
            ),
          ),
        ),
      );
      final menu = tester.getRect(find.byType(PunkMenu<int>));
      final arrow = tester.getRect(findPunkGlyph(PunkGlyph.chevronDown));
      expect(menu.right - arrow.right, 8);
      final label = tester.getRect(find.text(item.label));
      if (item.icon case final icon?) {
        final leading = tester.getRect(findPunkGlyph(icon));
        expect(leading.left - menu.left, 8);
        expect(label.left - leading.right, 6);
      } else {
        expect(label.left - menu.left, 8);
      }
      expect(label.right, lessThanOrEqualTo(arrow.left - 6));
    }
  });

  testWidgets('holding an activation key does not make an implicit choice', (
    tester,
  ) async {
    final changes = <int>[];
    await tester.pumpWidget(
      _app(
        PunkMenu<int>.choice(
          placeholder: 'Choose',
          value: null,
          items: const [PunkMenuItem(value: 1, label: 'Private')],
          onSelected: changes.add,
        ),
      ),
    );
    await _press(tester, LogicalKeyboardKey.tab);
    for (final key in [LogicalKeyboardKey.enter, LogicalKeyboardKey.space]) {
      await tester.sendKeyDownEvent(key);
      await tester.pumpAndSettle();
      await tester.sendKeyRepeatEvent(key);
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(changes, isEmpty);
      expect(find.text('Private'), findsOneWidget);
      await _press(tester, LogicalKeyboardKey.escape);
    }
  });

  testWidgets('outside clicks dismiss without triggering the control below', (
    tester,
  ) async {
    final events = <String>[];
    await tester.pumpWidget(
      _app(
        Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            InkWell(onTap: () => events.add('play'), child: const Text('Play')),
            PunkMenu<String>.choice(
              placeholder: 'Select a speed',
              value: null,
              onClose: () => events.add('close'),
              onSelected: events.add,
              items: const [PunkMenuItem(value: 'fast', label: 'Fast')],
            ),
          ],
        ),
      ),
    );
    await tester.tap(find.text('Select a speed'));
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('Fast')).dy,
      lessThan(tester.getTopLeft(find.text('Select a speed')).dy),
    );
    await tester.tap(find.text('Play'));
    await tester.pumpAndSettle();
    expect(events, ['close']);
    expect(find.text('Fast'), findsNothing);
    await tester.tap(find.text('Play'));
    expect(events, ['close', 'play']);
  });

  testWidgets('an empty or disabled menu closes and loses its tap action', (
    tester,
  ) async {
    final changes = <int>[];
    Widget menu({bool enabled = true, bool empty = false}) => _app(
      PunkMenu<int>(
        label: 'Tools',
        onSelected: enabled ? changes.add : null,
        items: [if (!empty) const PunkMenuItem(value: 1, label: 'Reset')],
      ),
    );
    for (final disabled in [menu(enabled: false), menu(empty: true)]) {
      await tester.pumpWidget(menu());
      await tester.tap(find.text('Tools'));
      await tester.pumpAndSettle();
      expect(find.text('Reset'), findsOneWidget);
      expect(
        tester.getSemantics(find.text('Tools')),
        isSemantics(isExpanded: true),
      );
      await tester.pumpWidget(disabled);
      await tester.pumpAndSettle();
      expect(find.text('Reset'), findsNothing);
      expect(
        tester.getSemantics(find.text('Tools')),
        isSemantics(isExpanded: false, isEnabled: false, hasTapAction: false),
      );
    }
    expect(changes, isEmpty);
  });

  testWidgets('a short viewport brings the current choice into view', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(280, 220);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final changes = <int>[];
    await tester.pumpWidget(
      _app(
        MediaQuery(
          data: MediaQueryData.fromView(tester.view)
              .copyWith(textScaler: const TextScaler.linear(2)),
          child: PunkMenu<int>.choice(
            value: 19,
            onSelected: changes.add,
            menuConstraints: const BoxConstraints(
              maxWidth: 240,
              maxHeight: 150,
            ),
            items: [
              for (int i = 0; i < 20; i++)
                PunkMenuItem(value: i, label: 'Item $i', icon: PunkGlyph.tag),
            ],
          ),
        ),
      ),
    );
    await tester.tap(find.text('Item 19'));
    await tester.pumpAndSettle();
    expect(find.text('Item 19').last.hitTestable(), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    expect(find.text('Item 18').hitTestable(), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(changes, [18]);
  });

  testWidgets('a dropdown stays empty until a current option is chosen', (
    tester,
  ) async {
    final changes = <int>[];
    Widget field({required bool allowPublic}) => _app(
      SizedBox(
        width: 240,
        child: PunkDropdown<int>(
          label: 'Visibility',
          placeholder: 'Choose',
          value: null,
          onChanged: changes.add,
          options: [
            const PunkDropdownOption(
              value: 1,
              label: 'Private',
              icon: PunkGlyph.lock,
            ),
            PunkDropdownOption(
              value: 2,
              label: 'Public',
              icon: PunkGlyph.globe,
              disabledReason: allowPublic ? null : 'Private account',
            ),
          ],
        ),
      ),
    );
    await tester.pumpWidget(field(allowPublic: true));
    await tester.tap(find.text('Choose'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Private')),
      isSemantics(isSelected: false),
    );
    await tester.pumpWidget(field(allowPublic: false));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Public')),
      isSemantics(isEnabled: false, hint: 'Private account'),
    );
    await tester.tap(find.text('Public'));
    await tester.pumpAndSettle();
    expect(changes, isEmpty);
    await tester.tap(find.text('Private'));
    await tester.pumpAndSettle();
    expect(changes, [1]);
    expect(find.text('Choose'), findsOneWidget);
  });

  testWidgets('dropdown hover ink follows all rounded corners', (tester) async {
    await tester.pumpWidget(
      _app(
        RepaintBoundary(
          child: SizedBox(
            width: 240,
            child: PunkDropdown<int>(
              label: 'Visibility',
              placeholder: 'Choose',
              value: 1,
              options: const [
                PunkDropdownOption(
                  value: 1,
                  label: 'Public',
                  icon: PunkGlyph.globe,
                ),
              ],
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    final field = find.byType(InputDecorator);
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.ancestor(of: field, matching: find.byType(RepaintBoundary)).first,
    );

    Future<List<int>> pixels() async {
      final samples = await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final data = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          int pixel(int x, int y) => data.getUint32(4 * (y * image.width + x));

          return [
            pixel(1, 1),
            pixel(image.width - 2, 1),
            pixel(1, image.height - 2),
            pixel(image.width - 2, image.height - 2),
            pixel(image.width ~/ 2, image.height ~/ 2),
          ];
        } finally {
          image.dispose();
        }
      });
      return samples!;
    }

    final idle = await pixels();
    final mouse = await tester.createGesture(kind: ui.PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(field));
    await tester.pumpAndSettle();

    final hovered = await pixels();
    expect(hovered.take(4), idle.take(4));
    expect(hovered.last, isNot(idle.last));
    await mouse.removePointer();
  });

  testWidgets('actions expose check states and skip unavailable entries', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      _app(
        PunkMenu<String>(
          icon: PunkGlyph.movie,
          tooltip: 'Clip actions',
          onOpen: () => actions.add('open'),
          onClose: () => actions.add('close'),
          onSelected: actions.add,
          items: const [
            PunkMenuItem(value: 'rename', label: 'Rename', enabled: false),
            PunkMenuItem(value: 'loop', label: 'Loop', checked: true),
            PunkMenuItem(
              value: 'move',
              label: 'Move',
              icon: PunkGlyph.folderOpen,
              disabledReason: 'Choose a folder first',
            ),
            PunkMenuItem(value: 'copy', label: 'Copy', icon: PunkGlyph.copy),
          ],
        ),
      ),
    );

    await tester.tap(find.bySemanticsLabel('Clip actions'));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Loop')),
      isSemantics(isChecked: true),
    );
    expect(
      tester.getSemantics(find.text('Move')),
      isSemantics(
        isEnabled: false,
        hasTapAction: false,
        hint: 'Choose a folder first',
      ),
    );
    expect(
      tester.getTopLeft(find.text('Loop')).dx,
      tester.getTopLeft(find.text('Copy')).dx,
    );
    await tester.tap(find.text('Move'));
    await tester.pumpAndSettle();
    expect(actions, ['open']);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(actions, ['open', 'close', 'copy']);
  });

  testWidgets('keyboard starts on the choice and keeps Space in the menu', (
    tester,
  ) async {
    final actions = <Object>[];
    await tester.pumpWidget(
      _app(
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                actions.add('play'),
          },
          child: PunkMenu<int>.choice(
            value: 2,
            onSelected: actions.add,
            items: const [
              PunkMenuItem(value: 1, label: 'One'),
              PunkMenuItem(value: 2, label: 'Two'),
              PunkMenuItem(value: 3, label: 'Three'),
            ],
          ),
        ),
      ),
    );

    await _press(tester, LogicalKeyboardKey.tab);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    expect(find.text('One'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.arrowDown);
    await _press(tester, LogicalKeyboardKey.space);
    expect(actions, [3]);
    expect(find.text('Three'), findsNothing);
    expect(
      tester.getSemantics(find.text('Two')),
      isSemantics(isFocused: true, isExpanded: false),
    );

    await _press(tester, LogicalKeyboardKey.space);
    expect(find.text('Three'), findsOneWidget);
    await _press(tester, LogicalKeyboardKey.escape);
    expect(find.text('Three'), findsNothing);
    expect(actions, [3]);
    await _press(tester, LogicalKeyboardKey.enter);
    await _press(tester, LogicalKeyboardKey.arrowUp);
    await _press(tester, LogicalKeyboardKey.enter);
    expect(actions, [3, 1]);
  });
}

Widget _app(Widget menu) => MaterialApp(
  theme: Themes.light,
  home: Scaffold(body: Center(child: menu)),
);

Future<void> _press(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyEvent(key);
  await tester.pumpAndSettle();
}
