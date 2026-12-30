import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

const _surface = ValueKey('scroll surface');
const _ink = Color(0xFF00FF00);

/// The red channel separates the green content from either Studio theme.
Future<int> _red(WidgetTester tester, int x, int y) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(_surface),
  );
  final sample = await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return data!.getUint8((y * image.width + x) * 4);
    } finally {
      image.dispose();
    }
  });
  return sample!;
}

void main() {
  late ScrollController controller;
  setUp(() {
    controller = ScrollController();
    addTearDown(controller.dispose);
  });

  Future<void> show(
    WidgetTester tester, {
    ThemeData? theme,
    double fadeExtent = 20,
    bool reduced = false,
    bool thumb = false,
    bool reverse = false,
    double length = 400,
    Axis axis = Axis.vertical,
    VoidCallback? onTap,
    Widget? content,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: theme ?? Themes.light,
        home: Scaffold(
          body: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child: RepaintBoundary(
              key: _surface,
              child: SizedBox.square(
                dimension: 120,
                child: PunkScrollView(
                  fadeExtent: fadeExtent,
                  showScrollbar: thumb,
                  thumbVisibility: thumb,
                  child: SingleChildScrollView(
                    scrollDirection: axis,
                    reverse: reverse,
                    controller: controller,
                    child: GestureDetector(
                      onTap: onTap,
                      child: SizedBox(
                        height: axis == Axis.vertical ? length : 120,
                        width: axis == Axis.horizontal ? length : 120,
                        child: ColoredBox(color: _ink, child: content),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final theme in [Themes.light, Themes.dark]) {
    for (final axis in Axis.values) {
      testWidgets(
        '${theme.brightness.name} ${axis.name} fades reveal the first and last items',
        (tester) async {
          await show(tester, theme: theme, axis: axis);
          Future<int> sample(int distance) => axis == Axis.vertical
              ? _red(tester, 60, distance)
              : _red(tester, distance, 60);

          expect(await sample(0), 0);
          final end = await sample(109);
          expect(end, greaterThan(0));
          expect(await sample(119), greaterThan(end));
          controller.jumpTo(70);
          await tester.pumpAndSettle();
          expect(await sample(10), greaterThan(0));
          expect(await sample(109), end);
          expect(await sample(60), 0);
          controller.jumpTo(controller.position.maxScrollExtent);
          await tester.pumpAndSettle();
          expect(await sample(119), 0);
          expect(await sample(10), greaterThan(0));
        },
      );
    }
  }

  testWidgets('a short list updates its fades when content grows and shrinks', (
    tester,
  ) async {
    await show(tester, length: 120);
    // No corner clipping, permanent shading or inner rim on short lists.
    expect(await _red(tester, 0, 0), 0);
    expect(await _red(tester, 119, 119), 0);
    expect(await _red(tester, 60, 0), 0);
    expect(await _red(tester, 60, 119), 0);
    await show(tester);
    expect(await _red(tester, 60, 119), greaterThan(0));
    controller.jumpTo(50);
    await tester.pumpAndSettle();
    await show(tester, length: 120);
    expect(await _red(tester, 60, 0), 0);
    expect(await _red(tester, 60, 119), 0);
  });

  testWidgets('a nested scroll cannot change the outer edges', (tester) async {
    final inner = ScrollController();
    addTearDown(inner.dispose);
    await show(
      tester,
      length: 120,
      content: SingleChildScrollView(
        controller: inner,
        child: const SizedBox(height: 480),
      ),
    );
    inner.jumpTo(80);
    await tester.pumpAndSettle();
    expect(await _red(tester, 60, 0), 0);
    expect(await _red(tester, 60, 119), 0);
  });

  testWidgets('a horizontal reversed viewport fades on the physical left', (
    tester,
  ) async {
    await show(tester, reverse: true, axis: Axis.horizontal);
    expect(await _red(tester, 0, 60), greaterThan(0));
    expect(await _red(tester, 119, 60), 0);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(await _red(tester, 0, 60), 0);
    expect(await _red(tester, 119, 60), greaterThan(0));
  });

  testWidgets('fades animate independently and let taps reach the child', (
    tester,
  ) async {
    var taps = 0;
    await show(tester, onTap: () => taps++);
    controller.jumpTo(80);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
    final partial = await _red(tester, 60, 1);
    await tester.pumpAndSettle();
    expect(partial, greaterThan(0));
    expect(partial, lessThan(await _red(tester, 60, 1)));
    await tester.tapAt(
      tester.getTopLeft(find.byKey(_surface)) + const Offset(60, 1),
    );
    await tester.pump();
    expect(taps, 1);
  });

  testWidgets('reduced motion changes a fade on the next frame', (
    tester,
  ) async {
    await show(tester, reduced: true);
    final end = await _red(tester, 60, 119);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pump();
    expect(await _red(tester, 60, 0), end);
    expect(await _red(tester, 60, 119), 0);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('the thumb stays draggable after changing the fade length', (
    tester,
  ) async {
    await show(tester, thumb: true);
    final original = controller.position;
    await show(tester, thumb: true, fadeExtent: 12);
    expect(controller.position, same(original));
    final thumb = find.bySubtype<RawScrollbar>();
    expect(thumb, findsOneWidget);
    expect(tester.widget<RawScrollbar>(thumb).controller, same(controller));
    final pointer = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(pointer.removePointer);
    final hit = tester.getTopLeft(thumb) + const Offset(115, 28);
    await pointer.addPointer(location: hit);
    await pointer.moveTo(hit);
    await tester.pumpAndSettle();
    await pointer.down(hit);
    await tester.pump();
    await pointer.moveBy(const Offset(0, 40));
    await tester.pump();
    await pointer.up();
    await tester.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
  });
}
