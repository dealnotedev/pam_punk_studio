import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pam_punk_studio/l10n/app_localizations.dart';
import 'package:pam_punk_studio/src/app/ui/themes.dart';
import 'package:pam_punk_studio/src/catalog/clip_file_key.dart';
import 'package:pam_punk_studio/src/catalog/clip_rating_store.dart';
import 'package:pam_punk_studio/src/catalog/project_summary.dart';
import 'package:pam_punk_studio/src/gallery/gameplay_recording_library.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_results_dialog.dart';
import 'package:pam_punk_studio/src/gallery/missing_clip_search.dart';

MissingClipMatch _file(String folder, [String name = 'Clip.mp4']) {
  final path = absoluteClipPath('$folder/$name');
  return (path: path, key: clipFileKey(path, 42, DateTime.utc(2026, 12, 11)));
}

CatalogClip _clip(String folder) {
  final source = _file(folder);
  return (
    id: null,
    path: source.path,
    key: source.key,
    createdAtUs: null,
    rating: 5,
    tags: const [],
    recycledAt: null,
  );
}

Future<void> _open(
  WidgetTester tester, {
  required int total,
  List<MissingClipMatch> relinked = const [],
  Map<CatalogClip, List<MissingClipMatch>> choices = const {},
  required Future<RecordingFolderCoverage> Function(String) folderCoverage,
  Future<void> Function(String)? addFolder,
  Future<bool> Function(CatalogClip, MissingClipMatch)? useFile,
  Map<ClipFileKey, List<String>> tags = const {},
  Map<ClipFileKey, ProjectSummary> projects = const {},
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: Themes.light,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(),
    ),
  );
  unawaited(
    showMissingClipResults(
      tester.element(find.byType(Scaffold)),
      total: total,
      relinked: relinked,
      choices: choices,
      folderCoverage: folderCoverage,
      tags: tags,
      projects: projects,
      addFolder:
          addFolder ?? (path) async => fail('Unexpected addition of $path'),
      useFile:
          useFile ??
          (_, match) async => fail('Unexpected link to ${match.path}'),
    ),
  );
  await tester.pumpAndSettle();
  expect(find.textContaining('Find in'), findsNothing);
  expect(find.text('Done').hitTestable(), findsOneWidget);
}

Future<void> _close(WidgetTester tester) async {
  await tester.tap(find.text('Done'));
  await tester.pumpAndSettle();
  expect(find.byType(Dialog), findsNothing);
}

