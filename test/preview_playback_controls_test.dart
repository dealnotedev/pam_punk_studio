import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/editor/preview_playback_controls.dart';
import 'package:pam_punk_studio/src/editor/preview_speed_control.dart';

import 'punk_glyph_finder.dart';

const _surfaceKey = ValueKey('video surface');
const _halfFade = Duration(milliseconds: 75);
const _fade = Duration(milliseconds: 150);

void main() {
  testWidgets(
    'the preview clock distinguishes output from the source playhead',
    (tester) async {
      await _mountPreview(
        tester,
        playing: false,
        overlay: const PreviewPosition(
          position: Duration(milliseconds: 3200),
          duration: Duration(milliseconds: 8400),
          edited: true,
        ),
      );
      expect(find.text('Result · 00:03.200 / 00:08.400'), findsOneWidget);
      await _mountPreview(
        tester,
        playing: false,
        overlay: const PreviewPosition(
          position: Duration(milliseconds: 1600),
          duration: Duration(seconds: 35),
          edited: false,
        ),
      );
      expect(find.text('Source · 00:01.600 / 00:35.000'), findsOneWidget);
    },
  );

  testWidgets(
    'the locked result label returns to source with a click or Space',
    (tester) async {
      var returns = 0;
      var plays = 0;
      await _mountPreview(
        tester,
        playing: false,
        onVideoTap: () => plays++,
        overlay: PreviewSourceButton(onReturn: () => returns++),
      );
      final label = find.text('Edited preview · Layers locked');
      expect(
        find.byTooltip(
          'Layers use source time. Return to the paused source frame to edit them.',
        ),
        findsOneWidget,
      );
      expect(label.hitTestable(), findsOneWidget);
      await tester.tap(label);
      await tester.pump();
      expect(returns, 1);
      Focus.of(tester.element(label)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(returns, 2);
      expect(plays, 0);
      expect(
        tester
            .widget<PreviewPlaybackControls>(
              find.byType(PreviewPlaybackControls),
            )
            .playing,
        isFalse,
      );
    },
  );

  testWidgets('Playback speeds are directly selectable in the preview', (
    tester,
  ) async {
    final speed = ValueNotifier(1.0);
    addTearDown(speed.dispose);
    var videoTaps = 0;
    await _mountPreview(
      tester,
      playing: true,
      onVideoTap: () => videoTaps++,
      overlay: ValueListenableBuilder<double>(
        valueListenable: speed,
        builder: (context, rate, _) => PreviewSpeedControl(
          rate: rate,
          onChanged: (value) => speed.value = value,
          background: const Color(0xDC15132D),
          foreground: const Color(0xFFF5F4FF),
        ),
      ),
    );
    List<bool> selected() =>
        tester.widget<ToggleButtons>(find.byType(ToggleButtons)).isSelected;

    for (final label in ['0.25×', '0.5×', '1×', '1.5×', '2×']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(selected(), [false, false, true, false, false]);

    await tester.tap(find.text('1.5×'));
    await tester.pump();
    expect(speed.value, 1.5);
    expect(selected(), [false, false, false, true, false]);
    expect(videoTaps, 0);

    Focus.of(tester.element(find.text('0.25×'))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(speed.value, 0.25);
    expect(selected(), [true, false, false, false, false]);
    expect(
      tester
          .widget<PreviewPlaybackControls>(find.byType(PreviewPlaybackControls))
          .playing,
      isTrue,
    );
  });

  testWidgets('Pause fades after pointer inactivity or leaving the preview', (
    tester,
  ) async {
    await _mountPreview(tester, playing: true);
    final pause = findPunkGlyph(PunkGlyph.pause);
    expect(_buttonOpacity(tester), 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    const outside = Offset(10, 10);
    final inside = tester.getCenter(find.byKey(_surfaceKey));
    await mouse.addPointer(location: outside);
    await mouse.moveTo(inside);
    await tester.pump();
    await tester.pump(_halfFade);
    expect(_buttonOpacity(tester), allOf(greaterThan(0), lessThan(1)));
    await tester.pump(_halfFade);
    expect(_buttonOpacity(tester), 1);
    expect(pause, findsOneWidget);
    expect(find.semantics.byLabel('Pause (Space)'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);

    await tester.pump(const Duration(milliseconds: 850));
    await mouse.moveBy(const Offset(10, 0));
    await tester.pump(const Duration(milliseconds: 1999));
    expect(_buttonOpacity(tester), 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(pause.hitTestable(), findsNothing);
    await tester.pump(_fade);
    expect(_buttonOpacity(tester), 0);

    await mouse.moveBy(const Offset(10, 0));
    await tester.pump();
    await tester.pump(_fade);
    expect(_buttonOpacity(tester), 1);

    await mouse.moveTo(outside);
    await tester.pump();
    expect(pause.hitTestable(), findsNothing);
    expect(find.semantics.byLabel('Pause (Space)'), findsNothing);
    await tester.pump(_halfFade);
    final fadingOpacity = _buttonOpacity(tester);
    expect(fadingOpacity, allOf(greaterThan(0), lessThan(1)));

    await mouse.moveTo(inside);
    await tester.pump();
    expect(_buttonOpacity(tester), fadingOpacity);
    await tester.pump(_fade);
    expect(_buttonOpacity(tester), 1);

    await mouse.moveTo(outside);
    await tester.pump();
    await tester.pump(_fade);
    expect(_buttonOpacity(tester), 0);
    await mouse.removePointer();
  });

  testWidgets(
    'Simple editor hides Play after two seconds until the pointer moves',
    (tester) async {
      var videoTaps = 0;
      await _mountPreview(
        tester,
        playing: false,
        layerEditor: false,
        onVideoTap: () => videoTaps++,
      );
      final play = findPunkGlyph(PunkGlyph.play);
      expect(play, findsOneWidget);
      expect(tester.getCenter(play), tester.getCenter(find.byKey(_surfaceKey)));
      expect(find.semantics.byLabel('Play selection (Space)'), findsOneWidget);
      expect(find.byType(Tooltip), findsNothing);

      await tester.pump(const Duration(milliseconds: 1999));
      expect(_buttonOpacity(tester), 1);
      await tester.pump(const Duration(milliseconds: 1));
      expect(play.hitTestable(), findsNothing);
      await tester.pump(_fade);
      expect(_buttonOpacity(tester), 0);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final surface = find.byKey(_surfaceKey);
      final inside = tester.getTopLeft(surface) + const Offset(20, 20);
      await mouse.addPointer(location: inside);
      await tester.pump();
      await tester.pump(_fade);
      expect(_buttonOpacity(tester), 1);

      await tester.pump(const Duration(milliseconds: 850));
      await mouse.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(seconds: 1));
      expect(_buttonOpacity(tester), 1);
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(_halfFade);
      expect(_buttonOpacity(tester), allOf(greaterThan(0), lessThan(1)));

      await tester.tapAt(tester.getCenter(surface));
      await tester.pump();
      expect(videoTaps, 1);
      final pause = findPunkGlyph(PunkGlyph.pause);
      expect(pause, findsOneWidget);
      await tester.tapAt(inside);
      await tester.pump();
      expect(play, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(_fade);
      expect(_buttonOpacity(tester), 0);

      await mouse.moveBy(const Offset(10, 0));
      await tester.pump();
      await tester.pump(_fade);
      expect(_buttonOpacity(tester), 1);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Mouse clicks in the simple editor do not pin the button on screen',
    (tester) async {
      await _mountPreview(tester, playing: false, layerEditor: false);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      final center = tester.getCenter(find.byKey(_surfaceKey));
      await mouse.addPointer(location: center);
      await tester.pump();
      for (final icon in [PunkGlyph.pause, PunkGlyph.play]) {
        await mouse.down(center);
        await mouse.up();
        await tester.pump();
        expect(findPunkGlyph(icon).hitTestable(), findsOneWidget);
        await tester.pump(const Duration(seconds: 2));
        await tester.pump(_fade);
        expect(_buttonOpacity(tester), 0);
        await mouse.moveBy(const Offset(1, 0));
        await tester.pumpAndSettle();
      }
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'Tab reveals the simple editor control after it fades over saved layers',
    (tester) async {
      await _mountPreview(
        tester,
        playing: false,
        layerEditor: false,
        hasLayers: true,
      );
      final play = findPunkGlyph(PunkGlyph.play);
      expect(tester.getCenter(play), tester.getCenter(find.byKey(_surfaceKey)));
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(_fade);
      expect(play.hitTestable(), findsNothing);
      final label = find.bySemanticsLabel('Play selection (Space)');
      expect(find.semantics.byLabel('Play selection (Space)'), findsOneWidget);
      expect(
        tester.getSemantics(label),
        isSemantics(isButton: true, hasTapAction: true),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      expect(play.hitTestable(), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(findPunkGlyph(PunkGlyph.pause).hitTestable(), findsOneWidget);
    },
  );

  testWidgets(
    'The layer editor keeps the center clear with layers, even after switching modes',
    (tester) async {
      await _mountPreview(
        tester,
        playing: false,
        layerEditor: false,
        hasLayers: true,
      );
      final play = findPunkGlyph(PunkGlyph.play);
      expect(play.hitTestable(), findsOneWidget);
      await _mountPreview(tester, playing: false, hasLayers: true);
      expect(play, findsNothing);
      await _mountPreview(tester, playing: false);
      await tester.pump(const Duration(seconds: 3));
      expect(play.hitTestable(), findsOneWidget);
      await _mountPreview(tester, playing: false, layerEditor: false);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump(_fade);
      expect(play.hitTestable(), findsNothing);
    },
  );

  testWidgets('Play remains reachable by keyboard and pointer while paused', (
    tester,
  ) async {
    var videoTaps = 0;
    await _mountPreview(tester, playing: false, onVideoTap: () => videoTaps++);
    final play = findPunkGlyph(PunkGlyph.play);
    expect(play, findsOneWidget);
    expect(find.semantics.byLabel('Play selection (Space)'), findsOneWidget);
    expect(find.byType(Tooltip), findsNothing);

    await tester.pump(const Duration(seconds: 10));
    await tester.pump(_fade);
    expect(play.hitTestable(), findsOneWidget);
    expect(_buttonOpacity(tester), 1);
    expect(find.semantics.byLabel('Play selection (Space)'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(Focus.of(tester.element(play)).hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(_fade);
    expect(_buttonOpacity(tester), 0);
    expect(videoTaps, 0);
    await tester.tapAt(tester.getCenter(find.byKey(_surfaceKey)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(_fade);
    expect(videoTaps, 1);
    expect(play.hitTestable(), findsOneWidget);
    expect(find.semantics.byLabel('Play selection (Space)'), findsOneWidget);
  });

  testWidgets('starting playback outside the preview fades out Play', (
    tester,
  ) async {
    await _mountPreview(tester, playing: false);
    await tester.tapAt(tester.getCenter(find.byKey(_surfaceKey)));
    await tester.pump();
    await tester.pump(_halfFade);
    expect(_buttonOpacity(tester), allOf(greaterThan(0), lessThan(1)));
    expect(findPunkGlyph(PunkGlyph.play), findsOneWidget);
    expect(findPunkGlyph(PunkGlyph.pause), findsNothing);
    await tester.pump(_halfFade);
    expect(_buttonOpacity(tester), 0);
  });

  testWidgets('Copy frame stays available while the preview is paused', (
    tester,
  ) async {
    var copiedFrames = 0;
    await _mountPreview(
      tester,
      playing: false,
      layerEditor: false,
      onCopyFrame: () => copiedFrames++,
    );

    final copy = find.byTooltip('Copy frame');
    final surface = find.byKey(_surfaceKey);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(_fade);
    expect(_buttonOpacity(tester), 0);
    expect(copy.hitTestable(), findsOneWidget);

    await tester.tap(copy);
    await tester.pump();
    expect(copiedFrames, 1);
    Focus.of(tester.element(findPunkGlyph(PunkGlyph.copy))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pump();
    expect(copiedFrames, 2);
    expect(copy, findsOneWidget);

    await tester.tapAt(tester.getCenter(surface));
    await tester.pump();
    expect(copy, findsNothing);

    await tester.tapAt(tester.getCenter(surface));
    await tester.pump();
    expect(copy.hitTestable(), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

double _buttonOpacity(WidgetTester tester) {
  final fade = find.descendant(
    of: find.byType(AnimatedOpacity),
    matching: find.byType(FadeTransition),
  );
  return tester.widget<FadeTransition>(fade).opacity.value;
}

Future<void> _mountPreview(
  WidgetTester tester, {
  required bool playing,
  bool layerEditor = true,
  bool hasLayers = false,
  VoidCallback? onVideoTap,
  VoidCallback? onCopyFrame,
  Widget? overlay,
}) {
  final playback = ValueNotifier(playing);
  addTearDown(playback.dispose);
  void togglePlayback() => playback.value = !playback.value;

  return tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            height: 300,
            child: ValueListenableBuilder<bool>(
              valueListenable: playback,
              builder: (context, value, child) => CallbackShortcuts(
                bindings: {
                  const SingleActivator(LogicalKeyboardKey.space):
                      togglePlayback,
                },
                child: PreviewPlaybackControls(
                  playing: value,
                  layerEditor: layerEditor,
                  hasLayers: hasLayers,
                  onTogglePlayback: togglePlayback,
                  iconSize: 26,
                  padding: 12,
                  background: const Color(0xDC15132D),
                  foreground: const Color(0xFFF5F4FF),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      child!,
                      if (onCopyFrame != null)
                        PositionedDirectional(
                          bottom: 10,
                          start: 10,
                          child: PreviewCopyFrameButton(
                            playing: value,
                            onCopyFrame: onCopyFrame,
                            background: const Color(0xDC15132D),
                            foreground: const Color(0xFFF5F4FF),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    key: _surfaceKey,
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      onVideoTap?.call();
                      togglePlayback();
                    },
                  ),
                  if (overlay != null)
                    PositionedDirectional(top: 10, start: 10, child: overlay),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
