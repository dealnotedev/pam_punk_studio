import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/time/time_drawer.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
import 'package:pam_punk_studio/src/editor/time/time_tile.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_drawer.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_rate.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'punk_glyph_finder.dart';

class _Store extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 1, modifiedAtUs: 0);
  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;
  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}

void main() {
  late CaptionController controller;
  late List<Duration> seeks;
  late int previews;
  late int playback;

  Future<void> load(
    WidgetTester tester, {
    double width = 368,
    double height = 980,
    double scale = 1,
    bool reducedMotion = false,
    LayerToolMode mode = LayerToolMode.combined,
    Duration playhead = const Duration(seconds: 1),
  }) async {
    controller = CaptionController(store: _Store());
    addTearDown(controller.dispose);
    seeks = [];
    previews = playback = 0;
    await controller.open(
      const VideoInfo(
        path: 'clip.mp4',
        duration: Duration(seconds: 12),
        hasAudio: false,
        averageFrameRate: 60,
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var timing = true;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: scale == 1 ? Themes.dark : Themes.light,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
            disableAnimations: reducedMotion,
          ),
          child: child!,
        ),
        home: Scaffold(
          body: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () => playback++,
            },
            child: StatefulBuilder(
              builder: (context, setState) {
                void select(Caption layer) {
                  controller.select(layer.id);
                  setState(() => timing = layer.isTime);
                }

                return timing
                    ? TimeDrawer(
                        mode: mode,
                        outputDuration: const Duration(seconds: 15),
                        controller: controller,
                        onClose: () {},
                        onPreview: () => previews++,
                        onSeek: seeks.add,
                        onSelect: select,
                        onAdd: (kind) {
                          final inserted = controller.addTime(
                            start: playhead,
                            end: playhead + kind.duration,
                            timing: TimeEdit.defaults(kind),
                          );
                          if (inserted && mode == LayerToolMode.insert) {
                            setState(() => mode = LayerToolMode.inspect);
                          }
                        },
                      )
                    : CaptionDrawer(
                        controller: controller,
                        onClose: () {},
                        onAdd: () {},
                        onTime: () => setState(() => timing = true),
                        onSelect: select,
                        onPreview: () {},
                      );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('keyboard insertion focuses the new time controls', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert);
    final tile = Focus.of(tester.element(find.byType(TimeThumbnail).first));
    tile.requestFocus();
    await tester.pump();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(controller.selected!.timing!.kind, TimeKind.slowMotion);
    expect(
      primaryFocus?.context?.findAncestorWidgetOfExactType<Slider>(),
      isNotNull,
    );
    await controller.flush();
  });

  testWidgets('the time palette switches to settings after insertion', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert, width: 640, height: 340);
    expect(find.text('Add time edit'), findsNothing);
    expect(find.text('00:15.000'), findsNothing);
    await tap(tester, find.text('Slow Motion'));
    expect(find.byType(TimeThumbnail), findsNothing);
    expect(find.text('00:15.000'), findsOneWidget);
    expect(find.text('Time edit start'), findsOneWidget);
    await tap(tester, find.text('0.125×'));
    expect(controller.selected!.timing!.speed, .125);
    await controller.flush();
  });

  testWidgets(
    'eight illustrated time edits insert their own default interval',
    (tester) async {
      await load(tester);
      expect(find.byType(TimeThumbnail), findsNWidgets(8));
      expect(find.text('00:15.000'), findsOneWidget);
      for (final kind in TimeKind.values) {
        await tap(tester, find.byKey(ValueKey(kind)));
        final layer = controller.selected!;
        expect(layer.timing, TimeEdit.defaults(kind));
        expect(layer.end - layer.start, kind.duration);
        expect(find.text('Time edit start'), findsOneWidget);
        expect(find.text('Time edit end'), findsOneWidget);
        final mute = find.bySemanticsLabel('Mute source audio');
        final bypass = find.bySemanticsLabel('Bypass time edit');
        expect(bypass, findsOneWidget);
        if (kind == TimeKind.freezeFrame) {
          expect(mute, findsNothing);
        } else {
          final gap =
              tester.getTopLeft(bypass).dy - tester.getBottomLeft(mute).dy;
          expect(gap, 12, reason: kind.name);
        }
        expect(findPunkGlyph(PunkGlyph.layerUp), findsNothing);
        await tap(tester, findPunkGlyph(PunkGlyph.delete));
        expect(controller.layers, isEmpty);
      }
      await controller.flush();
    },
  );

  testWidgets('hover animates one scene and Space adds it without playing', (
    tester,
  ) async {
    await load(tester);
    expect(find.textContaining('Hover or focus'), findsOneWidget);
    final sample = find.byType(TimeThumbnail).first;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(sample));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.widget<TimeThumbnail>(sample).active, isTrue);
    expect(controller.layers, isEmpty);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.widget<TimeThumbnail>(sample).active, isFalse);
    Focus.of(tester.element(sample)).requestFocus();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.widget<TimeThumbnail>(sample).active, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(playback, 0);
    expect(controller.selected!.timing!.kind, TimeKind.slowMotion);
    await controller.flush();
  });

  testWidgets(
    'speed, mute, bypass, reset and preview keep the exact interval',
    (tester) async {
      await load(tester);
      await tap(tester, find.text('Slow Motion'));
      final original = controller.selected!;
      await tap(tester, find.text('0.125×'));
      expect(controller.selected!.timing!.speed, .125);
      expect(find.text('Result · 00:10.000'), findsOneWidget);
      await tap(tester, find.text('8×'));
      expect(controller.selected!.timing!.speed, 8);
      expect(controller.selected!.timing!.kind, TimeKind.speedUp);
      await tap(tester, find.text('Mute source audio'));
      await tap(tester, find.text('Bypass time edit'));
      expect(controller.selected!.timing!.muteAudio, isFalse);
      expect(controller.selected!.bypassed, isFalse);
      for (final index in [0, 1]) {
        await tap(
          tester,
          find.descendant(
            of: find.byType(PunkSwitch).at(index),
            matching: find.byType(InkWell),
          ),
        );
      }
      expect(controller.selected!.timing!.muteAudio, isTrue);
      expect(controller.selected!.bypassed, isTrue);
      expect(find.text('Result · 00:01.250'), findsOneWidget);
      await tap(tester, find.byTooltip('Reset time edit'));
      expect(controller.selected!.timing, TimeEdit.defaults(TimeKind.speedUp));
      expect(controller.selected!.start, original.start);
      expect(controller.selected!.end, original.end);
      expect(controller.selected!.bypassed, isFalse);
      await tap(tester, find.text('Preview edit'));
      expect(previews, 1);
      await controller.flush();
    },
  );

  for (final ramp in [false, true]) {
    final control = ramp ? 'ramp graph' : 'speed slider';
    testWidgets('a cancelled $control drag stays cancelled until release', (
      tester,
    ) async {
      await load(tester);
      await tap(tester, find.text(ramp ? 'Speed Ramp' : 'Slow Motion'));
      await controller.flush();
      final original = controller.selected!;
      final graph = find
          .descendant(
            of: find.byType(RampGraph),
            matching: find.byType(CustomPaint),
          )
          .last;
      final start = ramp
          ? tester.getTopLeft(graph) + const Offset(8, 50)
          : tester.getCenter(find.byType(Slider).first);
      final drag = await tester.startGesture(start);
      await drag.moveBy(ramp ? const Offset(0, -30) : const Offset(30, 0));
      await tester.pump();
      expect(controller.selected, isNot(original));
      controller.cancelGesture();
      await tester.pump();
      await drag.moveBy(ramp ? const Offset(0, -12) : const Offset(24, 0));
      await drag.up();
      await tester.pump();
      expect(controller.selected, original);
      expect(controller.dirty, isFalse);
    });
  }

  testWidgets(
    'the ramp graph and shortcuts update both rates and support undo',
    (tester) async {
      await load(tester);
      await tap(tester, find.text('Speed Ramp'));
      expect(find.text('Result · 00:01.440'), findsOneWidget);
      final panel = find.byType(RampGraph);
      final graph = find
          .descendant(of: panel, matching: find.byType(CustomPaint))
          .last;
      final point = tester.getTopLeft(graph) + const Offset(8, 50);
      await tester.dragFrom(point, const Offset(0, -45));
      await tester.pumpAndSettle();
      expect(controller.selected!.timing!.speed, 8);
      expect(controller.selected!.timing!.endSpeed, 2);
      await tap(tester, findPunkGlyph(PunkGlyph.undo));
      expect(controller.selected!.timing!.speed, .5);
      await tap(tester, find.byTooltip('Swap start and end speeds'));
      expect(controller.selected!.timing!.speed, 2);
      expect(controller.selected!.timing!.endSpeed, .5);
      await tap(
        tester,
        find.descendant(
          of: find.byType(TimeChoices).last,
          matching: find.text('4×'),
        ),
      );
      expect(controller.selected!.timing!.endSpeed, 4);
      expect(find.text('Result · 00:00.600'), findsOneWidget);
      await controller.flush();
    },
  );

  testWidgets(
    'freeze accepts exact hold times and repeats include the initial play',
    (tester) async {
      await load(tester);
      await tap(tester, find.text('Freeze Frame'));
      await tap(tester, find.text('0.25 s'));
      expect(
        controller.selected!.timing!.hold,
        const Duration(milliseconds: 250),
      );
      await tester.enterText(find.byType(EditableText).last, '1.234');
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(
        controller.selected!.timing!.hold,
        const Duration(milliseconds: 1234),
      );
      await tap(tester, findPunkGlyph(PunkGlyph.delete));
      await tap(tester, find.text('Stutter'));
      expect(find.text('8×'), findsNothing);
      await tap(tester, find.text('8 plays'));
      expect(controller.selected!.timing!.repeats, 8);
      expect(find.text('Result · 00:00.960'), findsOneWidget);
      await controller.flush();
    },
  );

  testWidgets(
    'mixed layer picker routes back to time and honors occupied spans',
    (tester) async {
      await load(tester);
      controller.add(
        start: Duration.zero,
        end: const Duration(seconds: 4),
        text: 'Heading',
      );
      controller.addTime(
        timing: TimeEdit.defaults(TimeKind.reverse),
        start: Duration.zero,
        end: controller.duration,
      );
      await tester.pumpAndSettle();
      await tap(tester, findPunkGlyph(PunkGlyph.duplicate));
      expect(controller.layers.length, 2);
      await tap(tester, find.byTooltip('Layers'));
      await tap(tester, find.textContaining('Heading'));
      expect(find.byType(CaptionDrawer), findsOneWidget);
      await tap(tester, find.byTooltip('Speed & Time'));
      await tap(tester, find.byTooltip('Layers'));
      await tap(tester, find.textContaining('Reverse · 00:'));
      expect(controller.selected!.isTime, isTrue);
      await controller.flush();
    },
  );

  testWidgets(
    'a narrow drawer keeps rate controls usable with reduced motion',
    (tester) async {
      await load(
        tester,
        width: 240,
        height: 460,
        scale: 1.5,
        reducedMotion: true,
      );
      expect(find.text('Time edits can’t overlap.'), findsOneWidget);
      expect(find.textContaining('Hover'), findsNothing);
      final sample = find.byType(TimeThumbnail).first;
      Focus.of(tester.element(sample)).requestFocus();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      expect(tester.widget<TimeThumbnail>(sample).active, isFalse);
      await tap(tester, find.text('Speed Ramp'));
      await tap(
        tester,
        find.descendant(
          of: find.byType(TimeChoices).first,
          matching: find.text('2×'),
        ),
      );
      expect(controller.selected!.timing!.speed, 2);
      await tap(tester, find.text('Preview edit'));
      expect(previews, 1);
      await controller.flush();
    },
  );
}
