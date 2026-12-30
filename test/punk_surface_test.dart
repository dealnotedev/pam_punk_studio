import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_ui/pam_punk_ui.dart';

Widget _app(ThemeData theme, Widget child, {bool reducedMotion = false}) =>
    MaterialApp(
      theme: theme,
      home: Scaffold(
        body: MediaQuery(
          data: MediaQueryData(disableAnimations: reducedMotion),
          child: Center(child: child),
        ),
      ),
    );

void main() {
  testWidgets('A raised translucent face keeps its requested opacity', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final bounds = RRect.fromRectAndRadius(
        const Rect.fromLTWH(0, 0, 32, 32),
        const Radius.circular(6),
      );
      PunkLighting.light.paintFace(canvas, bounds, const Color(0x4000FFFF), 1);
      final picture = recorder.endRecording();
      final image = await picture.toImage(32, 32);
      final bytes = await image.toByteData();
      final centerAlpha = bytes!.getUint8(4 * (16 * 32 + 16) + 3);
      image.dispose();
      picture.dispose();
      expect(centerAlpha, closeTo(64, 1));
    });
  });

  final surface = find.byType(PunkSurface);
  for (final theme in [Themes.light, Themes.dark]) {
    testWidgets(
      'A ${theme.brightness.name} key stays put while rising and pressing',
      (tester) async {
        var tapped = 0;
        final states = WidgetStatesController();
        addTearDown(states.dispose);
        await tester.pumpWidget(
          _app(
            theme,
            PunkAction(
              statesController: states,
              padding: const EdgeInsets.all(12),
              onTap: () => tapped++,
              child: const Text('Play'),
            ),
          ),
        );
        final box = tester.getRect(surface);
        PunkSurface face() => tester.widget<PunkSurface>(surface);
        expect(face().depth, PunkDepth.raised);
        final pointer = await tester.createGesture(
          kind: PointerDeviceKind.mouse,
        );
        await pointer.addPointer(location: Offset.zero);
        addTearDown(pointer.removePointer);
        await pointer.moveTo(box.center);
        await tester.pumpAndSettle();
        expect(face().hovered, isTrue);
        await pointer.down(box.center);
        await tester.pump(const Duration(milliseconds: 110));
        await tester.pump();
        expect(face().pressing, isTrue);
        expect(face().depth, PunkDepth.pressed);
        expect(states.value, contains(WidgetState.pressed));
        expect(tester.getRect(surface), box);
        await pointer.up();
        await tester.pumpAndSettle();
        expect(tapped, 1);
        expect(face().depth, PunkDepth.raised);
        await pointer.moveTo(Offset.zero);
        await tester.pumpAndSettle();
        expect(face().hovered, isFalse);
        expect(tester.getRect(surface), box);
      },
    );

    test(
      'Text and active states stay legible in ${theme.brightness.name} wells',
      () {
        for (final background in [
          theme.surfacePrimary,
          theme.inputBackground,
        ]) {
          for (final color in [
            theme.textColorPrimary,
            theme.textColorSecondary,
            theme.accentColor,
            theme.colorScheme.secondary,
          ]) {
            final a = background.computeLuminance(),
                b = color.computeLuminance();
            final contrast = a > b
                ? (a + .05) / (b + .05)
                : (b + .05) / (a + .05);
            expect(
              contrast,
              greaterThanOrEqualTo(4.5),
              reason: '$color against $background',
            );
          }
        }
      },
    );
  }

  testWidgets('Selected keys are recessed and keyboard focus is visible', (
    tester,
  ) async {
    var activations = 0;
    await tester.pumpWidget(
      _app(
        Themes.dark,
        PunkAction(
          selected: true,
          onTap: () => activations++,
          child: const Text('Quality'),
        ),
      ),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    final key = tester.widget<PunkSurface>(surface);
    expect(key.depth, PunkDepth.pressed);
    expect(key.focused, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activations, 1);
  });

  testWidgets('Moving between depths respects reduced motion', (tester) async {
    final current = ValueNotifier(PunkDepth.raised);
    addTearDown(current.dispose);
    for (final reduced in [false, true]) {
      current.value = PunkDepth.raised;
      await tester.pumpWidget(
        _app(
          Themes.light,
          ValueListenableBuilder(
            valueListenable: current,
            builder: (_, depth, child) =>
                PunkSurface(depth: depth, child: child!),
            child: const SizedBox.square(dimension: 40),
          ),
          reducedMotion: reduced,
        ),
      );
      await tester.pumpAndSettle();
      current.value = PunkDepth.pressed;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(
        tester.binding.transientCallbackCount,
        reduced ? equals(0) : greaterThan(0),
      );
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Reduced motion keeps unknown progress still and unnumbered', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        Themes.light,
        const Column(
          children: [
            PunkProgressBar(),
            PunkActivityIndicator(semanticsLabel: 'Reading clips'),
          ],
        ),
        reducedMotion: true,
      ),
    );
    await tester.pumpAndSettle();
    final indicator = find.byType(CircularProgressIndicator);
    final bar = find.byType(LinearProgressIndicator);
    expect(tester.widget<CircularProgressIndicator>(indicator).value, isNull);
    expect(tester.widget<LinearProgressIndicator>(bar).value, isNull);
    expect(tester.getSemantics(indicator), isSemantics(label: 'Reading clips'));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('Busy and disabled actions never resubmit', (tester) async {
    for (final loading in [false, true]) {
      await tester.pumpWidget(
        _app(
          Themes.light,
          CustomButton(
            text: 'Export',
            style: CustomButtonStyle.primary,
            loading: loading,
            onTap: loading ? () => fail('Submitted twice') : null,
          ),
          reducedMotion: true,
        ),
      );
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Export')),
        isSemantics(isEnabled: false, hasTapAction: false),
      );
    }
  });
}
