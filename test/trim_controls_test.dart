import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/crop_controls.dart';
import 'package:pam_punk_studio/src/editor/timeline_header.dart';
import 'package:pam_punk_studio/src/editor/trim_controls.dart';
import 'package:pam_punk_studio/src/export/encoding_plan.dart';

void main() {
  testWidgets('the simple timeline changes framing beside trim in one click', (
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
    final trim = find.byType(TrimControls);
    final toggle = find.byType(CropControls);
    final bounds = tester.getRect(toggle);
    expect(
      bounds.center.dy,
      closeTo(tester.getCenter(find.text('Timeline')).dy, 1),
    );
    expect(bounds.center.dy, closeTo(tester.getCenter(trim).dy, 1));
    expect(tester.getRect(trim).left - bounds.right, inInclusiveRange(4, 14));
    expect(
      find.descendant(of: toggle, matching: find.byType(Text)),
      findsNothing,
    );
    for (final (label, crop) in [
      ('Landscape · 16:9', VideoCrop.wide),
      ('Portrait · 9:16', VideoCrop.vertical),
      ('Square · 1:1', VideoCrop.square),
      ('Original', null),
    ]) {
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pumpAndSettle();
      expect(framing.applied, crop);
      expect(framing.editing, isFalse);
      expect(tester.getRect(toggle), bounds);
      expect(find.bySemanticsLabel(label), findsOneWidget);
      expect(find.text('8 layers'), findsOneWidget);
      expect(find.text('Set start'), findsOneWidget);
      expect(find.text('Set end'), findsOneWidget);
    }
  });

  testWidgets(
    'only a second click opens repositioning and preserves the offset',
    (tester) async {
      final framing = CropController();
      addTearDown(framing.dispose);
      await tester.pumpWidget(
        _host(
          ListenableBuilder(
            listenable: framing,
            builder: (context, _) => Column(
              children: [
                CropControls(controller: framing, enabled: true),
                if (framing.editing)
                  CropAdjustmentActions(controller: framing, enabled: true),
              ],
            ),
          ),
        ),
      );
      Future<void> click(Finder target) async {
        await tester.tap(target);
        await tester.pumpAndSettle();
      }

      final square = find.bySemanticsLabel('Square · 1:1');
      final center = find.byTooltip('Center crop');
      await click(square);
      expect(center, findsNothing);
      final hint = tester.widget<Tooltip>(
        find.descendant(of: square, matching: find.byType(Tooltip)),
      );
      expect(hint.message, contains('Click again to reposition'));
      await click(square);
      expect(
        find.text('Drag or use arrow keys · Enter to apply · Esc to discard'),
        findsOneWidget,
      );
      final offset = VideoCrop.square.positioned(.8, .5);
      framing.move(offset);
      await click(find.byTooltip('Apply crop (Enter)'));
      expect(framing.applied, offset);
      await click(square);
      expect(framing.draft.value, offset);
      await click(center);
      expect(framing.draft.value, VideoCrop.square);
      await click(find.byTooltip('Discard move (Esc)'));
      expect(framing.applied, offset);
      await click(square);
      await click(center);
      await click(square);
      expect(framing.applied, VideoCrop.square);
      expect(center, findsNothing);
      await click(square);
      await click(find.bySemanticsLabel('Original'));
      expect(framing.applied, isNull);
      expect(framing.editing, isFalse);
    },
  );

  testWidgets(
    'the crop instructions wrap without hiding actions at large text sizes',
    (tester) async {
      final framing = CropController();
      addTearDown(framing.dispose);
      await tester.pumpWidget(
        _host(
          CropAdjustmentActions(controller: framing, enabled: true),
          maxWidth: 296,
          textScaler: const TextScaler.linear(2),
        ),
      );
      expect(find.textContaining('Enter to apply'), findsOneWidget);
      expect(
        find.byTooltip('Discard move (Esc)').hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byTooltip('Apply crop (Enter)').hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('crop and trim stay adjacent with narrow or enlarged controls', (
    tester,
  ) async {
    final framing = CropController();
    addTearDown(framing.dispose);
    for (final width in [416.0, 548.0, 760.0]) {
      for (final scale in [1.0, 2.0]) {
        await tester.pumpWidget(
          _host(
            TimelineHeader(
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
            maxWidth: width,
            textScaler: TextScaler.linear(scale),
          ),
        );
        expect(tester.takeException(), isNull);
        final crop = tester.getRect(find.byType(CropControls));
        final trim = tester.getRect(find.byType(TrimControls));
        expect(crop.center.dy, closeTo(trim.center.dy, 1));
        expect(trim.left - crop.right, inInclusiveRange(4, 14));
        expect(find.bySemanticsLabel('Set end here'), findsOneWidget);
      }
    }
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

  testWidgets('the simple timeline reports layers omitted from export', (
    tester,
  ) async {
    for (final width in [428.0, 740.0]) {
      await tester.pumpWidget(
        _host(
          TimelineHeader(
            loading: false,
            layerCount: 4,
            outsideCount: 2,
            onEdit: () {},
            trimControls: const TrimControls(
              onSetStart: null,
              onSetEnd: null,
              onReset: null,
            ),
          ),
          textScaler: const TextScaler.linear(1.5),
          maxWidth: width,
        ),
      );
      expect(find.text('2 layers outside selection'), findsOneWidget);
      expect(find.text('Edit video').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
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

    expect(_tooltip('Set start here'), findsNothing);
    expect(_tooltip('Set end here'), findsNothing);
    expect(_tooltip('Use the whole clip'), findsOneWidget);
    for (final label in [
      'Set start here',
      'Set end here',
      'Use the whole clip',
    ]) {
      expect(find.semantics.byLabel(label), findsOneWidget);
      await tester.tap(find.bySemanticsLabel(label));
      await tester.pumpAndSettle();
    }

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(actions, ['start', 'end', 'reset', 'start']);
  });

  testWidgets('icon-only trim buttons keep their hints', (tester) async {
    await tester.pumpWidget(
      _host(
        const TrimControls(onSetStart: null, onSetEnd: null, onReset: null),
        maxWidth: 128,
      ),
    );
    expect(find.text('Set start'), findsNothing);
    expect(find.text('Set end'), findsNothing);
    for (final hint in [
      'Set start here',
      'Set end here',
      'Use the whole clip',
    ]) {
      expect(_tooltip(hint), findsOneWidget);
    }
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

Finder _tooltip(String message) => find.byWidgetPredicate(
  (widget) => widget is Tooltip && widget.message == message,
);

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
