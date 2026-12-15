import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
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
  final copies = <String, CaptionProject>{};
  bool writable = false;
  bool copiesWritable = true;
  Exception? readError;
  ClipFileKey? archived;

  @override
  Future<void> startFresh(ClipFileKey key, {VideoInfo? video}) async {
    archived = key;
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
    if (!writable) throw const FileSystemException('No space left');
    saved[key] = project;
  }

  @override
  Future<File> saveCopy(
    ClipFileKey key,
    CaptionProject project,
    Directory directory,
  ) async {
    if (!copiesWritable) throw const FileSystemException('Access denied');
    final file = File('${directory.path}/${key.pathKey}.json');
    copies[file.path] = project;
    return file;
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
    await tester.tap(find.text(cancel));
    await tester.pumpAndSettle();

    expect(await exit, isFalse);
    expect(controller.dirty, isTrue);
    expect(controller.layers.single.text, _first.path);
  });

  testWidgets('save copies includes unsaved work from previous recordings', (
    tester,
  ) async {
    start();
    await edit(_first);
    await edit(_second);
    final context = await _editor(tester);
    final exit = saveProjectsBeforeExit(
      context,
      controller,
      chooseDirectory: () async => 'rescue',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save copies and exit'));
    await tester.pumpAndSettle();

    expect(await exit, isTrue);
    expect(
      store.copies['rescue/first.mp4.json']!.layers.single.text,
      _first.path,
    );
    expect(
      store.copies['rescue/second.mp4.json']!.layers.single.text,
      _second.path,
    );
    expect(store.saved, isEmpty);
    expect(controller.dirty, isTrue);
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

  testWidgets('a failed recovery copy returns to the unsaved edits prompt', (
    tester,
  ) async {
    start();
    store.copiesWritable = false;
    await edit(_first);
    final context = await _editor(tester);
    final cancel = MaterialLocalizations.of(context).cancelButtonLabel;
    final exit = saveProjectsBeforeExit(
      context,
      controller,
      chooseDirectory: () async => 'unavailable',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save copies and exit'));
    await tester.pumpAndSettle();

    expect(find.text('Some edits are still unsaved'), findsOneWidget);
    expect(store.copies, isEmpty);
    await tester.tap(find.text(cancel));
    await tester.pumpAndSettle();
    expect(await exit, isFalse);
    expect(controller.dirty, isTrue);
  });

  testWidgets('cancelling the recovery folder picker also cancels closing', (
    tester,
  ) async {
    start();
    await edit(_first);
    final context = await _editor(tester);
    final exit = saveProjectsBeforeExit(
      context,
      controller,
      chooseDirectory: () async => null,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save copies and exit'));
    await tester.pumpAndSettle();

    expect(await exit, isFalse);
    expect(controller.dirty, isTrue);
    expect(controller.layers.single.text, _first.path);
  });

  testWidgets('a future format has no recovery or replacement action', (
    tester,
  ) async {
    start();
    store.readError = const NewerProjectException();
    await controller.open(_first);
    final context = await _editor(tester);
    final dialog = showProjectRecovery(context, controller, store);
    await tester.pumpAndSettle();

    expect(find.textContaining('newer version'), findsOneWidget);
    expect(find.text('Recover edits'), findsNothing);
    expect(find.text('Start fresh'), findsNothing);
    expect(find.text('Open in File Explorer'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    await dialog;

    expect(controller.loadState, ProjectLoadState.newer);
    expect(controller.ready, isFalse);
    expect(store.saved, isEmpty);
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
    final dialog = showProjectRecovery(context, controller, store);
    await tester.pumpAndSettle();

    expect(find.text('Recover edits'), findsNothing);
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
    final dialog = showProjectRecovery(context, controller, store);
    await tester.pumpAndSettle();

    expect(find.text('Recover edits'), findsOneWidget);
    await tester.tap(find.text('Start fresh'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Keep a backup'), findsOneWidget);
    await controller.open(_second);
    await tester.tap(find.text('Start fresh'));
    await tester.pumpAndSettle();
    await dialog;

    expect(controller.source, _second);
    expect(controller.loadState, ProjectLoadState.damaged);
    expect(store.archived, isNull);
    expect(store.saved, isEmpty);
  });

  testWidgets('a damaged project is replaced only after confirmation', (
    tester,
  ) async {
    start();
    store.readError = const FormatException('Invalid layer');
    await controller.open(_first);
    final context = await _editor(tester);
    final dialog = showProjectRecovery(context, controller, store);
    await tester.pumpAndSettle();

    await tester.tap(find.text('Start fresh'));
    await tester.pumpAndSettle();
    expect(store.archived, isNull);
    expect(controller.ready, isFalse);
    await tester.tap(find.text('Start fresh'));
    await tester.pumpAndSettle();
    await dialog;

    expect(store.archived?.pathKey, _first.path);
    expect(controller.loadState, ProjectLoadState.newProject);
    expect(controller.ready, isTrue);
  });
}
