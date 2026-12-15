import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/crop_controls.dart';
import 'package:pam_punk_studio/src/editor/timeline_header.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

void main() {
  testWidgets('the simple timeline applies a crop and restores Original', (
    tester,
  ) async {
    final framing = CropController();
    addTearDown(framing.dispose);
    await tester.pumpWidget(
      _host(
        ListenableBuilder(
          listenable: framing,
          builder: (context, _) => TimelineHeader(
            crop: CropControls(controller: framing, enabled: true),
            onEdit: () {},
            loading: false,
            layerCount: 8,
            trimControls: const TrimControls(
              onSetStart: null,
              onSetEnd: null,
              onReset: null,
            ),
          ),
        ),
        maxWidth: 760,
      ),
    );
    final menu = find.byTooltip('Crop video');
    expect(
      tester.getCenter(menu).dy,
      closeTo(tester.getCenter(find.text('Timeline')).dy, 1),
    );
    await tester.tap(menu);
    await tester.pumpAndSettle();
    for (final label in ['Original', '1:1', '16:9', '9:16']) {
      expect(find.widgetWithText(MenuItemButton, label), findsOneWidget);
    }
    await tester.tap(find.widgetWithText(MenuItemButton, '16:9'));
    await tester.pumpAndSettle();
    expect(framing.applied, isNull);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(framing.applied, VideoCrop.wide);
    expect(find.text('8 layers'), findsOneWidget);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(MenuItemButton, 'Original'));
    await tester.pumpAndSettle();
    expect(framing.applied, isNull);
    expect(find.text('Apply'), findsNothing);
  });

  testWidgets(
    'Edit video stays beside the timeline controls in a narrow window',
    (tester) async {
      var edits = 0;
      Widget header() => TimelineHeader(
        onEdit: () => edits++,
        loading: false,
        layerCount: 0,
        trimControls: const TrimControls(
          onSetStart: null,
          onSetEnd: null,
          onReset: null,
        ),
      );
      final edit = find.text('Edit video');
      final trim = find.byType(TrimControls);
      for (final width in [740.0, 428.0]) {
        await tester.pumpWidget(_host(header(), maxWidth: width));
        expect(find.text('No layers'), findsNothing);
        if (width == 740) {
          expect(
            tester.getRect(find.text('Timeline')).right,
            lessThan(tester.getRect(edit).left),
          );
        }
        expect(
          tester.getCenter(edit).dy,
          closeTo(tester.getCenter(trim).dy, 1),
        );
        expect(tester.getRect(edit).right, lessThan(tester.getRect(trim).left));
      }
      await tester.tap(edit);
      expect(edits, 1);
    },
  );

  testWidgets('the layer count and Edit video open the same editor', (
    tester,
  ) async {
    var edits = 0;
    for (final count in [1, 8, 123]) {
      await tester.pumpWidget(
        _host(
          TimelineHeader(
            loading: false,
            layerCount: count,
            onEdit: () => edits++,
            trimControls: const TrimControls(
              onSetStart: null,
              onSetEnd: null,
              onReset: null,
            ),
          ),
          maxWidth: count == 1 ? 740 : 428,
          textScaler: TextScaler.linear(count == 123 ? 2 : 1),
        ),
      );
      final summary = find.text(count == 1 ? '1 layer' : '$count layers');
      final edit = find.text('Edit video');
      expect(summary, findsOneWidget);
      expect(
        tester.getRect(summary).right,
        lessThan(tester.getRect(edit).left),
      );
      expect(tester.takeException(), isNull);
      await tester.tap(summary);
      await tester.tap(edit);
      await tester.pumpAndSettle();
    }
    expect(edits, 6);
  });

  testWidgets(
    'loading layers blocks editing but keeps trim actions available',
    (tester) async {
      final actions = <String>[];
      await tester.pumpWidget(
        _host(
          TimelineHeader(
            loading: true,
            layerCount: 3,
            onEdit: () => actions.add('edit'),
            position: const Text('00:02 / 00:06'),
            trimControls: TrimControls(
              onSetStart: () => actions.add('start'),
              onSetEnd: null,
              onReset: null,
            ),
          ),
          textScaler: const TextScaler.linear(2),
        ),
      );
      expect(find.byTooltip('Loading layers…'), findsOneWidget);
      expect(find.text('3 layers'), findsNothing);
      expect(find.text('00:02 / 00:06'), findsOneWidget);
      await tester.tap(find.text('Edit video'));
      await tester.tap(find.text('Set start'));
      expect(actions, ['start']);
    },
  );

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

Widget _host(
  Widget controls, {
  TextScaler textScaler = TextScaler.noScaling,
  double maxWidth = 428,
}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: textScaler),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: controls,
            ),
          ),
        ),
      ),
    ),
  );
}
