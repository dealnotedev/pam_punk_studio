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
import 'package:pam_punk_studio/src/editor/effects/effect_kind.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_library.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_pack.dart';
import 'package:pam_punk_studio/src/editor/stickers/sticker_source.dart';
import 'package:pam_punk_studio/src/editor/text/caption.dart';
import 'package:pam_punk_studio/src/editor/text/caption_art.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_drawer.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

import 'punk_glyph_finder.dart';

class _MemoryStore extends CaptionStore {
  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async => null;

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {}
}

class _LongSticker extends Fake implements StickerSource {
  _LongSticker(this.collection);

  @override
  final StickerCollection collection;
  @override
  Duration get period => const Duration(seconds: 8);
}

class _Library extends StickerLibrary {
  _Library() : super(builtIns: stickerPack);

  @override
  final favorites = <String>[];
  @override
  final recent = <String>[];
  @override
  final imports = List.generate(17, (i) => 'file:$i');

  void star(String id) {
    if (!favorites.remove(id)) favorites.add(id);
    notifyListeners();
  }
}

void main() {
  late CaptionController controller;
  late FocusNode focus;
  var previews = 0;
  var playback = 0;
  var imports = 0;

  void add() => controller.add(
    start: const Duration(seconds: 1),
    end: const Duration(seconds: 5),
    text: 'Your text',
  );

  Future<void> load(
    WidgetTester tester, {
    bool empty = false,
    double width = 368,
    double height = 980,
    double scale = 1,
    LayerToolMode mode = LayerToolMode.combined,
    _Library? library,
  }) async {
    previews = playback = imports = 0;
    if (library != null) addTearDown(library.dispose);
    controller = CaptionController(store: _MemoryStore());
    focus = FocusNode();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    await controller.open(
      const VideoInfo(
        path: 'clip.mp4',
        duration: Duration(seconds: 12),
        hasAudio: true,
        averageFrameRate: 60,
      ),
    );
    if (!empty) add();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...GlobalMaterialLocalizations.delegates,
        ],
        theme: scale == 1 ? Themes.dark : Themes.light,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.space): () => playback++,
            },
            child: StatefulBuilder(
              builder: (context, setState) => CaptionDrawer(
                mode: mode,
                controller: controller,
                library: library,
                stickers: library != null,
                onImport: () => imports++,
                onFavorite: library?.star,
                onRemoveImport: library?.imports.remove,
                onSticker: (id) {
                  library!.recent.add(id);
                  const start = Duration(seconds: 1);
                  final duration = Caption.insertionDuration(
                    sticker: library.sources[id],
                  );
                  controller.add(
                    start: start,
                    end: start + duration,
                    text: library.labelFor(id),
                    stickerId: id,
                  );
                  if (mode == LayerToolMode.insert) {
                    setState(() => mode = LayerToolMode.inspect);
                  }
                },
                textFocus: focus,
                autofocus: !empty,
                onPreview: () => previews++,
                onSelect: (layer) => controller.select(layer.id),
                onClose: () {},
                onAdd: add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  final content = find.descendant(
    of: find.byType(PunkTextField),
    matching: find.byType(TextField),
  );

  Future<void> tap(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  testWidgets('the text inspector opens ready to replace the inserted text', (
    tester,
  ) async {
    await load(tester, height: 340, mode: LayerToolMode.inspect);
    expect(find.text('Animate sticker'), findsNothing);
    expect(find.text('Add text'), findsNothing);
    expect(find.byTooltip('Text layers'), findsNothing);
    expect(findPunkGlyph(PunkGlyph.undo), findsNothing);
    expect(focus.hasFocus, isTrue);
    final field = tester.widget<TextField>(content).controller!;
    expect(field.selection.textInside(field.text), 'Your text');
    await tester.enterText(content, 'Now playing');
    await tester.pumpAndSettle();
    await tap(tester, find.text('Motion'));
    await tap(tester, find.text('None').first);
    await tap(tester, find.text('Slide'));
    await tap(tester, find.text('Preview animation'));
    expect(previews, 1);
    expect(controller.selected!.text, 'Now playing');
    await controller.flush();
  });

  testWidgets('text editing stays local to each layer and supports undo', (
    tester,
  ) async {
    await load(tester, empty: true);
    expect(find.byType(PunkTextField), findsNothing);
    await tap(tester, find.text('Add text'));
    final field = tester.widget<TextField>(content);
    expect(focus.hasFocus, isTrue);
    expect(
      field.controller!.selection.textInside(field.controller!.text),
      'Your text',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    expect(playback, 0);
    await tester.enterText(content, 'First line\nSecond line');
    await tester.pumpAndSettle();
    final source = controller.selected!;
    expect(source.text, 'First line\nSecond line');
    await tap(tester, findPunkGlyph(PunkGlyph.duplicate));
    expect(controller.layers.length, 2);
    final copy = controller.selected!;
    expect(copy.id, isNot(source.id));
    await tap(tester, findPunkGlyph(PunkGlyph.layerDown));
    expect(controller.layers, [copy, source]);
    await tester.enterText(content, 'New layer');
    await tester.pumpAndSettle();
    await tap(tester, findPunkGlyph(PunkGlyph.undo));
    expect(field.controller!.text, source.text);
    await tap(tester, findPunkGlyph(PunkGlyph.redo));
    expect(field.controller!.text, 'New layer');
    await tap(tester, find.byTooltip('Text layers'));
    await tap(tester, find.textContaining('First line Second line'));
    expect(controller.selected, source);
    expect(field.controller!.text, source.text);
    // Deleting leaves nothing selected, so a second click cannot remove a
    // layer the user never chose.
    await tap(tester, findPunkGlyph(PunkGlyph.delete));
    expect(controller.selected, isNull);
    expect(content, findsNothing);
    controller.select(controller.layers.single.id);
    await tester.pumpAndSettle();
    expect(controller.selected!.text, 'New layer');
    await tap(tester, findPunkGlyph(PunkGlyph.delete));
    expect(controller.selected, isNull);
    expect(content, findsNothing);
    await tap(tester, findPunkGlyph(PunkGlyph.undo));
    expect(controller.selected!.text, 'New layer');
    await controller.flush();
  });

  testWidgets('Hide layer keeps the text on the timeline and is undoable', (
    tester,
  ) async {
    await load(tester);
    final layer = controller.selected!;
    final hide = find.widgetWithText(PunkSwitch, 'Hide layer');
    expect(hide, findsOneWidget);
    await tap(tester, find.text('Hide layer'));
    expect(controller.selected!.bypassed, isFalse);
    await tap(
      tester,
      find.descendant(of: hide, matching: find.byType(InkWell)),
    );
    expect(controller.selected!.bypassed, isTrue);
    expect(controller.layers.single.id, layer.id);
    await tap(tester, findPunkGlyph(PunkGlyph.undo));
    expect(controller.selected!.bypassed, isFalse);
    await controller.flush();
  });

  testWidgets('the text limit counts complete graphemes', (tester) async {
    await load(tester);
    final max = 'a\u0301' * Caption.maxLength;
    await tester.enterText(content, '${max}b');
    await tester.pumpAndSettle();
    expect(controller.selected!.text, max);
    expect(find.text('512 / 512'), findsOneWidget);
    await controller.flush();
  });

  testWidgets(
    'font shortcuts follow Cyrillic keys and leave composition alone',
    (tester) async {
      await load(tester);
      final field = tester.widget<TextField>(content).controller!;
      Future<bool> key(int code, PhysicalKeyboardKey physical) =>
          tester.sendKeyEvent(
            LogicalKeyboardKey(code),
            physicalKey: physical,
            platform: 'web',
          );
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await key(0x0438, PhysicalKeyboardKey.keyB);
      await key(0x0448, PhysicalKeyboardKey.keyI);
      await tester.pump();
      expect(controller.selected!.bold, isFalse);
      expect(controller.selected!.italic, isFalse);
      // A remapped Latin letter still wins over the physical key.
      await key(LogicalKeyboardKey.keyJ.keyId, PhysicalKeyboardKey.keyB);
      expect(controller.selected!.bold, isFalse);
      final composing = field.value.copyWith(
        composing: const TextRange(start: 0, end: 3),
      );
      field.value = composing;
      expect(await key(0x0438, PhysicalKeyboardKey.keyB), isFalse);
      expect(await tester.sendKeyEvent(LogicalKeyboardKey.keyI), isFalse);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(field.value, composing);
      expect(controller.selected!.bold, isFalse);
      expect(controller.selected!.italic, isFalse);
      await controller.flush();
    },
  );

  testWidgets('font buttons announce toggles and one alignment choice', (
    tester,
  ) async {
    await load(tester);
    final bold = find.byTooltip('Bold');
    final italic = find.byTooltip('Italic');
    await tester.ensureVisible(bold);
    await tester.pumpAndSettle();
    expect(tester.getSemantics(bold), isSemantics(isToggled: true));
    await tap(tester, bold);
    expect(tester.getSemantics(bold), isSemantics(isToggled: false));
    expect(tester.getSemantics(italic), isSemantics(isToggled: true));
    await tap(tester, find.byTooltip('Align left'));
    expect(
      tester.getSemantics(find.byTooltip('Align left')),
      isSemantics(isInMutuallyExclusiveGroup: true, isSelected: true),
    );
    expect(
      tester.getSemantics(find.byTooltip('Center text')),
      isSemantics(isInMutuallyExclusiveGroup: true, isSelected: false),
    );
    await controller.flush();
  });

  testWidgets('font shortcuts keep the text selection and focus', (
    tester,
  ) async {
    await load(tester);
    final field = tester.widget<TextField>(content);
    const selection = TextSelection(baseOffset: 2, extentOffset: 6);
    field.controller!.selection = selection;
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyB);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
    expect(controller.selected!.bold, isFalse);
    expect(controller.selected!.italic, isFalse);
    expect(focus.hasFocus, isTrue);
    expect(field.controller!.selection, selection);
    await controller.flush();
  });

  testWidgets(
    'presets, typography, paint and controls update the selected layer',
    (tester) async {
      await load(tester);
      expect(
        find.byType(CaptionPreview),
        findsNWidgets(CaptionPreset.values.length),
      );
      for (final preset in ['Studio', 'Meme', 'Clean', 'Neon', 'Comic']) {
        expect(find.text(preset), findsOneWidget);
        expect(find.byTooltip(preset), findsNothing);
      }
      await tap(tester, find.text('Comic'));
      expect(controller.selected!.preset, CaptionPreset.comic);
      await tap(tester, find.byTooltip('Font'));
      await tap(tester, find.text('Georgia'));
      expect(controller.selected!.font, CaptionFont.serif);
      await tap(tester, findPunkGlyph(PunkGlyph.bold));
      expect(controller.selected!.bold, isFalse);
      await tap(tester, findPunkGlyph(PunkGlyph.italic));
      expect(controller.selected!.italic, isFalse);
      await tap(tester, findPunkGlyph(PunkGlyph.alignLeft));
      expect(controller.selected!.alignment, TextAlign.left);
      await tap(tester, find.byTooltip('#FF68BC'));
      expect(controller.selected!.color, const Color(0xffff68bc));
      await tap(tester, find.text('Outline'));
      final hex = find.bySemanticsLabel('Hex color');
      await tester.enterText(hex, '#abcdef');
      await tester.pumpAndSettle();
      expect(controller.selected!.strokeColor, const Color(0xffabcdef));
      expect(controller.selected!.strokeWidth, greaterThan(0));
      await tap(tester, find.text('Background'));
      await tap(tester, find.byTooltip('#FFFFFF'));
      expect(controller.selected!.background, Colors.white);
      await tap(tester, find.byType(Slider).last);
      expect(controller.selected!.background.a, closeTo(.5, .02));
      await tap(tester, find.text('Drop shadow'));
      expect(controller.selected!.shadow, isFalse);
      await tap(
        tester,
        find.descendant(
          of: find.widgetWithText(PunkSwitch, 'Drop shadow'),
          matching: find.byType(InkWell),
        ),
      );
      expect(controller.selected!.shadow, isTrue);
      expect(controller.selected!.preset, CaptionPreset.comic);
      await controller.flush();
    },
  );

  testWidgets('transparent backgrounds show no active swatch or hex value', (
    tester,
  ) async {
    await load(tester);
    await tap(tester, find.text('Meme'));
    await tap(tester, find.text('Background'));
    Finder check(String hex) => find.descendant(
      of: find.byTooltip('#$hex'),
      matching: findPunkGlyph(PunkGlyph.check),
    );

    expect(check('000000'), findsNothing);
    expect(find.text('000000'), findsNothing);
    expect(find.text('None'), findsOneWidget);

    await tap(tester, find.byTooltip('#FF68BC'));
    expect(check('FF68BC'), findsOneWidget);
    expect(find.text('FF68BC'), findsOneWidget);
    controller.update(
      controller.selected!.copyWith(background: const Color(0x00ff68bc)),
    );
    await tester.pumpAndSettle();
    expect(check('FF68BC'), findsNothing);
    expect(find.text('FF68BC'), findsNothing);
    expect(find.text('None'), findsOneWidget);

    final hex = find.bySemanticsLabel(RegExp('Hex color'));
    await tester.enterText(hex, '000000');
    await tester.pumpAndSettle();
    expect(controller.selected!.background, Colors.black);
    expect(check('000000'), findsOneWidget);
    await controller.flush();
  });

  testWidgets('moving and animating text does not reset the other settings', (
    tester,
  ) async {
    await load(tester);
    await tap(tester, find.text('Position'));
    await tap(tester, find.byType(Slider).at(2));
    expect(controller.selected!.width, closeTo(.55, .02));
    await tap(tester, find.text('Motion'));
    expect(find.byTooltip('In'), findsNothing);
    expect(find.byTooltip('Out'), findsNothing);
    await tap(tester, find.text('None').first);
    await tap(tester, find.text('Slide'));
    await tap(tester, find.text('None').last);
    await tap(tester, find.text('Fade'));
    await tap(tester, find.byType(Slider));
    await tap(tester, find.text('Preview animation'));
    final layer = controller.selected!;
    expect(previews, 1);
    expect(layer.width, closeTo(.55, .02));
    expect(layer.entrance, CaptionMotion.slide);
    expect(layer.exit, CaptionMotion.fade);
    expect(layer.motionDuration.inMilliseconds, closeTo(1000, 20));
    await controller.flush();
  });

  testWidgets('a narrow drawer scrolls at high text scale', (tester) async {
    await load(tester, width: 240, height: 390, scale: 1.6);
    await tap(tester, find.text('Clean'));
    await tap(tester, find.text('Position'));
    await tap(tester, find.text('Motion'));
    await tap(tester, find.text('None').first);
    await tap(tester, find.text('Pop'));
    expect(controller.selected!.entrance, CaptionMotion.pop);
    await controller.flush();
  });

  final studio = stickerPack.where(
    (s) => s.collection == StickerCollection.studio,
  );

  for (final (width, scale) in [(240.0, 1.5), (664.0, 1.0)]) {
    testWidgets('sticker tabs stay in one icon row at width $width', (
      tester,
    ) async {
      await load(
        tester,
        library: _Library(),
        mode: LayerToolMode.insert,
        width: width,
        height: 300,
        scale: scale,
      );
      const tabs = ['Studio', 'Specials', 'Imported', 'Favorites', 'Recent'];
      final first = find.bySemanticsLabel(tabs.first);
      final size = tester.getSize(first);
      final y = tester.getCenter(first).dy;
      var previousX = 0.0;
      for (final label in tabs) {
        final tab = find.bySemanticsLabel(label);
        expect(find.text(label), findsNothing);
        expect(tab.hitTestable(), findsOneWidget);
        expect(tester.getSize(tab), size);
        final center = tester.getCenter(tab);
        expect(center.dy, y);
        expect(center.dx, greaterThan(previousX));
        previousX = center.dx;
        expect(
          tester.getSemantics(tab),
          isSemantics(
            tooltip: label,
            isSelected: label == 'Studio',
            hasTapAction: true,
          ),
        );
      }
      final specials = find.bySemanticsLabel('Specials');
      expect(
        find.descendant(
          of: specials,
          matching: findPunkGlyph(PunkGlyph.diamond),
        ),
        findsOneWidget,
      );
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(specials));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpAndSettle();
      expect(find.text('Specials'), findsOneWidget);
      expect(find.text('Facepalm'), findsNothing);
      await mouse.removePointer();
      await tester.pumpAndSettle();
      await tester.tap(specials);
      await tester.pumpAndSettle();
      expect(tester.getSemantics(specials), isSemantics(isSelected: true));
      expect(
        tester.getSemantics(find.bySemanticsLabel('Studio')),
        isSemantics(isSelected: false),
      );
      expect(find.text('Facepalm').hitTestable(), findsOneWidget);
      expect(find.text('Yes Cat'), findsOneWidget);
      expect(find.text('No Cat'), findsOneWidget);
      expect(find.text('Rain Cat'), findsOneWidget);
      expect(find.text('Tongue Cat'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Studio'));
      await tester.pumpAndSettle();
      expect(find.text('Facepalm'), findsNothing);
      expect(find.text('Yes Cat'), findsNothing);
      expect(find.text('No Cat'), findsNothing);
      expect(find.text('Rain Cat'), findsNothing);
      expect(find.text('Tongue Cat'), findsNothing);
      expect(find.text(studio.first.label).hitTestable(), findsOneWidget);
      await controller.flush();
    });
  }

  Future<Finder> scrollToLastSticker(WidgetTester tester, String id) async {
    expect(findPunkGlyph(PunkGlyph.arrowBack), findsNothing);
    expect(findPunkGlyph(PunkGlyph.arrowForward), findsNothing);
    expect(find.byType(Scrollable), findsOneWidget);
    final scroll = tester.state<ScrollableState>(find.byType(Scrollable));
    final tile = find.byKey(ValueKey(id));
    expect(tile.hitTestable(), findsNothing);
    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, greaterThan(0));
    expect(tile.hitTestable(), findsOneWidget);
    return tile;
  }

  testWidgets(
    'Studio scrolls in the drawer to preview and insert the last sticker',
    (tester) async {
      await load(
        tester,
        library: _Library(),
        mode: LayerToolMode.insert,
        width: 664,
        height: 300,
      );
      expect(find.byTooltip(studio.first.label), findsNothing);
      expect(find.text(studio.first.label).hitTestable(), findsOneWidget);
      expect(findPunkGlyph(PunkGlyph.play), findsNWidgets(studio.length));
      final last = studio.last;
      final tile = await scrollToLastSticker(tester, last.id);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(tile));
      await tester.pump();
      await tester.pump(const Duration(seconds: 2));
      expect(tester.hasRunningAnimations, isTrue);
      await mouse.removePointer();
      await tester.pumpAndSettle();
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(controller.selected!.stickerId, last.id);
      expect(controller.selected!.text, last.label);
      await controller.flush();
    },
  );

  testWidgets('the sticker palette reveals timing after adding a sticker', (
    tester,
  ) async {
    await load(
      tester,
      library: _Library(),
      mode: LayerToolMode.insert,
      width: 392,
      height: 245,
    );
    expect(find.text('Content'), findsNothing);
    expect(find.text('Add sticker'), findsNothing);
    final sticker = studio.last;
    await tap(tester, find.text(sticker.label));
    expect(controller.selected!.stickerId, sticker.id);
    expect(find.bySemanticsLabel('Studio'), findsNothing);
    expect(find.text('Sticker start').hitTestable(), findsOneWidget);
    await tap(tester, find.byTooltip('Flip horizontally'));
    expect(controller.selected!.flipX, isTrue);
    await controller.flush();
  });

  test('only long built-in stickers extend the default sticker length', () {
    const standard = Duration(seconds: 2);
    final imported = _LongSticker(StickerCollection.imported);
    final builtIn = _LongSticker(StickerCollection.specials);
    expect(Caption.insertionDuration(), standard);
    expect(Caption.insertionDuration(sticker: studio.first), standard);
    expect(Caption.insertionDuration(sticker: imported), standard);
    expect(Caption.insertionDuration(sticker: builtIn), builtIn.period);
    for (final effect in EffectKind.values) {
      expect(Caption.insertionDuration(effect: effect), effect.duration);
    }
  });

  testWidgets(
    'Facepalm is exclusive to Specials and supports favorites and recent',
    (tester) async {
      final library = _Library();
      await load(tester, library: library, empty: true);
      final facepalm = find.byKey(const ValueKey('facepalm'));
      expect(facepalm, findsNothing);
      await tap(tester, find.bySemanticsLabel('Specials'));
      expect(facepalm, findsOneWidget);
      expect(
        find.descendant(of: facepalm, matching: findPunkGlyph(PunkGlyph.play)),
        findsOneWidget,
      );
      expect(find.text(studio.first.label), findsNothing);
      expect(find.byTooltip('Add to favorites'), findsNothing);
      await tap(tester, find.bySemanticsLabel('Add to favorites · Facepalm'));
      expect(library.favorites, ['facepalm']);
      expect(controller.layers, isEmpty);
      await tap(tester, find.bySemanticsLabel('Favorites'));
      expect(facepalm, findsOneWidget);
      expect(find.byTooltip('Remove from favorites'), findsNothing);
      await tap(
        tester,
        find.bySemanticsLabel('Remove from favorites · Facepalm'),
      );
      expect(library.favorites, isEmpty);
      expect(find.textContaining('Use the star'), findsOneWidget);
      await tap(tester, find.bySemanticsLabel('Specials'));
      await tap(tester, facepalm);
      expect(controller.selected!.stickerId, 'facepalm');
      expect(controller.selected!.text, 'Facepalm');
      expect(library.recent, ['facepalm']);
      expect(find.text('Content'), findsNothing);
      expect(find.text('Style'), findsNothing);
      expect(find.text('Sticker start'), findsOneWidget);
      expect(find.text('Size'), findsOneWidget);
      await tap(tester, find.text('Add sticker'));
      await tap(tester, find.bySemanticsLabel('Recent'));
      expect(facepalm, findsOneWidget);
      await tap(tester, facepalm);
      expect(controller.layers.length, 2);
      expect(find.bySemanticsLabel('Recent'), findsNothing);
      await controller.flush();
    },
  );

  testWidgets('sticker animation is independent of layer motion and undoable', (
    tester,
  ) async {
    await load(tester, library: _Library(), empty: true);
    final loop = studio.firstWhere((s) => s.period > Duration.zero);
    await tap(tester, find.text(loop.label));
    final toggle = find.bySemanticsLabel('Animate sticker');
    expect(tester.getSemantics(toggle), isSemantics(isToggled: true));
    await tap(tester, find.text('Animate sticker'));
    expect(controller.selected!.animateSticker, isTrue);
    await tap(tester, toggle);
    expect(controller.selected!.animateSticker, isFalse);

    await tap(tester, find.text('Motion'));
    expect(tester.getSemantics(toggle), isSemantics(isToggled: false));
    final preview = find.text('Preview animation');
    expect(tester.getSemantics(preview), isSemantics(isEnabled: false));
    await tap(tester, findPunkGlyph(PunkGlyph.undo));
    expect(tester.getSemantics(toggle), isSemantics(isToggled: true));
    await tap(tester, preview);
    expect(previews, 1);

    await tap(tester, toggle);
    await tap(tester, find.text('None').last);
    await tap(tester, find.text('Fade'));
    await tap(tester, preview);
    expect(previews, 2);
    expect(controller.selected!.animateSticker, isFalse);
    expect(controller.selected!.exit, CaptionMotion.fade);
    await controller.flush();
  });

  testWidgets('stickers share position and motion but have independent flips', (
    tester,
  ) async {
    final library = _Library();
    await load(tester, library: library, empty: true);
    final loop = studio.firstWhere((source) => source.period > Duration.zero);
    await tap(tester, find.text(loop.label));
    await tap(tester, find.byTooltip('Flip horizontally'));
    await tap(tester, find.byTooltip('Flip vertically'));
    expect(controller.selected!.flipX, isTrue);
    expect(controller.selected!.flipY, isTrue);
    await tap(tester, find.byType(Slider).at(2));
    expect(controller.selected!.width, closeTo(.525, .02));
    await tap(tester, find.text('Reset position'));
    expect(controller.selected!.width, Caption.stickerWidth);
    expect(controller.selected!.flipX, isFalse);
    expect(controller.selected!.flipY, isFalse);
    await tap(tester, find.text('Motion'));
    await tap(tester, find.text('Preview animation'));
    expect(previews, 1);
    expect(find.byTooltip('In'), findsNothing);
    expect(find.byTooltip('Out'), findsNothing);
    await tap(tester, find.text('None').first);
    await tap(tester, find.text('Bounce'));
    await tap(tester, find.text('None').last);
    await tap(tester, find.text('Spin'));
    expect(controller.selected!.entrance, CaptionMotion.bounce);
    expect(controller.selected!.exit, CaptionMotion.spin);
    add();
    await tester.pumpAndSettle();
    expect(find.byType(PunkTextField), findsOneWidget);
    await tap(tester, find.text('Motion'));
    await tap(tester, find.text('None').last);
    await tap(tester, find.text('Shake'));
    expect(controller.selected!.exit, CaptionMotion.shake);
    await tap(tester, find.byTooltip('Layers'));
    await tap(tester, find.textContaining(loop.label));
    expect(controller.selected!.stickerId, loop.id);
    expect(controller.selected!.exit, CaptionMotion.spin);
    expect(find.byType(PunkTextField), findsNothing);
    await controller.flush();
  });

  testWidgets(
    'imports can be browsed and missing stickers reimported at narrow widths',
    (tester) async {
      const longName = 'A sticker with a name wider than its tile';
      final library = _Library()..imports[0] = longName;
      await load(
        tester,
        width: 240,
        height: 430,
        scale: 1.5,
        library: library,
        empty: true,
      );
      await tap(tester, findPunkGlyph(PunkGlyph.folderOpen));
      expect(find.byTooltip(longName), findsOneWidget);
      final last = library.imports.last;
      final tile = await scrollToLastSticker(tester, last);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(controller.selected!.stickerId, last);
      expect(find.textContaining('A sticker is missing'), findsOneWidget);
      expect(find.text('Animate sticker'), findsNothing);
      await tap(tester, find.text('Import'));
      expect(imports, 1);
      await controller.flush();
    },
  );

  testWidgets('removing an imported sticker does not insert it', (
    tester,
  ) async {
    final library = _Library();
    await load(tester, library: library, empty: true);
    await tap(tester, findPunkGlyph(PunkGlyph.folderOpen));
    await tap(tester, find.byTooltip('Remove from library · file:0'));
    expect(library.imports, isNot(contains('file:0')));
    expect(controller.layers, isEmpty);
  });

  testWidgets('animated sticker previews stop when the mouse leaves', (
    tester,
  ) async {
    await load(tester, library: _Library(), empty: true);
    final loop = studio.firstWhere((source) => source.period > Duration.zero);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.byKey(ValueKey(loop.id))));
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(tester.hasRunningAnimations, isTrue);
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(tester.hasRunningAnimations, isFalse);
    await mouse.removePointer();
    await controller.flush();
  });
}
