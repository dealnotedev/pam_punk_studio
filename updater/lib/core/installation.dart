import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'update_failure.dart';
import 'update_package.dart';

/// Moves the existing installation aside, then installs the staged payload.
/// A flushed journal lets a later updater run undo either set of moves.
final class Installation {
  Installation(String directory) : root = p.normalize(p.absolute(directory)) {
    if (p.dirname(root) == root || !Directory(root).existsSync()) {
      throw const UpdateFileFailure(UpdateIssue.invalidInstallation);
    }
    for (
      var parent = root;
      p.dirname(parent) != parent;
      parent = p.dirname(parent)
    ) {
      if (FileSystemEntity.typeSync(parent, followLinks: false) ==
          FileSystemEntityType.link) {
        throw const UpdateFileFailure(UpdateIssue.linksUnsupported);
      }
    }
    rejectLinks(work);
    if (!needsRecovery &&
        FileSystemEntity.typeSync(
              p.join(root, studioExecutable),
              followLinks: false,
            ) !=
            FileSystemEntityType.file) {
      throw const UpdateFileFailure(UpdateIssue.invalidInstallation);
    }
  }

  final String root;
  String get work => p.join(root, updateWorkDirectory);
  String get stage => p.join(work, 'stage');
  String get archive => p.join(work, 'download.zip');
  String get _backup => p.join(work, 'backup');
  File get _journal => File(p.join(work, 'transaction.json'));
  bool get needsRecovery => _journal.existsSync();

  void prepare() {
    if (needsRecovery) {
      throw const UpdateFileFailure(UpdateIssue.recoveryRequired);
    }
    cleanWork();
    Directory(work).createSync();
  }

  void apply(Set<String> packageRoots, {void Function(String)? afterInstall}) {
    if (needsRecovery) {
      throw const UpdateFileFailure(UpdateIssue.recoveryRequired);
    }
    rejectLinks(work);
    ensureStudioExecutable(stage);

    final originals = _roots(root);
    final payload = _roots(stage, expected: packageRoots);
    for (final name in originals) {
      rejectLinks(safePath(root, name));
    }
    Directory(_backup).createSync();
    final pending = File(p.join(work, 'transaction.pending'));
    pending.writeAsStringSync(
      jsonEncode({'schema': 1, 'originals': originals, 'payload': payload}),
      flush: true,
    );
    pending.renameSync(_journal.path);

    try {
      // Move the old executable first and publish the new one last.
      for (final name in originals.reversed) {
        _move(safePath(root, name), safePath(_backup, name));
      }
      for (final name in payload) {
        _move(safePath(stage, name), safePath(root, name));
        afterInstall?.call(name);
      }
      _journal.deleteSync(); // Commit point.
    } catch (_) {
      recover();
      rethrow;
    }
  }

  void recover() {
    if (!needsRecovery) return;
    rejectLinks(work);
    if (!Directory(stage).existsSync() || !Directory(_backup).existsSync()) {
      throw const UpdateFailure(UpdateIssue.invalidJournal);
    }
    final Object? json;
    try {
      json = jsonDecode(_journal.readAsStringSync());
    } on FormatException {
      throw const UpdateFailure(UpdateIssue.invalidJournal);
    }
    if (json is! Map<String, dynamic> || json['schema'] != 1) {
      throw const UpdateFailure(UpdateIssue.invalidJournal);
    }
    final originals = _journalRoots(json['originals']);
    final payload = _journalRoots(json['payload']);

    // Move payload entries back into staging first, so a second attempt can
    // tell which entries were already recovered if recovery itself stops.
    for (final name in payload.reversed) {
      final staged = safePath(stage, name);
      final installed = safePath(root, name);
      if (!_exists(staged) && _exists(installed)) {
        _move(installed, staged);
      }
    }
    for (final name in originals) {
      final saved = safePath(_backup, name);
      if (_exists(saved)) {
        _move(saved, safePath(root, name));
      }
    }
    _journal.deleteSync();
  }

  void cleanWork() {
    if (needsRecovery || !_exists(work)) return;
    rejectLinks(work);
    Directory(work).deleteSync(recursive: true);
  }

  static List<String> _roots(String directory, {Set<String>? expected}) {
    final names = <String>[];
    final seen = <String>{};
    for (final entry in Directory(directory).listSync(followLinks: false)) {
      final name = p.basename(entry.path);
      // Never move or journal local names that cannot safely be replaced.
      if (!isReplaceableRoot(name)) continue;
      // Another process can add entries while Studio is closing. Only the
      // verified ZIP determines what gets published from staging.
      final key = name.toLowerCase();
      if (expected != null && !expected.contains(key)) continue;
      // Recovery must be able to distinguish every entry in the journal.
      if (!seen.add(key)) {
        throw UpdateFailure(
          expected == null
              ? UpdateIssue.invalidInstallation
              : UpdateIssue.invalidPackage,
        );
      }
      names.add(name);
    }
    if (expected != null &&
        (seen.length != expected.length || !seen.contains(studioExecutable))) {
      throw const UpdateFailure(UpdateIssue.invalidPackage);
    }
    return _executableLast(names);
  }

  static List<String> _journalRoots(Object? value) {
    if (value is! List || value.any((name) => name is! String)) {
      throw const UpdateFailure(UpdateIssue.invalidJournal);
    }
    final names = value.cast<String>();
    if (names.any((name) => !isReplaceableRoot(name)) ||
        names.map((name) => name.toLowerCase()).toSet().length !=
            names.length) {
      throw const UpdateFailure(UpdateIssue.invalidJournal);
    }
    return _executableLast(names);
  }

  static List<String> _executableLast(List<String> names) => [
    for (final name in names)
      if (name.toLowerCase() != studioExecutable) name,
    for (final name in names)
      if (name.toLowerCase() == studioExecutable) name,
  ];

  static bool _exists(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false) !=
      FileSystemEntityType.notFound;

  static void _move(String source, String destination) {
    // Even a short-name alias must not overwrite a preserved folder.
    if (_exists(destination)) {
      throw FileSystemException(
        'Update destination already exists',
        destination,
      );
    }
    switch (FileSystemEntity.typeSync(source, followLinks: false)) {
      case FileSystemEntityType.directory:
        Directory(source).renameSync(destination);
      case FileSystemEntityType.file:
        File(source).renameSync(destination);
      default:
        throw FileSystemException('Update source is unavailable', source);
    }
  }
}
