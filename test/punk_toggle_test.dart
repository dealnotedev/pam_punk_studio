import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';

void main() {
  late final check = find.bySemanticsLabel('Comments');
  late final toggle = find.bySemanticsLabel('Promote');

  testWidgets('only the indicators receive pointer hover and taps', (
    tester,
  ) async {
    await tester.pumpWidget(_app());
    expect(tester.getSize(check), const Size.square(19));
    expect(tester.getSize(toggle), const Size(46, 24));
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    // TestPointer uses device 1 for a mouse.
    MouseCursor? cursor() =>
        tester.binding.mouseTracker.debugDeviceActiveCursor(1);

    for (final (control, label) in [(check, 'Comments'), (toggle, 'Promote')]) {
      final bounds = tester.getRect(control);
      await mouse.moveTo(bounds.center);
      await tester.pump();
      expect(cursor(), SystemMouseCursors.click);
      for (final point in [
        tester.getTopLeft(find.text(label)) + const Offset(5, 5),
        bounds.topCenter - const Offset(0, 3),
        bounds.topRight + const Offset(-1, 1),
      ]) {
        await mouse.moveTo(point);
        await tester.pump();
        expect(cursor(), isNot(SystemMouseCursors.click));
        await tester.tapAt(point);
        await tester.pumpAndSettle();
      }
      expect(
        tester.widget<PunkCheckbox>(find.byType(PunkCheckbox)).value,
        isFalse,
      );
      expect(tester.widget<PunkSwitch>(find.byType(PunkSwitch)).value, isFalse);
    }
    await tester.tap(check);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(check),
      isSemantics(isChecked: true, hasToggledState: false),
    );
    expect(
      tester.getSemantics(toggle),
      isSemantics(isToggled: true, hasCheckedState: false),
    );
  });

  testWidgets(
    'Space and Enter activate the focused control before editor shortcuts',
    (tester) async {
      await tester.pumpWidget(_app());
      for (final control in [check, toggle]) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        expect(tester.getSemantics(control), isSemantics(isFocused: true));
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(control),
          control == check
              ? isSemantics(isChecked: true)
              : isSemantics(isToggled: true),
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(
          tester.getSemantics(control),
          control == check
              ? isSemantics(isChecked: false)
              : isSemantics(isToggled: false),
        );
      }
    },
  );

  testWidgets('an icon-only checkbox keeps a 24 px target around its box', (
    tester,
  ) async {
    var checked = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => PunkCheckbox.iconOnly(
                label: 'Group layer',
                value: checked,
                onChanged: (v) => setState(() => checked = v),
              ),
            ),
          ),
        ),
      ),
    );
    final target = find.bySemanticsLabel('Group layer');
    final bounds = tester.getRect(target);
    expect(bounds.size, const Size.square(24));
    // The box is 19 px. A click in the corner of the target still checks it.
    await tester.tapAt(bounds.topLeft + const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(checked, isTrue);
    await tester.tapAt(bounds.topLeft - const Offset(1, 1));
    await tester.pumpAndSettle();
    expect(checked, isTrue);
  });

  testWidgets('a mixed checkbox clears the selection on activation', (
    tester,
  ) async {
    final changes = <bool>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: Themes.dark,
        home: Scaffold(
          body: PunkCheckbox(
            label: 'Select all',
            value: false,
            mixed: true,
            onChanged: changes.add,
          ),
        ),
      ),
    );
    final control = find.bySemanticsLabel('Select all');
    expect(tester.getSemantics(control), isSemantics(isCheckStateMixed: true));
    await tester.tap(find.text('Select all'));
    expect(changes, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(changes, [false]);
    await tester.tap(control);
    expect(changes, [false, false]);
  });

  testWidgets('disabled controls have no tap action or keyboard focus', (
    tester,
  ) async {
    await tester.pumpWidget(_app(enabled: false));
    for (final control in [check, toggle]) {
      expect(
        tester.getSemantics(control),
        isSemantics(isEnabled: false, isFocusable: false, hasTapAction: false),
      );
    }
  });
}

Widget _app({bool enabled = true}) {
  var comments = false;
  var promote = false;
  return MaterialApp(
    theme: Themes.dark,
    home: Scaffold(
      body: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): () =>
              fail('Playback started'),
        },
        child: StatefulBuilder(
          builder: (context, setState) => Column(
            children: [
              PunkCheckbox(
                label: 'Comments',
                value: comments,
                onChanged: enabled ? (v) => setState(() => comments = v) : null,
              ),
              PunkSwitch(
                label: 'Promote',
                value: promote,
                onChanged: enabled ? (v) => setState(() => promote = v) : null,
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
