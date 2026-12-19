import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/buttons.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/editor/project_dialogs.dart';
import 'package:pam_punk_studio/src/editor/text/caption_controller.dart';
import 'package:pam_punk_studio/src/editor/text/caption_store.dart';
import 'package:pam_punk_studio/src/media/video_engine.dart';

const _first = VideoInfo(
  path: 'first.mp4',
  duration: Duration(seconds: 10),
  hasAudio: true,
);
const _second = VideoInfo(
  path: 'second.mp4',
  duration: Duration(seconds: 20),
  hasAudio: false,
);

class _Store extends CaptionStore {
  final saved = <ClipFileKey, CaptionProject>{};
  final conflicts = <String>{};
  bool writable = false;
  Exception? readError;
  ClipFileKey? deleted;

  @override
  Future<void> startFresh(ClipFileKey key, {required VideoInfo video}) async {
    deleted = key;
    readError = null;
    saved.remove(key);
  }

  @override
  Future<ClipFileKey> identify(VideoInfo video) async =>
      (pathKey: video.path, sizeBytes: 100, modifiedAtUs: 0);

  @override
  Future<CaptionProject?> readProject(ClipFileKey key) async {
    if (readError case final failure?) throw failure;
    return saved[key];
  }

  @override
  Future<void> writeProject(ClipFileKey key, CaptionProject project) async {
    if (conflicts.contains(key.pathKey)) throw const ProjectConflictException();
    if (!writable) throw const FileSystemException('No space left');
    saved[key] = project;
  }
}

Future<BuildContext> _editor(WidgetTester tester) async {
  await tester.pumpWidget(
    MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...GlobalMaterialLocalizations.delegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      theme: Themes.dark,
      home: const Scaffold(),
    ),
  );
  return tester.element(find.byType(Scaffold));
}

