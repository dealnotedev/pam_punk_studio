import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';

void main() {
  testWidgets('trim actions have distinct pointer and keyboard targets', (
    tester,
  ) async {
    final actions = <String>[];
    await tester.pumpWidget(
      _host(
        TrimControls(
          onSetStart: () => actions.add('start'),
          onSetEnd: () => actions.add('end'),
          onReset: () => actions.add('reset'),
        ),
      ),
    );

    const tooltips = ['Set start here', 'Set end here', 'Use the whole clip'];
    for (final tooltip in tooltips) {
      expect(find.semantics.byLabel(tooltip), findsOneWidget);
      final button = find.descendant(
        of: find.byWidgetPredicate(
          (widget) => widget is Tooltip && widget.message == tooltip,
        ),
        matching: find.byType(TextButton),
      );
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(actions, ['start', 'end', 'reset', 'start']);
  });

  testWidgets('the trim group fits a narrow timeline with enlarged text', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(
        const TrimControls(onSetStart: null, onSetEnd: null, onReset: null),
        textScaler: const TextScaler.linear(2),
      ),
    );

    final buttons = find.byType(TextButton);
    expect(buttons, findsNWidgets(3));
    for (final button in tester.widgetList<TextButton>(buttons)) {
      expect(button.enabled, isFalse);
    }
    final bounds = tester.getRect(find.byType(TrimControls));
    expect(bounds.width, lessThanOrEqualTo(428));
    expect(tester.takeException(), isNull);
  });
}

Widget _host(Widget controls, {TextScaler textScaler = TextScaler.noScaling}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 428),
              child: controls,
            ),
          ),
        ),
      ),
    ),
  );
}
