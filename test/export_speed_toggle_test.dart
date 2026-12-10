import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/export/export_speed_toggle.dart';

import 'punk_glyph_finder.dart';

void main() {
  testWidgets('the toggle selects GPU or CPU encoding', (tester) async {
    var speed = ExportSpeed.fast;
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => _app(
          ExportSpeedToggle(
            value: speed,
            onChanged: (value) => setState(() => speed = value),
          ),
        ),
      ),
    );

    expect(
      tester.getSemantics(find.text('Fast')),
      isSemantics(
        label: 'Fast',
        tooltip:
            'Encode on the GPU. Many times faster, with slightly less detail '
            'in longer clips.',
        isButton: true,
        isInMutuallyExclusiveGroup: true,
        isSelected: true,
        isEnabled: true,
      ),
    );
    expect(
      tester.getSemantics(find.text('Quality')),
      isSemantics(
        label: 'Quality',
        tooltip: 'Encode with x265 on the CPU. Best detail, but slower.',
        isSelected: false,
        isEnabled: true,
      ),
    );
    // Both options share the width of the wider label.
    expect(
      tester.getSize(find.byType(InkWell).first).width,
      tester.getSize(find.byType(InkWell).last).width,
    );

    await tester.tap(find.text('Quality'));
    await tester.pump();
    expect(speed, ExportSpeed.quality);
    expect(
      tester.getSemantics(find.text('Quality')),
      isSemantics(isSelected: true),
    );

    await tester.tap(find.text('Fast'));
    await tester.pump();
    expect(speed, ExportSpeed.fast);
  });

  testWidgets('keyboard focus reaches the options and Enter selects', (
    tester,
  ) async {
    final changes = <ExportSpeed>[];
    await tester.pumpWidget(
      _app(ExportSpeedToggle(value: ExportSpeed.fast, onChanged: changes.add)),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      tester.getSemantics(find.text('Fast')),
      isSemantics(label: 'Fast', isFocusable: true, isFocused: true),
    );

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(
      tester.getSemantics(find.text('Quality')),
      isSemantics(label: 'Quality', isFocused: true),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(changes, [ExportSpeed.quality]);
  });

  testWidgets('an unavailable GPU encoder disables the fast option', (
    tester,
  ) async {
    final changes = <ExportSpeed>[];
    await tester.pumpWidget(
      _app(
        ExportSpeedToggle(
          value: ExportSpeed.quality,
          fastUnavailableReason: 'No supported GPU encoder was found.',
          onChanged: changes.add,
        ),
      ),
    );

    await tester.tap(find.text('Fast'));
    await tester.pump();
    expect(changes, isEmpty);
    expect(
      tester.getSemantics(find.text('Fast')),
      isSemantics(
        isEnabled: false,
        isSelected: false,
        tooltip: 'No supported GPU encoder was found.',
      ),
    );
  });

  testWidgets('the toggle is locked during an export', (tester) async {
    await tester.pumpWidget(
      _app(const ExportSpeedToggle(value: ExportSpeed.fast, onChanged: null)),
    );

    await tester.tap(find.text('Quality'));
    await tester.pump();
    expect(
      tester.getSemantics(find.text('Fast')),
      isSemantics(isEnabled: false, isSelected: true),
    );
    expect(
      tester.getSemantics(find.text('Quality')),
      isSemantics(isEnabled: false, isSelected: false),
    );
  });

  testWidgets('the compact toggle keeps the names in semantics', (
    tester,
  ) async {
    final changes = <ExportSpeed>[];
    await tester.pumpWidget(
      _app(
        ExportSpeedToggle(
          value: ExportSpeed.fast,
          compact: true,
          onChanged: changes.add,
        ),
      ),
    );

    expect(find.text('Fast'), findsNothing);
    expect(find.text('Quality'), findsNothing);
    expect(find.bySemanticsLabel('Quality'), findsOneWidget);
    expect(tester.getSize(find.byType(ExportSpeedToggle)).width, lessThan(80));

    await tester.tap(findPunkGlyph(PunkGlyph.diamond));
    await tester.pump();
    expect(changes, [ExportSpeed.quality]);
  });
}

Widget _app(Widget toggle) => MaterialApp(
  localizationsDelegates: const [
    AppLocalizations.delegate,
    ...GlobalMaterialLocalizations.delegates,
  ],
  supportedLocales: AppLocalizations.supportedLocales,
  theme: Themes.dark,
  home: Scaffold(body: Center(child: toggle)),
);
