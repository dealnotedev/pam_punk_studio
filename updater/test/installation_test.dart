import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio_updater/core/installation.dart';
import 'package:pam_punk_studio_updater/core/update_failure.dart';
import 'package:pam_punk_studio_updater/core/update_package.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory sandbox;
  late Directory root;
  late Installation install;

  final before = {
    studioExecutable: 'previous executable',
    'unused.dll': 'removed library',
    'old-layout/contents.txt': 'removed folder',
    'data/removed.asset': 'removed asset',
    'data/retained.asset': 'previous asset',
    'Updater/pam_punk_studio_updater.exe': 'updater',
    'highlights-thumbnails/clip.jpg': 'cover cache',
  };
  final payload = {
    studioExecutable: 'new executable',
    'data/retained.asset': 'updated asset',
    'new runtime/extra/libraries/new name.dat': 'added without a manifest',
    'UPDATER/pam_punk_studio_updater.exe': 'archive updater',
    'HIGHLIGHTS-THUMBNAILS/clip.jpg': 'archive cover',
  };

  File fileIn(String directory, String path) =>
      File(p.joinAll([directory, ...path.split('/')]));
  void writeArchive(Map<String, String> entries) {
    final archive = Archive()
      ..addFile(ArchiveFile.directory('data/new-empty-directory/'));
    for (final entry in entries.entries) {
      archive.addFile(ArchiveFile.string(entry.key, entry.value));
    }
    File(install.archive).writeAsBytesSync(ZipEncoder().encode(archive));
  }

  Set<String> filesIn(Directory directory) => directory
      .listSync(recursive: true, followLinks: false)
      .whereType<File>()
      .map(
        (file) =>
            p.split(p.relative(file.path, from: directory.path)).join('/'),
      )
      .toSet();

  void expectOriginalFiles() {
    expect(install.needsRecovery, isFalse);
    install.cleanWork();
    expect(filesIn(root), before.keys.toSet());
    for (final entry in before.entries) {
      expect(fileIn(root.path, entry.key).readAsStringSync(), entry.value);
    }
  }

  setUp(() {
    sandbox = Directory.systemTemp.createTempSync('pam-punk-update-test-');
    root = Directory(p.join(sandbox.path, 'Pam Punk Studio'))..createSync();
    for (final entry in before.entries) {
      fileIn(root.path, entry.key)
        ..createSync(recursive: true)
        ..writeAsStringSync(entry.value);
    }
    install = Installation(root.path)..prepare();
  });

  tearDown(() => sandbox.deleteSync(recursive: true));

  test('installs the ZIP tree and removes all stale app content', () {
    writeArchive(payload);
    final roots = extractPackage(install.archive, install.stage);
    install.apply(roots);
    install.cleanWork();

    expect(filesIn(root), {
      studioExecutable,
      'data/retained.asset',
      'new runtime/extra/libraries/new name.dat',
      'Updater/pam_punk_studio_updater.exe',
      'highlights-thumbnails/clip.jpg',
    });
    expect(
      Directory(p.join(root.path, 'data', 'new-empty-directory')).existsSync(),
      isTrue,
    );
    for (final path in filesIn(root)) {
      expect(
        fileIn(root.path, path).readAsStringSync(),
        payload[path] ?? before[path],
      );
    }
    expect(Directory(install.work).existsSync(), isFalse);
  });

  test('only installs roots from the verified ZIP if staging changes', () {
    writeArchive(payload);
    final roots = extractPackage(install.archive, install.stage);
    // Simulate files appearing between extraction and closing Studio.
    fileIn(install.stage, 'updater/unexpected.exe')
      ..createSync(recursive: true)
      ..writeAsStringSync('unrelated');
    fileIn(install.stage, 'unexpected.dll').writeAsStringSync('unrelated');

    install.apply(roots);
    install.cleanWork();

    expect(
      fileIn(root.path, studioExecutable).readAsStringSync(),
      'new executable',
    );
    expect(fileIn(root.path, 'unexpected.dll').existsSync(), isFalse);
    expect(fileIn(root.path, 'updater/unexpected.exe').existsSync(), isFalse);
    expect(
      fileIn(
        root.path,
        'Updater/pam_punk_studio_updater.exe',
      ).readAsStringSync(),
      'updater',
    );
  });

  test('a missing staged root aborts before moving any installed files', () {
    writeArchive(payload);
    final roots = extractPackage(install.archive, install.stage);
    Directory(p.join(install.stage, 'data')).deleteSync(recursive: true);
    Directory(p.join(install.stage, 'unrelated')).createSync();

    expect(
      () => install.apply(roots),
      throwsA(
        isA<UpdateFailure>().having(
          (error) => error.issue,
          'issue',
          UpdateIssue.invalidPackage,
        ),
      ),
    );
    expectOriginalFiles();
  });

  test('leaves a local name that cannot be safely moved in place', () {
    final local = fileIn(root.path, 'COM0.txt')..writeAsStringSync('local');
    writeArchive(payload);
    final roots = extractPackage(install.archive, install.stage);
    install.apply(roots);
    install.cleanWork();

    expect(local.readAsStringSync(), 'local');
    expect(
      fileIn(root.path, studioExecutable).readAsStringSync(),
      'new executable',
    );
  });

  test('still rejects a reserved name supplied by the ZIP', () {
    writeArchive({...payload, 'COM0.txt': 'invalid'});
    expect(
      () => extractPackage(install.archive, install.stage),
      throwsA(
        isA<UpdateFailure>().having(
          (error) => error.issue,
          'issue',
          UpdateIssue.unsafePath,
        ),
      ),
    );
    expect(Directory(install.stage).listSync(), isEmpty);
  });

  test('restores the complete previous install after a partial install', () {
    writeArchive(payload);
    final roots = extractPackage(install.archive, install.stage);
    fileIn(install.stage, 'unexpected.dll').writeAsStringSync('unrelated');
    expect(
      () => install.apply(
        roots,
        afterInstall: (name) {
          if (name == studioExecutable) throw StateError('Interrupted install');
        },
      ),
      throwsStateError,
    );
    expectOriginalFiles();
  });

  test('rejects paths that leave the staging tree before writing files', () {
    writeArchive({...payload, 'folder/../../outside.txt': 'invalid'});
    expect(
      () => extractPackage(install.archive, install.stage),
      throwsA(
        isA<UpdateFailure>().having(
          (error) => error.issue,
          'issue',
          UpdateIssue.unsafePath,
        ),
      ),
    );
    expect(Directory(install.stage).listSync(), isEmpty);
    expect(
      fileIn(root.path, studioExecutable).readAsStringSync(),
      before[studioExecutable],
    );
  });
}
