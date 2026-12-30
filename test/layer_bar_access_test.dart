import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/text/caption_timeline.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'punk_glyph_finder.dart';

double _contrast(Color a, Color b) {
  final x = a.computeLuminance();
  final y = b.computeLuminance();
  return (x > y ? x + .05 : y + .05) / (x > y ? y + .05 : x + .05);
}

void main() {
  late CaptionController controller;

  Future<void> open({Duration duration = const Duration(seconds: 10)}) async {
    controller = CaptionController(store: _Store());
    addTearDown(controller.dispose);
    await controller.open(
      VideoInfo(
        path: 'source.mp4',
        duration: duration,
        averageFrameRate: 30,
        hasAudio: false,
      ),
    );
  }

  Future<void> show(
    WidgetTester tester, {
    ThemeData? theme,
    bool enabled = true,
    double width = 702,
    double height = 180,
    ValueChanged<int>? onCheck,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme ?? Themes.dark,
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: width,
              height: height,
              child: ListenableBuilder(
                listenable: controller,
                builder: (_, _) => CaptionTimeline(
                  controller: controller,
                  duration: controller.timelineDuration,
                  position: Duration.zero,
                  frameRate: 30,
                  enabled: enabled,
                  onSeek: (_) {},
                  onCheck: onCheck,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder bar(int id, [int play = 0]) =>
      find.byKey(ValueKey(('layer-bar', id, play)));

  // The two trim grips carry the full accent on an unselected layer.
  Color edge(WidgetTester tester, int id) {
    final children = tester.widget<Stack>(bar(id)).children;
    final grips = children
        .whereType<Positioned>()
        .map((position) => position.child)
        .whereType<DecoratedBox>()
        .map((box) => (box.decoration as BoxDecoration).color)
        .toList();
    expect(grips, hasLength(2));
    expect(grips.first, grips.last);
    for (final box in children.whereType<DecoratedBox>()) {
      expect((box.decoration as BoxDecoration).border, isNull);
    }
    return grips.first!;
  }

  // Tooltips that screen readers skip, because the control already has a
  // label.
  Finder tooltip(String message) => find.byWidgetPredicate(
    (widget) => widget is Tooltip && widget.message == message,
  );

  String spoken(SemanticsNode node) =>
      [node.label, node.value, node.hint].join(' ');

  group('screen readers', () {
    testWidgets('a bar reads its times and length, not the trim selection', (
      tester,
    ) async {
      await open();
      controller.add(
        text: 'GG',
        start: const Duration(seconds: 5),
        end: const Duration(seconds: 7),
      );
      await show(tester);
      final node = tester.getSemantics(
        find.bySemanticsLabel('Move text interval · GG'),
      );
      expect(node.value, '00:05.000 to 00:07.000, 2 s long');
      // Mouse users see the same words and the length in the tooltip.
      expect(
        tooltip('Move text interval · GG · 00:05.000 to 00:07.000, 2 s long'),
        findsOneWidget,
      );
      await controller.flush();
    });

    testWidgets('a muted sound says so on its row and its bar', (tester) async {
      await open();
      controller.addSound(
        id: 'pop',
        label: 'Pop',
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 3),
        duration: const Duration(seconds: 2),
      );
      controller.update(controller.selected!.copyWith(muted: true));
      await show(tester);
      final row = tester.getSemantics(
        find.bySemanticsLabel('Select layer · Pop'),
      );
      expect(row.value, 'muted');
      for (final label in [
        'Sound start · Pop',
        'Move sound interval · Pop',
        'Sound end · Pop',
      ]) {
        expect(
          tester.getSemantics(find.bySemanticsLabel(label)).value,
          endsWith(', muted'),
        );
      }
      // The row shows the muted glyph next to the crossed-out name.
      expect(findPunkGlyph(PunkGlyph.volumeOff), findsWidgets);
      await controller.flush();
    });

    testWidgets('a turned off effect is announced as turned off', (
      tester,
    ) async {
      await open();
      controller.add(
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 6),
        effect: EffectKind.fisheye,
      );
      controller.update(controller.selected!.copyWith(bypassed: true));
      await show(tester);
      final node = tester.getSemantics(
        find.bySemanticsLabel(RegExp(r'^Move effect interval')),
      );
      expect(spoken(node), contains('turned off'));
      expect(findPunkGlyph(PunkGlyph.bypass), findsWidgets);
      await controller.flush();
    });

    testWidgets('each play of a replayed caption has its number', (
      tester,
    ) async {
      await open();
      controller.add(
        text: 'Hello',
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 6),
      );
      expect(
        controller.addTime(
          timing: TimeEdit.defaults(TimeKind.replay),
          start: const Duration(seconds: 1),
          end: const Duration(seconds: 7),
        ),
        isTrue,
      );
      await show(tester);
      final plays = find.bySemanticsLabel('Move text interval · Hello');
      expect(plays, findsNWidgets(2));
      expect([
        for (final i in [0, 1])
          tester.getSemantics(plays.at(i)).value.split(', ').last,
      ], unorderedEquals(['play 1 of 2', 'play 2 of 2']));
      await controller.flush();
    });

    testWidgets('a group row names its layer count and its open state', (
      tester,
    ) async {
      await open();
      controller.add(
        text: 'Hello',
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 6),
      );
      final title = controller.selected!;
      controller.addPreset('Intro', [
        title.copyWith(text: 'First', end: const Duration(seconds: 3)),
        title.copyWith(text: 'Second', start: const Duration(seconds: 4)),
      ]);
      await show(tester, height: 240);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel('Select group · Intro'))
            .value,
        '2 layers',
      );
      final collapse = find.byTooltip('Collapse group · Intro');
      expect(
        tester.getSemantics(collapse),
        isSemantics(hasExpandedState: true, isExpanded: true),
      );
      await tester.tap(collapse);
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.byTooltip('Expand group · Intro')),
        isSemantics(hasExpandedState: true, isExpanded: false),
      );
      await controller.flush();
    });

    testWidgets(
      'a long name stays whole in its tooltip and for screen readers',
      (tester) async {
        const caption = 'When the enemy team thinks they have you cornered';
        await open();
        controller.add(
          text: caption,
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 6),
        );
        await show(tester);
        // The row title is too narrow and truncates by layout.
        final title = find.text('#1 · $caption');
        expect(title, findsOneWidget);
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        addTearDown(mouse.removePointer);
        await mouse.addPointer(location: tester.getCenter(title));
        await tester.pump(const Duration(seconds: 2));
        expect(tooltip(caption), findsOneWidget);
        expect(
          find.bySemanticsLabel('Select layer · $caption'),
          findsOneWidget,
        );
        expect(
          find.bySemanticsLabel('Move text interval · $caption'),
          findsOneWidget,
        );
        await tester.pump(const Duration(milliseconds: 500));
        await controller.flush();
      },
    );
  });

  testWidgets('a group picked through any member shows its bar selected and '
      'takes the arrow keys', (tester) async {
    await open();
    controller.add(
      text: 'A',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 4),
    );
    final a = controller.selected!;
    controller.add(
      text: 'B',
      start: const Duration(seconds: 2),
      end: const Duration(seconds: 5),
    );
    final b = controller.selected!;
    expect(controller.groupLayers({a.id, b.id}, 'Pair'), isTrue);
    // The Fun panel picks the member highest in the list on a tie.
    controller.selectGroup(a.id);
    await show(tester);
    final group = find.bySemanticsLabel('Move group · Pair');
    final outline =
        tester
                .widgetList<Container>(
                  find.descendant(of: group, matching: find.byType(Container)),
                )
                .map((box) => box.decoration)
                .whereType<BoxDecoration>()
                .first
                .border!
            as Border;
    expect(outline.top.width, 2);
    Focus.of(tester.element(group)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(controller.groupSelected, isTrue);
    expect(
      controller.groupBounds?.start,
      const Duration(microseconds: 2033333),
    );
    await controller.flush();
  });

  group('bar colors', () {
    for (final theme in [Themes.light, Themes.dark]) {
      testWidgets(
        'each layer type has its own color, ${theme.brightness.name} theme',
        (tester) async {
          await open();
          controller.add(
            text: 'Words',
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 3),
          );
          controller.add(
            text: 'Star',
            stickerId: 'star',
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 3),
          );
          controller.addSound(
            id: 'pop',
            label: 'Pop',
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 3),
            duration: const Duration(seconds: 2),
          );
          controller.add(
            start: const Duration(seconds: 1),
            end: const Duration(seconds: 3),
            effect: EffectKind.fisheye,
          );
          controller.addTime(
            timing: TimeEdit.defaults(TimeKind.reverse),
            start: const Duration(seconds: 6),
            end: const Duration(seconds: 8),
          );
          controller.select(null);
          await show(tester, theme: theme, height: 320);
          final colors = [
            for (final layer in controller.layers) edge(tester, layer.id),
          ];
          expect(colors.toSet(), hasLength(5));
          expect(
            colors,
            containsAll([
              theme.layerTextColor,
              theme.layerStickerColor,
              theme.layerSoundColor,
              theme.layerEffectColor,
              theme.colorScheme.secondary,
            ]),
          );
          for (final color in colors) {
            expect(
              _contrast(color, theme.inputBackground),
              greaterThanOrEqualTo(3),
            );
          }
          await controller.flush();
        },
      );
    }

    testWidgets(
      'a muted sound keeps its color and 3:1 contrast, unlike a locked timeline',
      (tester) async {
        await open();
        controller.addSound(
          id: 'pop',
          label: 'Pop',
          start: const Duration(seconds: 2),
          end: const Duration(seconds: 4),
          duration: const Duration(seconds: 2),
        );
        final id = controller.selected!.id;
        controller.update(controller.selected!.copyWith(muted: true));
        controller.select(null);
        final theme = Themes.light;
        await show(tester, theme: theme);
        final muted = edge(tester, id);
        expect(muted, theme.layerSoundColor);
        expect(
          _contrast(muted, theme.inputBackground),
          greaterThanOrEqualTo(3),
        );
        expect(
          find.descendant(
            of: bar(id),
            matching: find.byKey(const ValueKey('layer-off')),
          ),
          findsOneWidget,
        );
        await show(tester, theme: theme, enabled: false);
        expect(edge(tester, id), isNot(muted));
        expect(edge(tester, id), theme.textColorDisabled);
        await controller.flush();
      },
    );

    testWidgets('an audible sound has no hatch', (tester) async {
      await open();
      controller.addSound(
        id: 'pop',
        label: 'Pop',
        start: const Duration(seconds: 2),
        end: const Duration(seconds: 4),
        duration: const Duration(seconds: 2),
      );
      await show(tester);
      expect(find.byKey(const ValueKey('layer-off')), findsNothing);
      await controller.flush();
    });
  });

  testWidgets('wide bars show the glyph and name, narrow bars the glyph', (
    tester,
  ) async {
    await open();
    controller.add(
      text: 'Wide caption',
      start: const Duration(seconds: 1),
      end: const Duration(seconds: 7),
    );
    final wide = controller.selected!.id;
    controller.add(
      text: 'Tiny',
      stickerId: 'star',
      start: const Duration(seconds: 8),
      end: const Duration(seconds: 9),
    );
    final narrow = controller.selected!.id;
    await show(tester);
    expect(
      find.descendant(of: bar(wide), matching: find.text('Wide caption')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar(wide), matching: findPunkGlyph(PunkGlyph.text)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bar(narrow), matching: find.byType(Text)),
      findsNothing,
    );
    expect(
      find.descendant(
        of: bar(narrow),
        matching: findPunkGlyph(PunkGlyph.sticker),
      ),
      findsOneWidget,
    );
    // The length moved to the tooltip.
    expect(find.text('6 s'), findsNothing);
    await controller.flush();
  });

  group('pointer targets', () {
    // A two-minute clip whose layer list scrolls. On Windows the scrollbar
    // is 8 px wide with a 2 px margin.
    Future<void> showLong(
      WidgetTester tester, {
      TargetPlatform? platform,
    }) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(900, 400);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await open(duration: const Duration(minutes: 2));
      controller.addSound(
        id: 'pop',
        label: 'Pop',
        start: const Duration(seconds: 30),
        end: const Duration(milliseconds: 30300),
        duration: const Duration(milliseconds: 300),
      );
      for (final text in ['One', 'Two', 'Three', 'Four']) {
        final outro = text == 'Three';
        controller.add(
          text: text,
          start: Duration(seconds: outro ? 100 : 10),
          end: outro ? const Duration(minutes: 2) : const Duration(seconds: 20),
        );
      }
      // The outro reaches the end of the clip and is the top row.
      controller.add(
        text: 'Outro',
        start: const Duration(seconds: 110),
        end: const Duration(minutes: 2),
      );
      await show(
        tester,
        theme: Themes.dark.copyWith(platform: platform),
        height: 120,
        onCheck: (_) {},
      );
    }

    testWidgets('the grouping checkbox is a 24 px target', (tester) async {
      await showLong(tester);
      final size = tester.getSize(find.byType(PunkCheckbox).first);
      expect(size, const Size.square(24));
      await controller.flush();
    });

    testWidgets('a short sound keeps comfortable edge and move targets', (
      tester,
    ) async {
      await showLong(tester);
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      final start = tester.getRect(find.bySemanticsLabel('Sound start · Pop'));
      final body = tester.getRect(
        find.bySemanticsLabel('Move sound interval · Pop'),
      );
      final end = tester.getRect(find.bySemanticsLabel('Sound end · Pop'));
      expect(start.width, greaterThanOrEqualTo(12));
      expect(body.width, greaterThanOrEqualTo(16));
      expect(end.width, greaterThanOrEqualTo(12));
      // The targets sit side by side around the painted bar.
      final painted = tester.getRect(bar(controller.layers.first.id));
      expect(start.right, body.left);
      expect(body.right, end.left);
      expect(body.left, lessThanOrEqualTo(painted.left));
      expect(body.right, greaterThanOrEqualTo(painted.right));
      await controller.flush();
    });

    testWidgets('clicking an end handle beside the scrollbar only selects', (
      tester,
    ) async {
      await showLong(tester, platform: TargetPlatform.windows);
      final list = tester.state<ScrollableState>(find.byType(Scrollable).first);
      expect(list.position.pixels, 0);
      // The third row is below the thumb, beside the scrollbar track.
      final handle = tester.getRect(find.bySemanticsLabel('Text end · Three'));
      final layer = controller.layers.firstWhere((l) => l.text == 'Three');
      final barEnd = tester.getRect(bar(layer.id)).right;
      final mouse = await tester.startGesture(
        Offset(barEnd, handle.center.dy),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump(const Duration(milliseconds: 150));
      await mouse.up();
      await tester.pumpAndSettle();
      expect(
        (selected: controller.selected!.text, scroll: list.position.pixels),
        (selected: 'Three', scroll: 0.0),
      );
      await controller.flush();
    });

    testWidgets('the scrollbar thumb stays clear of a layer end handle', (
      tester,
    ) async {
      await showLong(tester, platform: TargetPlatform.windows);
      final paint = tester
          .widgetList<CustomPaint>(
            find.descendant(
              of: find.bySubtype<RawScrollbar>(),
              matching: find.byType(CustomPaint),
            ),
          )
          .firstWhere((p) => p.foregroundPainter is ScrollbarPainter);
      final painter = paint.foregroundPainter! as ScrollbarPainter;
      final box = tester.renderObject<RenderBox>(find.byWidget(paint));
      final handle = tester.getRect(find.bySemanticsLabel('Text end · Outro'));
      for (final x in [handle.left, handle.center.dx, handle.right - 1]) {
        expect(
          painter.hitTestInteractive(
            box.globalToLocal(Offset(x, handle.center.dy)),
            PointerDeviceKind.mouse,
          ),
          isFalse,
          reason: 'The scrollbar covers the end handle at $x',
        );
      }
      await controller.flush();
    });
  });
}

class _Store extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}
