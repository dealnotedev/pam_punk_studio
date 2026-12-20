import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_icons/pam_punk_icons.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/punk_dialog.dart';
import 'package:pam_punk_studio/src/app/ui/punk_text_field.dart';
import 'package:pam_punk_studio/src/app/ui/punk_toggle.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/fun/fun_preset.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_drawer.dart';
import 'package:pam_punk_studio/src/editor/sounds/sound_source.dart';
import 'package:pam_punk_studio/src/editor/sounds/waveform.dart';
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
  late List<String?> auditions;
  late List<Caption> saved;
  late List<Caption> selected;
  late List<String> deleted;
  late int previews;
  late int playback;
  late int imports;
  final sources = {
    for (final (id, name, category) in [
      ('boom', 'Big boom', 'Impacts'),
      ('bass', 'Bass drop', 'Impacts'),
      ('coin', 'Coin', 'Game'),
      ('censor', 'Censor beep', 'Comedy'),
    ])
      id: SoundSource(
        id: id,
        label: name,
        category: category,
        samples: Int16List(96000),
      ),
  };

  Future<void> load(
    WidgetTester tester, {
    double width = 368,
    double height = 980,
    double scale = 1,
    bool preset = false,
    bool muted = false,
    bool hasAudio = true,
    LayerToolMode mode = LayerToolMode.combined,
    Duration playhead = const Duration(seconds: 1),
    Stream<Duration>? positions,
    bool compose = false,
    VoidCallback? onComposed,
  }) async {
    controller = CaptionController(store: _Store());
    addTearDown(controller.dispose);
    seeks = [];
    selected = [];
    auditions = [];
    deleted = [];
    saved = [];
    previews = playback = imports = 0;
    await controller.open(
      VideoInfo(
        path: 'clip.mp4',
        duration: const Duration(seconds: 12),
        hasAudio: hasAudio,
        averageFrameRate: 60,
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, height);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var fun = preset;
    final presets = [...FunPreset.builtIns(sources)];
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
              builder: (context, setState) => SoundDrawer(
                muted: muted,
                mode: mode,
                controller: controller,
                fun: fun,
                onFunChanged: (next) => setState(() => fun = next),
                sources: sources,
                onRemoveImport: deleted.add,
                presets: presets,
                importing: false,
                onImport: () => imports++,
                onAdd: (source) {
                  controller.addSound(
                    id: source.id,
                    label: source.label,
                    start: playhead,
                    end: playhead + source.duration,
                    duration: source.duration,
                  );
                  if (mode == LayerToolMode.insert) {
                    setState(() => mode = LayerToolMode.inspect);
                  }
                },
                onAudition: (source) => auditions.add(source?.id),
                onInsert: (item) {
                  final inserted = controller.addPreset(item.name, item.layers);
                  if (inserted && mode == LayerToolMode.insert) {
                    setState(() => mode = LayerToolMode.inspect);
                  }
                },
                onSave: (name, layers) async {
                  saved = layers;
                  setState(
                    () => presets.add(
                      FunPreset(
                        id: 'custom',
                        name: name,
                        layers: layers,
                        custom: true,
                      ),
                    ),
                  );
                  return true;
                },
                onDelete: (item) => deleted.add(item.id),
                onSelect: selected.add,
                onPreview: () => previews++,
                onSeek: seeks.add,
                onClose: () {},
                position: playhead,
                positions: positions,
                composePreset: compose,
                onComposed: onComposed,
              ),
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

  Future<void> enterTime(WidgetTester tester, int index, String time) async {
    final field = find.byType(EditableText).at(index);
    await tester.ensureVisible(field);
    await tester.enterText(field, time);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
  }

  testWidgets('Censor beep inserts and resets with full ducking', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert);
    await tap(tester, find.byTooltip('Sound category'));
    await tap(tester, find.text('Comedy'));
    await tap(tester, find.text('Censor beep'));
    expect(controller.selected!.soundId, SoundSource.censorId);
    expect(controller.selected!.duck, 1);
    expect(find.text('End in sound'), findsNothing);
    await enterTime(tester, 1, '6.25');
    expect(controller.selected!.end, const Duration(milliseconds: 6250));
    expect(tester.widget<Waveform>(find.byType(Waveform)).end, 1);
    await tap(tester, find.byType(Slider).last);
    expect(controller.selected!.duck, .5);
    await tap(tester, find.byTooltip('Reset mix'));
    expect(controller.selected!.duck, 1);
    expect(controller.selected!.end, const Duration(milliseconds: 6250));
    await controller.flush();
  });

  testWidgets('the sound palette opens the mix after adding a sound', (
    tester,
  ) async {
    await load(tester, mode: LayerToolMode.insert, width: 620, height: 360);
    expect(
      find.byTooltip('Import MP3 or WAV, up to 15 seconds and 16 MiB'),
      findsOneWidget,
    );
    expect(find.text('1 s'), findsWidgets);
    expect(find.text('Add sound'), findsNothing);
    expect(find.text('Fun Presets'), findsNothing);
    await tap(tester, find.text('Big boom'));
    expect(find.byTooltip('Sound category'), findsNothing);
    expect(find.text('Mute sound'), findsOneWidget);
    await tap(tester, find.byType(Slider).last);
    expect(controller.selected!.duck, .5);
    await controller.flush();
  });

  testWidgets('a recording without audio offers no way to lower it', (
    tester,
  ) async {
    const hint = 'Reduce the original audio while this sound plays.';
    for (final hasAudio in [true, false]) {
      await load(tester, mode: LayerToolMode.insert, hasAudio: hasAudio);
      await tap(tester, find.text('Big boom'));
      final shown = hasAudio ? findsOneWidget : findsNothing;
      expect(find.text('Lower original audio'), shown);
      expect(find.text(hint), shown);
      expect(find.text('Mute sound'), findsOneWidget);
      await controller.flush();
    }
  });

  testWidgets(
    'audition ignores passing pointers and stops on exit and tab change',
    (tester) async {
      await load(tester);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Big boom')));
      await tester.pump(const Duration(milliseconds: 90));
      await mouse.moveTo(tester.getCenter(find.text('Bass drop')));
      await tester.pump(const Duration(milliseconds: 185));
      expect(auditions, ['bass']);
      await mouse.moveTo(Offset.zero);
      await tester.pump();
      expect(auditions, ['bass', null]);
      await mouse.moveTo(tester.getCenter(find.text('Big boom')));
      await tester.pump(const Duration(milliseconds: 185));
      expect(auditions.last, 'boom');
      await tap(tester, find.text('Fun Presets'));
      expect(auditions.last, isNull);
      await mouse.removePointer();
      expect(controller.layers, isEmpty);
    },
  );

  testWidgets(
    'categories, imports and search work without triggering playback',
    (tester) async {
      await load(tester);
      await tap(tester, find.byTooltip('Sound category'));
      await tap(tester, find.text('Game'));
      expect(find.text('Coin'), findsOneWidget);
      expect(find.text('Big boom'), findsNothing);
      await tap(tester, find.byTooltip('Sound category'));
      await tap(tester, find.text('Imported'));
      await tap(tester, find.text('Import'));
      expect(imports, 1);
      await tap(tester, find.byTooltip('Find a sound'));
      await tester.enterText(find.byType(PunkTextField), 'big ');
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(playback, 0);
      await tap(tester, find.text('Big boom'));
      expect(controller.selected!.soundId, 'boom');
      expect(findPunkGlyph(PunkGlyph.layerUp), findsNothing);
      await controller.flush();
    },
  );

  testWidgets('removing an imported sound does not insert it', (tester) async {
    sources['custom'] = SoundSource(
      id: 'custom',
      label: 'Bell',
      category: 'Imported',
      imported: true,
      samples: Int16List(9600),
    );
    addTearDown(() => sources.remove('custom'));
    await load(tester);
    await tap(tester, find.byTooltip('Sound category'));
    await tap(tester, find.text('Imported'));
    expect(
      find.text('1 of 128 sounds · 00:00.100 of 5:00 used'),
      findsOneWidget,
    );
    await tap(tester, find.byTooltip('Remove from library · Bell'));
    expect(deleted, ['custom']);
    expect(controller.layers, isEmpty);
  });

  testWidgets(
    'muted preview explains silent tiles but still allows insertion',
    (tester) async {
      await load(tester, muted: true);
      expect(find.textContaining('Preview muted'), findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.text('Big boom')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(auditions, isEmpty);
      await mouse.removePointer();
      await tap(tester, find.text('Big boom'));
      expect(controller.layers.single.soundId, 'boom');
      await controller.flush();
    },
  );

  testWidgets('category menus cancel auditions including pending hover', (
    tester,
  ) async {
    await load(tester);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(tester.getCenter(find.text('Big boom')));
    await tester.pump(const Duration(milliseconds: 185));
    await tap(tester, find.byTooltip('Sound category'));
    expect(auditions, ['boom', null]);
    await tap(tester, find.text('Game'));
    await mouse.moveTo(tester.getCenter(find.text('Coin')));
    await tester.pump(const Duration(milliseconds: 50));
    await mouse.removePointer();
    await tester.pump(const Duration(milliseconds: 200));
    expect(auditions, ['boom', null]);
  });

  testWidgets('source timecodes anchor the sound and crop overlapping fades', (
    tester,
  ) async {
    await load(tester);
    await tap(tester, find.text('Big boom'));
    await tap(tester, find.byType(Slider).at(1));
    await enterTime(tester, 2, '0.25');
    await enterTime(tester, 3, '0.555');
    final sound = controller.selected!;
    expect(sound.soundOffset, const Duration(milliseconds: 250));
    expect(sound.start, const Duration(seconds: 1));
    expect(sound.end, const Duration(milliseconds: 1305));
    expect(sound.fadeIn, const Duration(milliseconds: 305));
    expect(sound.validSound, isTrue);
    await controller.flush();
  });

  testWidgets('preset buttons announce each kind of layer once', (
    tester,
  ) async {
    await load(tester, preset: true);
    final button = find.bySemanticsLabel(RegExp('Add preset · Critical Hit'));
    final label = tester.getSemantics(button).label;
    expect(
      label.split(' · ').last.split(', '),
      unorderedEquals(['Effects', 'Stickers', 'Text', 'Sound FX']),
    );
    await controller.flush();
  });

  testWidgets(
    'a preset opens group timing and member editing without a picker',
    (tester) async {
      await load(
        tester,
        mode: LayerToolMode.insert,
        preset: true,
        width: 640,
        height: 360,
      );
      await tap(tester, find.text('Bruh'));
      expect(find.text('Critical Hit'), findsNothing);
      expect(find.byTooltip('Fun Presets'), findsNothing);
      await enterTime(tester, 0, '1.5');
      expect(controller.groupBounds?.start, const Duration(milliseconds: 1500));
      await tap(tester, find.text('Preview group'));
      expect(previews, 1);
      await tap(tester, findPunkGlyph(PunkGlyph.chevronRight).first);
      expect(selected.single, controller.selectedGroup.first);
      await controller.flush();
    },
  );

  testWidgets(
    'switching groups while editing a start time never moves the new group',
    (tester) async {
      await load(tester, preset: true);
      await tap(tester, find.text('Bruh'));
      final first = controller.selected!.id;
      await tap(tester, find.text('Critical Hit'));
      await tester.enterText(find.byType(TextField).first, '3');
      controller.select(first);
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(controller.groupBounds?.start, Duration.zero);
      await controller.flush();
    },
  );

  testWidgets(
    'moving a preset preserves offsets and the picker keeps it editable',
    (tester) async {
      await load(tester, preset: true);
      await tap(tester, find.text('Bruh'));
      final original = controller.selectedGroup;
      await enterTime(tester, 0, '2.175');
      final delta = const Duration(milliseconds: 2175);
      expect(
        controller.selectedGroup.map((l) => l.start),
        original.map((l) => l.start + delta),
      );
      expect(seeks.last, delta);
      controller.select(null);
      await tester.pumpAndSettle();
      expect(find.text('Groups in this clip'), findsOneWidget);
      await tap(tester, find.text('Critical Hit'));
      await tap(tester, find.byTooltip('Select a group'));
      await tap(tester, find.text('Bruh · 00:02.175'));
      expect(controller.groupBounds?.start, delta);
      expect(find.text('Preview group'), findsOneWidget);
      expect(selected, isEmpty);
      await controller.flush();
    },
  );

  testWidgets('group times count from the start of the cut', (tester) async {
    await load(tester, preset: true);
    await tap(tester, find.text('Bruh'));
    final original = controller.selectedGroup;
    controller.setFraming(
      start: const Duration(seconds: 1),
      end: controller.duration,
      crop: null,
    );
    await tester.pumpAndSettle();
    final start = tester.widget<TextField>(
      find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == 'Group start',
      ),
    );
    expect(start.controller!.text, '-00:01.000');
    await enterTime(tester, 0, '2.175');
    const delta = Duration(milliseconds: 3175);
    expect(
      controller.selectedGroup.map((l) => l.start),
      original.map((l) => l.start + delta),
    );
    controller.select(null);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Critical Hit'));
    await tap(tester, find.byTooltip('Select a group'));
    expect(find.text('Bruh · 00:02.175'), findsOneWidget);
    await controller.flush();
  });

  testWidgets('same-name groups sharing a timestamp remain selectable', (
    tester,
  ) async {
    await load(tester, preset: true);
    expect(findPunkGlyph(PunkGlyph.savedPreset), findsOneWidget);
    final tile = find.byKey(const ValueKey('bruh'));
    await tap(tester, tile);
    final first = controller.selected!.groupId;
    await tap(tester, tile);
    final second = controller.selected!.groupId;
    expect(second, isNot(first));
    controller.select(null);
    await tester.pumpAndSettle();
    await tap(tester, find.byTooltip('Select a group'));
    expect(find.text('Bruh · 00:00.000'), findsOneWidget);
    await tap(tester, find.text('Bruh · 00:00.000 (2)'));
    expect(controller.selected!.groupId, second);
    expect(findPunkGlyph(PunkGlyph.ungroup), findsOneWidget);
    await controller.flush();
  });

  testWidgets(
    'the live cursor follows source trims and clears at the exclusive end',
    (tester) async {
      final clock = StreamController<Duration>.broadcast(sync: true);
      addTearDown(clock.close);
      await load(tester, positions: clock.stream);
      await tap(tester, find.text('Big boom'));
      controller.update(
        controller.selected!.trimTo(
          const Duration(milliseconds: 1100),
          const Duration(milliseconds: 1750),
        ),
      );
      await tester.pump();
      final waveform = find.byWidgetPredicate((w) => w is Waveform && w.trim);
      clock.add(const Duration(milliseconds: 1250));
      await tester.pump();
      expect(tester.widget<Waveform>(waveform).position, .25);
      clock.add(const Duration(milliseconds: 1750));
      await tester.pump();
      expect(tester.widget<Waveform>(waveform).position, isNull);
      await controller.flush();
    },
  );

  testWidgets(
    'a sound inside Pause uses the edited clock for trimming and seeking',
    (tester) async {
      await load(tester, playhead: const Duration(milliseconds: 13250));
      const at = Duration(seconds: 11);
      controller.addTime(
        timing: const TimeEdit(
          kind: TimeKind.pause,
          hold: Duration(seconds: 4),
        ),
        start: at,
        end: at + const Duration(microseconds: 1),
      );
      controller.addSound(
        id: 'boom',
        label: 'Big boom',
        start: const Duration(seconds: 13),
        end: const Duration(seconds: 14),
        duration: const Duration(seconds: 1),
        outputTime: true,
      );
      await tester.pumpAndSettle();
      await enterTime(tester, 3, '0.75');
      expect(controller.selected!.end, const Duration(milliseconds: 13750));
      final waveform = find.byWidgetPredicate((w) => w is Waveform && w.trim);
      expect(tester.widget<Waveform>(waveform).position, .25);
      expect(seeks.single, const Duration(seconds: 13));
      await controller.flush();
    },
  );

  testWidgets('the waveform cursor matches source trim and move regions', (
    tester,
  ) async {
    await load(tester);
    await tap(tester, find.text('Big boom'));
    await enterTime(tester, 2, '0.25');
    await enterTime(tester, 3, '0.75');
    final wave = find.byWidgetPredicate((w) => w is Waveform && w.trim);
    final box = tester.getRect(wave);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    for (final fraction in [.1, .25, .5, .75, .9]) {
      await mouse.moveTo(box.centerLeft + Offset(box.width * fraction, 0));
      await tester.pump();
      expect(
        tester.binding.mouseTracker.debugDeviceActiveCursor(1),
        fraction == .5
            ? SystemMouseCursors.move
            : SystemMouseCursors.resizeLeftRight,
        reason: 'Cursor at $fraction',
      );
    }
    await tester.dragFrom(box.center, Offset(box.width / 8, 0));
    await tester.pumpAndSettle();
    final layer = controller.selected!;
    expect(layer.end - layer.start, const Duration(milliseconds: 500));
    expect(layer.soundOffset.inMilliseconds, closeTo(375, 1));
    await controller.flush();
  });

  for (final waveform in [true, false]) {
    final control = waveform ? 'waveform' : 'volume';
    testWidgets('a cancelled $control drag stays cancelled until release', (
      tester,
    ) async {
      await load(tester);
      await tap(tester, find.text('Big boom'));
      await controller.flush();
      final original = controller.selected!;
      final start = waveform
          ? tester.getTopLeft(find.byType(Waveform).first) + const Offset(2, 18)
          : tester.getCenter(find.byType(Slider).first);
      final drag = await tester.startGesture(start);
      await drag.moveBy(const Offset(60, 0));
      await tester.pump();
      expect(controller.selected, isNot(original));
      controller.cancelGesture();
      await tester.pump();
      await drag.moveBy(const Offset(24, 0));
      await drag.up();
      await tester.pump();
      expect(controller.selected, original);
      expect(controller.dirty, isFalse);
      expect(seeks, isEmpty);
    });
  }

  testWidgets('source trims and mix changes are independent and undoable', (
    tester,
  ) async {
    await load(tester);
    await tap(tester, find.text('Big boom'));
    final original = controller.selected!;
    final wave = find.byType(Waveform).first;
    final left = tester.getTopLeft(wave) + const Offset(2, 18);
    final width = tester.getSize(wave).width;
    await tester.dragFrom(left, Offset(width * .25, 0));
    await tester.pumpAndSettle();
    final cut = controller.selected!;
    expect(cut.soundOffset.inMilliseconds, closeTo(250, 5));
    expect(cut.start, original.start);
    expect(cut.end, original.end - cut.soundOffset);
    await tap(tester, findPunkGlyph(PunkGlyph.undo));
    expect(controller.selected, original);
    await tap(tester, findPunkGlyph(PunkGlyph.redo));
    await tester.dragFrom(tester.getCenter(wave), Offset(-width * .1, 0));
    await tester.pumpAndSettle();
    expect(controller.selected!.soundOffset.inMilliseconds, closeTo(150, 6));
    expect(controller.selected!.end, cut.end);
    final volume = find.byType(Slider).first;
    await tester.tapAt(tester.getCenter(volume) + const Offset(32, 0));
    await tester.pumpAndSettle();
    expect(controller.selected!.gain, greaterThan(1));
    await tap(tester, find.byType(Slider).at(1));
    await tap(tester, find.byType(Slider).at(2));
    await tap(tester, find.byType(Slider).last);
    expect(controller.selected!.fadeIn.inMilliseconds, closeTo(375, 5));
    expect(controller.selected!.fadeOut.inMilliseconds, closeTo(375, 5));
    expect(controller.selected!.duck, .5);
    await tap(tester, find.text('Mute sound'));
    expect(controller.selected!.muted, isFalse);
    await tap(
      tester,
      find.descendant(
        of: find.byType(PunkSwitch),
        matching: find.byType(InkWell),
      ),
    );
    expect(controller.selected!.muted, isTrue);
    await tap(tester, find.byTooltip('Reset mix'));
    expect(controller.selected!.gain, 1);
    expect(controller.selected!.muted, isFalse);
    expect(controller.selected!.fadeIn, Duration.zero);
    expect(controller.selected!.end, cut.end);
    await tap(tester, find.text('Preview sound'));
    expect(previews, 1);
    await controller.flush();
  });

  testWidgets(
    'presets expose grouped children, preview, ungroup, removal and undo',
    (tester) async {
      await load(tester, preset: true);
      await tap(tester, find.text('Bruh'));
      expect(controller.selectedGroup.length, 4);
      await tap(tester, find.text('Bass drop'));
      expect(selected.single.soundId, 'bass');
      await tap(tester, find.text('Preview group'));
      expect(previews, 1);
      await tap(tester, find.text('Ungroup'));
      expect(controller.layers.every((l) => l.groupId == null), isTrue);
      await tap(tester, findPunkGlyph(PunkGlyph.undo));
      await tap(tester, find.byTooltip('Remove group'));
      expect(find.widgetWithText(PunkDialogItem, 'Bruh'), findsOneWidget);
      expect(find.textContaining('4 layers from the timeline'), findsOneWidget);
      expect(controller.selectedGroup, hasLength(4));
      await tap(tester, find.text('Remove all layers'));
      expect(controller.layers, isEmpty);
      await tap(tester, findPunkGlyph(PunkGlyph.undo));
      expect(controller.selectedGroup.length, 4);
      await controller.flush();
    },
  );

  testWidgets(
    'Time tab shows source and edited lengths and opens the timing layer',
    (tester) async {
      await load(tester, preset: true, width: 240, height: 430, scale: 1.5);
      expect(find.text('Directed by...'), findsNothing);
      await tap(tester, find.text('Time'));
      expect(find.text('Bruh'), findsNothing);
      final card = find.byKey(const ValueKey('directed-by'));
      for (final length in ['2.45 s', '3.1 s']) {
        expect(
          find.descendant(of: card, matching: find.text(length)),
          findsOneWidget,
        );
      }
      await tap(tester, find.text('Directed by...'));
      expect(find.textContaining('Gameplay length'), findsOneWidget);
      expect(find.textContaining('Video length'), findsOneWidget);
      await tap(tester, find.text('Freeze & Skip'));
      expect(
        selected.single,
        controller.selectedGroup.singleWhere((l) => l.isTime),
      );
      await controller.flush();
    },
  );

  testWidgets(
    'custom preset checks only its controls and deletion never inserts',
    (tester) async {
      await load(tester, preset: true);
      controller.add(
        start: Duration.zero,
        end: const Duration(seconds: 3),
        text: 'First',
      );
      controller.add(
        start: Duration.zero,
        end: const Duration(seconds: 3),
        text: 'Second',
      );
      await tester.pumpAndSettle();
      await tap(tester, find.text('Create preset'));
      await tap(tester, find.textContaining('First'));
      // Only the selected layer starts ticked, and its label stays passive.
      expect(
        tester.widget<PunkCheckbox>(find.byType(PunkCheckbox).first).value,
        isFalse,
      );
      expect(
        tester.widget<PunkCheckbox>(find.byType(PunkCheckbox).last).value,
        isTrue,
      );
      for (final box in [
        find.byType(PunkCheckbox).first,
        find.byType(PunkCheckbox).last,
      ]) {
        await tap(
          tester,
          find.descendant(of: box, matching: find.byType(InkWell)),
        );
      }
      await tester.enterText(find.byType(PunkTextField), 'My preset');
      await tester.pumpAndSettle();
      await tap(tester, find.text('Save preset'));
      expect(saved.single.text, 'First');
      expect(find.text('My preset'), findsOneWidget);
      await tap(tester, find.byTooltip('Delete saved preset'));
      expect(deleted, ['custom']);
      expect(controller.layers.length, 2);
      await controller.flush();
    },
  );

  testWidgets('a new preset starts with the checked layers', (tester) async {
    await load(tester, preset: true);
    for (final text in ['First', 'Second', 'Third']) {
      controller.add(
        start: Duration.zero,
        end: const Duration(seconds: 3),
        text: text,
      );
    }
    final [first, _, third] = controller.layers;
    controller.toggleChecked(first.id);
    controller.toggleChecked(third.id);
    await tester.pumpAndSettle();
    await tap(tester, find.text('Create preset'));
    expect(find.text('Choose layers · 2/3'), findsOneWidget);
    expect(
      [
        for (final box in tester.widgetList<PunkCheckbox>(
          find.byType(PunkCheckbox),
        ))
          box.value,
      ],
      [true, false, true],
    );
    await controller.flush();
  });

  testWidgets('Save as preset opens the preset editor directly', (
    tester,
  ) async {
    var composed = 0;
    await load(
      tester,
      preset: true,
      compose: true,
      onComposed: () => composed++,
    );
    expect(find.text('Save preset'), findsOneWidget);
    expect(find.text('Choose layers · 0/0'), findsOneWidget);
    expect(composed, 1);
    await controller.flush();
  });

  testWidgets('narrow drawers scroll with enlarged labels and short sounds', (
    tester,
  ) async {
    await load(
      tester,
      width: 240,
      height: 430,
      scale: 1.5,
      playhead: const Duration(milliseconds: 11960),
    );
    await tap(tester, find.text('Big boom'));
    expect(controller.selected!.end, const Duration(seconds: 12));
    await tap(tester, find.text('Preview sound'));
    await tap(tester, find.text('Fun Presets'));
    await tap(tester, find.text('Critical Hit'));
    await tap(tester, find.text('Create preset'));
    expect(find.byType(PunkCheckbox), findsWidgets);
    await controller.flush();
  });
}
