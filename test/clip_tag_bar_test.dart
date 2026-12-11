import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/editor/clip_tag_bar.dart';
import 'package:pam_punk_studio/src/editor/clip_tags_dialog.dart';

void main() {
  testWidgets('Tag and edit frames follow the same text and padding height', (
    tester,
  ) async {
    double? standardHeight;
    for (final textScale in [1.0, 2.0]) {
      await tester.pumpWidget(
        _TagBarHost(
          width: 340,
          textScale: textScale,
          child: ClipTagBar(tags: const ['Hunt', 'Clutch 🎮'], onEdit: () {}),
        ),
      );

      final frames = <Rect>[];
      final insets = <EdgeInsets>[];
      for (final text in ['Hunt', 'Clutch 🎮', 'Edit tags']) {
        final label = find.text(text);
        final frame = find.ancestor(
          of: label,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Material && widget.shape is BeveledRectangleBorder,
          ),
        );
        final padding = find.ancestor(
          of: label,
          matching: find.byWidgetPredicate(
            (widget) => widget is Padding && widget.child is Text,
          ),
        );
        final labelInsets = tester
            .widget<Padding>(padding)
            .padding
            .resolve(Directionality.of(tester.element(label)));
        final bounds = tester.getRect(frame);
        expect(
          bounds.height,
          tester.getSize(label).height + labelInsets.vertical,
          reason: '$text at text scale $textScale',
        );
        frames.add(bounds);
        insets.add(labelInsets);
      }

      for (final bounds in frames.skip(1)) {
        expect(bounds.height, frames.first.height);
        expect(bounds.top, frames.first.top);
      }
      for (final padding in insets.skip(1)) {
        expect(padding, insets.first);
      }
      if (standardHeight == null) {
        standardHeight = frames.first.height;
      } else {
        expect(frames.first.height, greaterThan(standardHeight));
      }
    }
  });

  testWidgets('The tag action remains available while tags scroll', (
    tester,
  ) async {
    const longTag = 'A long tag for a memorable match in the final round';
    var edits = 0;
    await tester.pumpWidget(
      _TagBarHost(
        width: 220,
        child: ClipTagBar(
          tags: const ['Clutch', longTag, 'Final'],
          onEdit: () => edits++,
        ),
      ),
    );

    final action = find.text('Edit tags');
    final viewport = find.byType(SingleChildScrollView);
    final lastTag = find.text('Final');
    final longTagText = find.text(longTag);
    expect(tester.widget<Text>(longTagText).overflow, TextOverflow.ellipsis);
    expect(tester.getSize(longTagText).width, lessThanOrEqualTo(174));
    final actionPosition = tester.getCenter(action);
    final scrollPosition = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    expect(
      tester.getCenter(lastTag).dx,
      greaterThan(tester.getRect(viewport).right),
    );
    expect(tester.getRect(viewport).right, lessThan(actionPosition.dx));

    await tester.drag(
      viewport,
      const Offset(-500, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(scrollPosition.pixels, scrollPosition.maxScrollExtent);
    expect(
      tester.getCenter(lastTag).dx,
      lessThanOrEqualTo(tester.getRect(viewport).right),
    );
    expect(tester.getCenter(action), actionPosition);
    await tester.tap(action);
    expect(edits, 1);
  });

  testWidgets('Tag chips keep their shape and color in the edit dialog', (
    tester,
  ) async {
    const action = 'Action';
    const night = 'Night';
    await tester.pumpWidget(
      _TagBarHost(
        width: 280,
        child: Builder(
          builder: (context) => ClipTagBar(
            tags: const [action, night],
            onEdit: () => showClipTagsDialog(
              context,
              tags: const ['  NIGHT  ', action],
              loadSuggestions: () async => const [],
              onSave: (_) async {},
            ),
          ),
        ),
      ),
    );

    Material frame(Finder label) => tester.widget<Material>(
      find
          .ancestor(
            of: label,
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Material && widget.shape is BeveledRectangleBorder,
            ),
          )
          .first,
    );

    final actionFrame = frame(find.text(action));
    final nightFrame = frame(find.text(night));
    expect(actionFrame.color, isNot(nightFrame.color));

    await tester.tap(find.text('Edit tags'));
    await tester.pumpAndSettle();
    final dialogAction = find.descendant(
      of: find.byType(Dialog),
      matching: find.text(action),
    );
    final dialogNight = find.text('NIGHT');
    expect(frame(dialogAction).color, actionFrame.color);
    expect(frame(dialogAction).shape, actionFrame.shape);
    expect(frame(dialogNight).color, nightFrame.color);
    expect(frame(dialogNight).shape, nightFrame.shape);

    expect(find.byTooltip('Remove NIGHT'), findsNothing);
    final removeButton = find.bySemanticsLabel('Remove NIGHT');
    final closeIcon = find.descendant(
      of: removeButton,
      matching: find.byType(PunkIcon),
    );
    expect(
      tester.widget<PunkIcon>(closeIcon).color,
      tester.widget<Text>(dialogNight).style!.color,
    );
    final chipBounds = tester.getRect(find.byWidget(frame(dialogNight)));
    expect(
      chipBounds.right - tester.getRect(closeIcon).right,
      closeTo(5, 0.01),
    );

    await tester.tap(dialogNight);
    await tester.pumpAndSettle();
    expect(dialogNight, findsOneWidget);
    await tester.tap(removeButton);
    await tester.pumpAndSettle();
    expect(dialogNight, findsNothing);
  });

  testWidgets('The empty tag action can be activated with Space', (
    tester,
  ) async {
    var edits = 0;
    var playbackToggles = 0;
    await tester.pumpWidget(
      _TagBarHost(
        width: 280,
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () =>
                playbackToggles++,
          },
          child: ClipTagBar(tags: const [], onEdit: () => edits++),
        ),
      ),
    );

    final action = find.text('Add tags');
    Focus.of(tester.element(action)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);

    expect(edits, 1);
    expect(playbackToggles, 0);
  });
}

class _TagBarHost extends StatelessWidget {
  const _TagBarHost({
    required this.width,
    required this.child,
    this.textScale = 1,
  });

  final double width;
  final Widget child;
  final double textScale;

  @override
  Widget build(BuildContext context) => MaterialApp(
    theme: Themes.dark.copyWith(visualDensity: VisualDensity.compact),
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context)
          .copyWith(textScaler: TextScaler.linear(textScale)),
      child: child!,
    ),
    home: Scaffold(
      body: Center(
        child: SizedBox(width: width, child: child),
      ),
    ),
  );
}