void main() {
  late _Store store;
  late CaptionController controller;

  void start() {
    store = _Store();
    controller = CaptionController(store: store);
    addTearDown(controller.dispose);
  }

  Future<void> edit(VideoInfo video) async {
    await controller.open(video);
    controller.add(start: Duration.zero, end: video.duration, text: video.path);
  }

  testWidgets('cancel keeps an unsaved edit open after a failed write', (
    tester,
  ) async {
    start();
    await edit(_first);
    final context = await _editor(tester);
    final cancel = MaterialLocalizations.of(context).cancelButtonLabel;
    final exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();

    expect(find.text('Some edits are still unsaved'), findsOneWidget);
    expect(find.text('Discard conflicting edits'), findsNothing);
    await tester.tap(find.text(cancel));
    await tester.pumpAndSettle();

    expect(await exit, isFalse);
    expect(controller.dirty, isTrue);
    expect(controller.layers.single.text, _first.path);
  });

  testWidgets('closing asks before it drops changes that could not be saved', (
    tester,
  ) async {
    start();
    store.writable = true;
    await edit(_first);
    await controller.flush();
    // Nothing in the editor types this much, so it stands in for a bug.
    // The reader would refuse it, so it is never saved.
    controller.add(
      start: Duration.zero,
      end: const Duration(seconds: 1),
      text: 'x' * 1000,
    );
    await controller.flush();
    expect(controller.unreadableChanges, isTrue);
    expect(controller.dirty, isFalse);
    final context = await _editor(tester);
    final cancel = MaterialLocalizations.of(context).cancelButtonLabel;
    var exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();
    expect(find.text('Your latest changes are not saved'), findsOneWidget);
    await tester.tap(find.text(cancel));
    await tester.pumpAndSettle();
    expect(await exit, isFalse);
    expect(controller.layers, hasLength(2));

    exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leave without them'));
    await tester.pumpAndSettle();
    expect(await exit, isTrue);
    expect(store.saved.values.single.layers.single.text, _first.path);

    // Undo goes back to a version that saves, so closing needs no question.
    controller.undo();
    expect(controller.unreadableChanges, isFalse);
    exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();
    expect(find.text('Your latest changes are not saved'), findsNothing);
    expect(await exit, isTrue);
  });

  testWidgets('retry saves pending edits from every recording to the catalog', (
    tester,
  ) async {
    start();
    await edit(_first);
    await edit(_second);
    final context = await _editor(tester);
    final exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();

    expect(find.byType(CustomButton), findsNWidgets(2));
    expect(
      tester
          .widget<CustomButton>(find.widgetWithText(CustomButton, 'Retry'))
          .style,
      CustomButtonStyle.primary,
    );
    expect(
      find.text(MaterialLocalizations.of(context).cancelButtonLabel),
      findsOneWidget,
    );
    store.writable = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(await exit, isTrue);
    expect(controller.dirty, isFalse);
    expect(
      store.saved.values.map((project) => project.layers.single.text),
      unorderedEquals([_first.path, _second.path]),
    );
  });

  testWidgets('retry permits closing only when saving succeeds', (
    tester,
  ) async {
    start();
    await edit(_first);
    final context = await _editor(tester);
    final exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Some edits are still unsaved'), findsOneWidget);
    expect(controller.dirty, isTrue);

    store.writable = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(await exit, isTrue);
    expect(controller.dirty, isFalse);
    expect(store.saved.values.single.layers.single.text, _first.path);
  });

  testWidgets(
    'stacked actions keep cancellation available for a long conflict warning',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(480, 378);
      tester.platformDispatcher.textScaleFactorTestValue = 1.25;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      start();
      store.conflicts.addAll([_first.path, _second.path]);
      await edit(_first);
      await edit(_second);
      final context = await _editor(tester);
      final exit = saveProjectsBeforeExit(context, controller);
      await tester.pumpAndSettle();

      expect(find.textContaining('all 2 clips'), findsOneWidget);
      expect(find.text('Retry'), findsNothing);
      final cancel = find.text(
        MaterialLocalizations.of(context).cancelButtonLabel,
      );
      final discard = find.widgetWithText(
        CustomButton,
        'Discard conflicting edits',
      );
      expect(
        tester.widget<CustomButton>(discard).style,
        CustomButtonStyle.outlined,
      );
      expect(
        tester.getRect(discard).top,
        greaterThan(tester.getRect(cancel).bottom),
      );
      expect(discard.hitTestable(), findsOneWidget);
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(await exit, isFalse);
      expect(controller.dirty, isTrue);
      expect(controller.conflictedKeys, hasLength(2));
      expect(controller.layers.single.text, _second.path);
      await controller.open(_first);
      expect(controller.layers.single.text, _first.path);
      expect(store.saved, isEmpty);
    },
  );

  testWidgets('other failed writes must be saved before discarding conflicts', (
    tester,
  ) async {
    start();
    store.conflicts.add(_first.path);
    await edit(_first);
    await edit(_second);
    final context = await _editor(tester);
    final exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();

    expect(controller.conflictedKeys, hasLength(1));
    expect(controller.dirty, isTrue);
    expect(find.text('Discard conflicting edits'), findsNothing);
    store.writable = true;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();

    expect(store.saved.values.single.layers.single.text, _second.path);
    expect(find.textContaining('One clip changed'), findsOneWidget);
    await tester.tap(find.text('Discard conflicting edits'));
    await tester.pumpAndSettle();

    expect(await exit, isTrue);
    expect(controller.dirty, isFalse);
    expect(controller.conflictedKeys, isEmpty);
    expect(store.saved.values.single.layers.single.text, _second.path);
  });

  testWidgets('discarding the only conflict keeps the saved project intact', (
    tester,
  ) async {
    start();
    store.writable = true;
    await edit(_first);
    await controller.flush();
    final saved = store.saved.values.single;
    store.conflicts.add(_first.path);
    await edit(_first);
    final context = await _editor(tester);
    final exit = saveProjectsBeforeExit(context, controller);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard conflicting edits'));
    await tester.pumpAndSettle();

    expect(await exit, isTrue);
    expect(controller.dirty, isFalse);
    expect(store.saved.values.single, same(saved));
  });

  testWidgets('a retry after a temporary error reloads the saved edit', (
    tester,
  ) async {
    start();
    store.writable = true;
    await edit(_first);
    await controller.open(null);
    store.readError = const FileSystemException('Access denied');
    await controller.open(_first);
    final context = await _editor(tester);
    final dialog = showProjectLoadError(context, controller, store);
    await tester.pumpAndSettle();

    expect(find.byType(CustomButton), findsNWidgets(2));
    expect(find.text('Start fresh'), findsNothing);
    store.readError = null;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await dialog;

    expect(controller.ready, isTrue);
    expect(controller.layers.single.text, _first.path);
  });

  testWidgets('a stale start-fresh confirmation cannot reset another clip', (
    tester,
  ) async {
    start();
    store.readError = const FormatException('Invalid layer');
    await controller.open(_first);
    final context = await _editor(tester);
    final dialog = showProjectLoadError(context, controller, store);
    await tester.pumpAndSettle();

    expect(find.byType(CustomButton), findsNWidgets(3));
    expect(
      tester
          .widget<CustomButton>(
            find.widgetWithText(CustomButton, 'Start fresh'),
          )
          .style,
      CustomButtonStyle.outlined,
    );
    await tester.tap(find.text('Start fresh'));
    await tester.pumpAndSettle();
    expect(find.textContaining('This cannot be undone'), findsOneWidget);
    await controller.open(_second);
    await tester.tap(find.text('Delete saved edits'));
    await tester.pumpAndSettle();
    await dialog;

    expect(controller.source, _second);
    expect(controller.loadState, ProjectLoadState.damaged);
    expect(store.deleted, isNull);
    expect(store.saved, isEmpty);
  });

  testWidgets('cancel keeps the damaged edit and the editor read-only', (
    tester,
  ) async {
    start();
    store.readError = const FormatException('Invalid layer');
    await controller.open(_first);
    final context = await _editor(tester);
    final dialog = showProjectLoadError(context, controller, store);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start fresh'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text(MaterialLocalizations.of(context).cancelButtonLabel),
    );
    await tester.pumpAndSettle();
    await dialog;

    expect(store.deleted, isNull);
    expect(controller.ready, isFalse);
    expect(controller.canExportWithoutLayers, isTrue);
  });

  testWidgets('a damaged project is deleted only after confirmation', (
    tester,
  ) async {
    start();
    store.readError = const FormatException('Invalid layer');
    await controller.open(_first);
    final context = await _editor(tester);
    final dialog = showProjectLoadError(context, controller, store);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start fresh'));
    await tester.pumpAndSettle();
    expect(store.deleted, isNull);
    expect(controller.ready, isFalse);
    await tester.tap(find.text('Delete saved edits'));
    await tester.pumpAndSettle();
    await dialog;

    expect(store.deleted?.pathKey, _first.path);
    expect(controller.loadState, ProjectLoadState.newProject);
    expect(controller.ready, isTrue);
  });
}