void main() {
  testWidgets('an unsuccessful search can be closed without another search', (
    tester,
  ) async {
    await _open(
      tester,
      total: 6,
      folderCoverage: (_) async => fail('No files were relinked'),
    );
    expect(find.text('No clips relinked'), findsOneWidget);
    expect(find.text('Add folder'), findsNothing);
    expect(find.text('Use this file'), findsNothing);
    await _close(tester);
  });

  testWidgets('offers the containing folder once and adds it only on request', (
    tester,
  ) async {
    final first = _file('Archive/Highlights');
    final folder = File(first.path).parent.path;
    final added = <String>[];
    await _open(
      tester,
      total: 6,
      relinked: [first, _file('Archive/Highlights', 'Second.mp4')],
      folderCoverage: (path) async => added.contains(path)
          ? RecordingFolderCoverage.included
          : RecordingFolderCoverage.outside,
      addFolder: (path) async => added.add(path),
    );
    expect(find.text('2 of 6 clips relinked'), findsOneWidget);
    expect(find.textContaining(folder), findsOneWidget);
    expect(added, isEmpty);
    await tester.tap(find.text('Add folder'));
    await tester.pumpAndSettle();
    expect(added, [folder]);
    expect(find.text('Add folder'), findsNothing);
    expect(find.text('2 of 6 clips relinked'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('covered and explicitly excluded folders are never suggested', (
    tester,
  ) async {
    final included = _file('Library/Game');
    final excluded = _file('Hidden/Game');
    await _open(
      tester,
      total: 2,
      relinked: [included, excluded],
      folderCoverage: (path) async => path == File(included.path).parent.path
          ? RecordingFolderCoverage.included
          : RecordingFolderCoverage.excluded,
    );
    expect(find.text('All 2 clips relinked'), findsOneWidget);
    expect(find.text('Add folder'), findsNothing);
    await _close(tester);
  });

  testWidgets('Done leaves both copies untouched and suggests neither folder', (
    tester,
  ) async {
    final copies = [_file('First'), _file('Second')];
    final linked = <MissingClipMatch>[];
    await _open(
      tester,
      total: 1,
      choices: {_clip('Old location'): copies},
      folderCoverage: (_) async => RecordingFolderCoverage.outside,
      useFile: (_, match) async {
        linked.add(match);
        return true;
      },
    );
    for (final copy in copies) {
      expect(find.textContaining(File(copy.path).parent.path), findsOneWidget);
    }
    expect(find.text('Use this file'), findsNWidgets(2));
    expect(find.text('Add folder'), findsNothing);
    await _close(tester);
    expect(linked, isEmpty);
  });

  testWidgets('a failed choice can be retried with a different copy', (
    tester,
  ) async {
    final original = _clip('Original');
    final first = _file('A Library');
    final second = _file('B Backup');
    final attempts = <(CatalogClip, MissingClipMatch)>[];
    await _open(
      tester,
      total: 1,
      choices: {
        original: [first, second],
      },
      tags: {
        first.key: ['Solo', 'Highlight', 'Win'],
      },
      projects: {
        first.key: ProjectSummary(_clip('A Library'), [
          (id: 'edit', updatedAtUs: 42, layerCount: 1),
        ]),
      },
      folderCoverage: (path) async => path == File(first.path).parent.path
          ? RecordingFolderCoverage.included
          : RecordingFolderCoverage.outside,
      useFile: (clip, match) async {
        attempts.add((clip, match));
        return match == second;
      },
    );
    expect(find.textContaining('3 tags'), findsOneWidget);
    expect(find.textContaining('1 project'), findsOneWidget);
    await tester.tap(find.text('Use this file').first);
    await tester.pumpAndSettle();
    expect(attempts, [(original, first)]);
    expect(find.text('Clip relinked'), findsNothing);
    expect(find.text('Add folder'), findsNothing);
    await tester.tap(find.text('Use this file').last);
    await tester.pumpAndSettle();
    expect(attempts, [(original, first), (original, second)]);
    expect(find.text('Clip relinked'), findsOneWidget);
    expect(find.text('Use this file'), findsNothing);
    expect(find.textContaining(File(second.path).parent.path), findsOneWidget);
    expect(find.text('Add folder'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('two missing clips cannot claim the same file', (tester) async {
    final shared = _file('Shared');
    final linked = <CatalogClip>[];
    await _open(
      tester,
      total: 2,
      choices: {
        _clip('Original A'): [shared],
        _clip('Original B'): [shared],
      },
      folderCoverage: (_) async => RecordingFolderCoverage.included,
      useFile: (clip, _) async {
        linked.add(clip);
        return true;
      },
    );
    await tester.tap(find.text('Use this file').first);
    await tester.pumpAndSettle();
    expect(linked, hasLength(1));
    expect(find.text('1 of 2 clips relinked'), findsOneWidget);
    expect(find.text('Use this file'), findsNothing);
    await _close(tester);
  });

  testWidgets(
    'a parent folder covers nested results and failures can be retried',
    (tester) async {
      final parent = _file('Archive');
      final nested = _file('Archive/Day');
      final path = File(parent.path).parent.path;
      var calls = 0;
      await _open(
        tester,
        total: 2,
        relinked: [parent, nested],
        folderCoverage: (_) async => calls == 2
            ? RecordingFolderCoverage.included
            : RecordingFolderCoverage.outside,
        addFolder: (selected) async {
          expect(selected, path);
          if (++calls == 1) throw FileSystemException('Access denied');
        },
      );
      expect(find.text('Add folder'), findsNWidgets(2));
      await tester.tap(find.text('Add folder').first);
      await tester.pumpAndSettle();
      expect(find.text('Could not add the clips folder.'), findsOneWidget);
      await tester.tap(find.text('Add folder').first);
      await tester.pumpAndSettle();
      expect(find.text('Add folder'), findsNothing);
      expect(find.text('Folder added'), findsOneWidget);
      expect(calls, 2);
      await _close(tester);
    },
  );

  testWidgets('a pending choice cannot be submitted twice or dismissed', (
    tester,
  ) async {
    final pending = Completer<bool>();
    var calls = 0;
    await _open(
      tester,
      total: 1,
      choices: {
        _clip('Original'): [_file('A'), _file('B')],
      },
      folderCoverage: (_) async => RecordingFolderCoverage.included,
      useFile: (_, _) {
        calls++;
        return pending.future;
      },
    );
    await tester.tap(find.text('Use this file').first);
    await tester.pump();
    await tester.tap(find.text('Use this file').last);
    await tester.tap(find.text('Done'));
    await tester.tapAt(const Offset(5, 5));
    await tester.pump();
    expect(find.byType(Dialog), findsOneWidget);
    expect(calls, 1);
    pending.complete(true);
    await tester.pumpAndSettle();
    expect(find.text('Clip relinked'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('the original stays visible while comparing many copies', (
    tester,
  ) async {
    final original = _clip('Original');
    final copies = List.generate(12, (index) => _file('Copy $index'));
    await _open(
      tester,
      total: 1,
      choices: {original: copies},
      folderCoverage: (_) async => RecordingFolderCoverage.included,
    );
    final name = find.text('Clip.mp4');
    final before = tester.getTopLeft(name);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -270));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(name), before);
    expect(find.bySubtype<RawScrollbar>(), findsOneWidget);
    await _close(tester);
  });

  testWidgets('long folder lists scroll between a fixed title and Done', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(360, 320);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final files = List.generate(50, (index) => _file('Folder $index'));
    await _open(
      tester,
      total: files.length,
      relinked: files,
      folderCoverage: (_) async => RecordingFolderCoverage.outside,
    );
    final title = find.text('All 50 clips relinked');
    final done = find.text('Done');
    final titlePosition = tester.getTopLeft(title);
    final donePosition = tester.getTopLeft(done);
    final scroll = tester
        .stateList<ScrollableState>(find.byType(Scrollable))
        .singleWhere((state) => state.position.maxScrollExtent > 0);
    scroll.position.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(scroll.position.pixels, greaterThan(0));
    expect(tester.getTopLeft(title), titlePosition);
    expect(tester.getTopLeft(done), donePosition);
    await _close(tester);
  });
}
