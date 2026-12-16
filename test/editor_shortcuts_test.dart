import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/editor_shortcuts.dart';

void main() {
  testWidgets(
    'Space activates the focused control once, types in a field or plays on the background',
    (tester) async {
      var play = 0, clicks = 0;
      final background = FocusNode();
      addTearDown(background.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: Themes.dark,
          home: Scaffold(
            body: EditorShortcuts(
              onPlayback: () => play++,
              bindings: const {},
              child: Focus(
                focusNode: background,
                autofocus: true,
                child: Column(
                  children: [
                    CustomButton(
                      text: 'Add',
                      style: CustomButtonStyle.secondary,
                      onTap: () => clicks++,
                    ),
                    const TextField(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(play, 1);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
      expect(clicks, 1);
      expect(play, 1);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(play, 1);
      expect(clicks, 1);
    },
  );
}
