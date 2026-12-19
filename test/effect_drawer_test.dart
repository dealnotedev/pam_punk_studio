import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/punk_text_field.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_drawer.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/effects/effect_thumbnail.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_drawer.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/editor/time/time_edit.dart';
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
    var effects = true;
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
                  setState(() => effects = layer.isEffect);
                }

                return effects
                    ? EffectDrawer(
                        mode: mode,
                        controller: controller,
                        onClose: () {},
                        onPreview: () => previews++,
                        onSeek: seeks.add,
                        onSelect: select,
                        onAdd: (effect) {
                          controller.add(
                            start: playhead,
                            end: playhead + effect.duration,
                            effect: effect,
                          );
                          if (mode == LayerToolMode.insert) {
                            setState(() => mode = LayerToolMode.inspect);
                          }
                        },
                      )
                    : CaptionDrawer(
                        controller: controller,
                        onClose: () {},
                        onAdd: () {},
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

  testWidgets('an effect opens its controls in place of the library', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert, width: 640, height: 310);
    expect(find.text('Add effect'), findsNothing);
    await tap(tester, find.text('Punch Zoom'));
    expect(find.byType(EffectThumbnail), findsNothing);
    expect(find.byTooltip('Layers'), findsNothing);
    expect(find.text('Intensity').hitTestable(), findsOneWidget);
    await tap(tester, find.text('0.25 s'));
    expect(controller.selected!.end, const Duration(milliseconds: 1250));
    await controller.flush();
  });

  testWidgets(
    'the four groups expose each effect once without inserting anything',
    (tester) async {
      await load(tester);
      final shown = <EffectKind>[];
      for (final (group, label) in [
        (EffectGroup.camera, 'Camera'),
        (EffectGroup.glitch, 'Glitch'),
        (EffectGroup.light, 'Light'),
        (EffectGroup.fun, 'Fun'),
      ]) {
        await tap(tester, find.text(label));
        final thumbnails = tester.widgetList<EffectThumbnail>(
          find.byType(EffectThumbnail),
        );
        expect(
          thumbnails.map((t) => t.effect),
          EffectKind.values.where((e) => e.group == group),
        );
        shown.addAll(thumbnails.map((t) => t.effect));
      }
      expect(shown, unorderedEquals(EffectKind.values));
      expect(controller.layers, isEmpty);
    },
  );

  testWidgets('hover previews a tile and Space inserts it from the keyboard', (
    tester,
  ) async {
    await load(tester);
    final tile = find.byType(EffectThumbnail).first;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(tile));
    await tester.pump();
    expect(tester.widget<EffectThumbnail>(tile).active, isTrue);
    expect(controller.layers, isEmpty);
    await mouse.removePointer();
    await tester.pumpAndSettle();
    expect(tester.widget<EffectThumbnail>(tile).active, isFalse);
    Focus.of(tester.element(tile)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(playback, 0);
    expect(controller.selected!.effect, EffectKind.punchZoom);
    expect(tester.widget<EffectThumbnail>(tile).active, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(controller.selected!.intensity, .71);
    await controller.flush();
  });

  testWidgets('browsing more effects keeps the current edit until insertion', (
    tester,
  ) async {
    await load(tester, height: 560);
    await tap(tester, find.text('Punch Zoom'));
    final selected = controller.selected!;
    await tap(tester, find.text('Glitch'));
    final tile = find.byKey(const ValueKey(EffectKind.digitalGlitch));
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    final size = tester.getSize(tile);
    await mouse.moveTo(tester.getCenter(tile));
    await tester.pump();
    expect(tester.getSize(tile), size);
    expect(
      tester
          .widgetList<EffectThumbnail>(find.byType(EffectThumbnail))
          .where((item) => item.active)
          .map((item) => item.effect),
      [EffectKind.digitalGlitch],
    );
    expect(controller.selected, selected);
    await mouse.removePointer();
    await tap(tester, tile);
    expect(controller.selected!.effect, EffectKind.digitalGlitch);
    expect(controller.layers.length, 2);
    expect(find.text('Intensity').hitTestable(), findsOneWidget);
    await controller.flush();
  });

  testWidgets(
    'quick duration, focus, bypass, reset and preview affect one interval',
    (tester) async {
      await load(tester);
      await tap(tester, find.text('Punch Zoom'));
      final original = controller.selected!;
      expect(original.intensity, EffectKind.punchZoom.defaultIntensity);
      expect(find.text('Effect start'), findsOneWidget);
      expect(find.text('Effect end'), findsOneWidget);
      expect(findPunkGlyph(PunkGlyph.layerDown), findsNothing);
      expect(findPunkGlyph(PunkGlyph.layerUp), findsNothing);
      await tap(tester, find.text('0.25 s'));
      expect(
        controller.selected!.end - original.start,
        const Duration(milliseconds: 250),
      );
      expect(seeks.single, original.start + const Duration(milliseconds: 125));
      await tap(tester, find.byType(Slider).first);
      expect(controller.selected!.intensity, closeTo(.5, .02));
      final focus = find.byType(Slider).at(1);
      await tester.tapAt(tester.getCenter(focus) + const Offset(32, 0));
      await tester.pumpAndSettle();
      expect(controller.selected!.x, greaterThan(.5));
      await tap(tester, find.text('Turn off (keep settings)'));
      expect(controller.selected!.bypassed, isFalse);
      await tap(
        tester,
        find.descendant(
          of: find.byType(PunkSwitch),
          matching: find.byType(InkWell),
        ),
      );
      expect(controller.selected!.bypassed, isTrue);
      await tap(tester, find.byTooltip('Reset effect'));
      expect(controller.selected!.bypassed, isFalse);
      expect(controller.selected!.intensity, original.intensity);
      expect(controller.selected!.x, .5);
      expect(
        controller.selected!.end - original.start,
        const Duration(milliseconds: 250),
      );
      await tap(tester, find.text('Preview effect'));
      expect(previews, 1);
      await controller.flush();
    },
  );

  testWidgets(
    'layer actions and selection work across text and video effects',
    (tester) async {
      await load(tester);
      controller.add(
        start: Duration.zero,
        end: const Duration(seconds: 3),
        text: 'Hello',
      );
      controller.select(null);
      await tester.pumpAndSettle();
      await tap(tester, find.text('Glitch'));
      await tap(tester, find.text('VHS'));
      expect(find.byType(Slider), findsOneWidget);
      final first = controller.selected!;
      await tap(tester, findPunkGlyph(PunkGlyph.duplicate));
      expect(controller.layers.length, 3);
      await tap(tester, findPunkGlyph(PunkGlyph.delete));
      // Deleting never selects a neighbor the user did not choose.
      expect(controller.selected, isNull);
      await tap(tester, findPunkGlyph(PunkGlyph.undo));
      expect(controller.layers.length, 3);
      await tap(tester, findPunkGlyph(PunkGlyph.redo));
      await tap(tester, find.byTooltip('Layers'));
      await tap(tester, find.textContaining('Hello'));
      expect(find.byType(PunkTextField), findsOneWidget);
      await tap(tester, find.byTooltip('Layers'));
      await tap(tester, find.textContaining('VHS'));
      expect(controller.selected, first);
      expect(find.byType(PunkTextField), findsNothing);
      expect(find.text('VHS'), findsOneWidget);
      await controller.flush();
    },
  );

  testWidgets(
    'duration shortcuts can place an effect past the source end inside Pause',
    (tester) async {
      await load(tester);
      const from = Duration(seconds: 11);
      controller.addTime(
        timing: const TimeEdit(
          kind: TimeKind.pause,
          hold: Duration(seconds: 5),
        ),
        start: from,
        end: from + const Duration(microseconds: 1),
      );
      controller.add(
        effect: EffectKind.punchZoom,
        outputTime: true,
        start: const Duration(seconds: 13),
        end: const Duration(seconds: 14),
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('2 s'));
      expect(controller.selected!.end, const Duration(seconds: 15));
      expect(seeks.single, const Duration(seconds: 14));
      await controller.flush();
    },
  );

  testWidgets('narrow layouts honor reduced motion and the end of the movie', (
    tester,
  ) async {
    await load(
      tester,
      width: 240,
      height: 430,
      scale: 1.5,
      reducedMotion: true,
      playhead: const Duration(milliseconds: 11600),
    );
    await tap(tester, findPunkGlyph(PunkGlyph.themeLight));
    final tile = find.byType(EffectThumbnail).first;
    Focus.of(tester.element(tile)).requestFocus();
    await tester.pump();
    expect(tester.widget<EffectThumbnail>(tile).active, isFalse);
    await tap(tester, find.text('White Flash'));
    final original = controller.selected!;
    await tap(tester, find.text('2 s').first);
    expect(controller.selected, original);
    await tap(tester, find.text('0.25 s'));
    expect(controller.selected!.end, const Duration(milliseconds: 11850));
    await controller.flush();
  });
}
