import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/src/app/ui/punk_input_border.dart';
import 'package:pam_punk_studio/src/app/ui/punk_text_field.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';

void main() {
  test('the input theme distinguishes hover, focus and validation errors', () {
    for (final theme in [Themes.dark, Themes.light]) {
      final border =
          theme.inputDecorationTheme.border! as WidgetStateInputBorder;
      final idle = border.resolve({});
      expect(idle, isA<PunkInputBorder>());
      expect(idle.borderSide, BorderSide.none);
      expect(border.resolve({WidgetState.hovered}), isNot(idle));
      expect(
        border
            .resolve({WidgetState.focused, WidgetState.hovered})
            .borderSide
            .color,
        theme.accentColor,
      );
      expect(
        border
            .resolve({WidgetState.focused, WidgetState.error})
            .borderSide
            .color,
        theme.colorScheme.error,
      );
      final path = idle.getOuterPath(const Rect.fromLTWH(0, 0, 120, 40));
      expect(path.contains(const Offset(1, 1)), isFalse);
      expect(path.contains(const Offset(119, 1)), isFalse);
      expect(path.contains(const Offset(1, 39)), isFalse);
      expect(path.contains(const Offset(119, 39)), isFalse);
      expect(path.contains(const Offset(60, 1)), isTrue);
    }
  });

  testWidgets('the counter flags long drafts without truncating them', (
    tester,
  ) async {
    final controller = TextEditingController(text: 'Hi');
    addTearDown(controller.dispose);
    final theme = Themes.dark;
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: PunkTextField(
              label: 'Caption',
              controller: controller,
              limit: 4,
              onChanged: (_) {},
            ),
          ),
        ),
      ),
    );
    final field = find.byType(TextField);
    final label = find.text('Caption');
    Color? colorOf(Finder text) => tester.widget<Text>(text).style?.color;
    expect(
      tester.getBottomLeft(label).dy,
      lessThan(tester.getTopLeft(field).dy),
    );
    expect(find.text('2 / 4'), findsOneWidget);
    await tester.enterText(field, '🎮🎮');
    await tester.pump();
    expect(find.text('4 / 4'), findsOneWidget);
    expect(colorOf(label), theme.accentColor);
    await tester.enterText(field, '🎮🎮!');
    await tester.pump();
    expect(controller.text, '🎮🎮!');
    expect(colorOf(find.text('5 / 4')), theme.colorScheme.error);
    expect(colorOf(label), theme.colorScheme.error);
    controller.clear();
    await tester.pump();
    expect(colorOf(find.text('0 / 4')), theme.textColorSecondary);
    expect(colorOf(label), theme.accentColor);
  });
}
