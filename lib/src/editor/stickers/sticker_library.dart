import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import '../library_failure.dart';
import 'sticker_source.dart';

part 'sticker_image.dart';

enum StickerImportFailure implements Exception {
  unsupported,
  invalidData,
  fileTooLarge,
  imageTooLarge,
  animationTooLarge,
  memoryLimit,
  missing,
}

/// The picker keeps only small first-frame previews resident. Full images
/// belong to the current recording and are shared by all its sticker layers.
class StickerLibrary extends ChangeNotifier {
  StickerLibrary({
    this.directory,
    required List<StickerSource> builtIns,
    int pixelBudget = maxLoadedPixels,
  }) : _budget = pixelBudget.clamp(0, maxLoadedPixels),
       _sources = {for (final source in builtIns) source.id: source};

  static const maxFileBytes = 16 << 20;
  static const maxLoadedPixels = 64 << 20;
  static final _validId = RegExp(r'^file:[0-9a-f]{64}$');
  final Directory? directory;
  final int _budget;
  final Map<String, StickerSource> _sources;
  final _retired = <_StickerImage>{};
  final _labels = <String, String>{};
  final _thumbs = <String, Uint8List>{};
  List<String> _favorites = const [];
  List<String> _recent = const [];
  Future<void>? _opening;
  Future<void> _pending = Future.value();
  int _queued = 0;
  bool _disposed = false;

  Map<String, StickerSource> get sources => UnmodifiableMapView(_sources);
  List<String> get imports => List.unmodifiable(_labels.keys);
  List<String> get favorites => _favorites;
  List<String> get recent => _recent;
  Future<void> get pendingWrite => _pending;

  String labelFor(String id) => _sources[id]?.label ?? _labels[id] ?? id;
  Uint8List? thumbnailFor(String id) => _thumbs[id];

  Directory get _folder {
    if (directory case final folder?) return folder;
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) {
      throw const FileSystemException('Local application data unavailable');
    }
    return Directory.fromUri(
      Directory(local).absolute.uri.resolve('Pam%20Punk%20Studio/stickers/'),
    );
  }

  File get _index => File.fromUri(_folder.uri.resolve('library.json'));
  File _asset(String id, String suffix) {
    if (!_validId.hasMatch(id)) throw StickerImportFailure.missing;
    return File.fromUri(_folder.uri.resolve('${id.substring(5)}.$suffix'));
  }

  static Future<Uint8List> _read(File file, int limit) async {
    final input = await file.open();
    try {
      final length = await input.length();
      if (length > limit) throw StickerImportFailure.fileTooLarge;
      return await input.read(length);
    } finally {
      await input.close();
    }
  }

  Future<void> _write(File file, List<int> bytes) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.$pid.tmp');
    try {
      await temp.writeAsBytes(bytes, flush: true);
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  /// Loads the catalog and encoded thumbnails without decoding any originals.
  Future<void> open() => _opening ??= _open().catchError((Object error) {
    _opening = null;
    throw error;
  });

  Future<void> _open() async {
    final String contents;
    try {
      contents = await _index.readAsString();
    } on PathNotFoundException {
      return;
    }
    final json = jsonDecode(contents) as Map<String, dynamic>;
    if (json case {'version': int version} when version > 1) {
      throw const NewerLibraryException();
    }
    if (json['version'] != 1) {
      throw const FormatException('Unsupported sticker library version');
    }
    final labels = Map<String, String>.from(json['imports'] as Map);
    if (!labels.keys.every(_validId.hasMatch)) {
      throw const FormatException('Invalid sticker identifier');
    }
    List<String> knownIds(String key) => List.unmodifiable(
      (json[key] as List)
          .cast<String>()
          .where((id) => _sources.containsKey(id) || labels.containsKey(id))
          .toSet(),
    );
    final favorites = knownIds('favorites');
    final recent = knownIds('recent');
    for (final id in labels.keys) {
      if (_disposed) return;
      try {
        final data = await _read(_asset(id, 'png'), 64 << 10);
        if (_StickerImage.validThumbnail(data)) _thumbs[id] = data;
      } on FileSystemException {
        // A missing preview need not make the original unavailable.
      } on StickerImportFailure {
        // Ignore oversized thumbnail cache entries.
      }
    }
    if (_disposed) return;
    _labels.addAll(labels);
    _favorites = favorites;
    _recent = recent;
    notifyListeners();
  }

  Future<void> _save({
    Map<String, String>? labels,
    List<String>? favorites,
    List<String>? recent,
  }) => _write(
    _index,
    utf8.encode(
      jsonEncode({
        'version': 1,
        'imports': labels ?? _labels,
        'favorites': favorites ?? _favorites,
        'recent': recent ?? _recent,
      }),
    ),
  );

  // Serialize mutations and decodes so concurrent loads share the pixel budget.
  Future<T> _serial<T>(Future<T> Function() task, {bool readOnly = false}) {
    _queued++;
    final next = _pending
        .then((_) async {
          try {
            await open();
          } catch (_) {
            // The original file can still be verified and displayed by hash.
            // A damaged or newer index must never be overwritten.
            if (!readOnly) rethrow;
          }
          if (_disposed) throw StateError('Sticker library closed');
          return task();
        })
        .whenComplete(() => _queued--);
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  /// Only unlist the import. Projects and presets resolve artwork by digest.
  Future<void> removeImport(String id) => _serial(() async {
    if (!_labels.containsKey(id)) {
      throw ArgumentError.value(id, 'id', 'Unknown imported sticker');
    }
    final labels = Map.of(_labels)..remove(id);
    final favorites = [..._favorites]..remove(id);
    final recent = [..._recent]..remove(id);
    await _save(labels: labels, favorites: favorites, recent: recent);
    _labels.remove(id);
    _thumbs.remove(id);
    _favorites = List.unmodifiable(favorites);
    _recent = List.unmodifiable(recent);
    if (!_disposed) notifyListeners();
  });

  Future<void> toggleFavorite(String id) => _serial(() async {
    final next = [..._favorites];
    if (!next.remove(id)) next.insert(0, id);
    await _save(favorites: next);
    _favorites = List.unmodifiable(next);
    if (!_disposed) notifyListeners();
  });

  Future<void> recordUse(String id) => _serial(() async {
    if (_recent.firstOrNull == id) return;
    final next = [id, ..._recent.where((key) => key != id).take(23)];
    await _save(recent: next);
    _recent = List.unmodifiable(next);
    if (!_disposed) notifyListeners();
  });

  static String _digest(Uint8List bytes) => 'file:${sha256.convert(bytes)}';

  // Hashing a multi-megabyte photo on the UI isolate stalls playback.
  static Future<String> _id(Uint8List bytes) async {
    if (bytes.length > 256 << 10) return compute(_digest, bytes);
    return _digest(bytes);
  }

  Future<StickerSource> importFile(File file) => _serial(() async {
    final bytes = await _read(file, maxFileBytes);
    final name = file.uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    final extension = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    if (_StickerImage.format(bytes) !=
        (extension == 'jpeg' ? 'jpg' : extension)) {
      throw StickerImportFailure.unsupported;
    }
    final id = await _id(bytes);
    final label = _labels[id] ?? (dot > 0 ? name.substring(0, dot) : name);
    return _decode(id, label, bytes, importing: true);
  });

  Future<StickerSource> load(String id) => _serial(() async {
    if (_sources[id] case final source?) return source;
    final Uint8List bytes;
    try {
      bytes = await _read(_asset(id, 'asset'), maxFileBytes);
    } on PathNotFoundException {
      throw StickerImportFailure.missing;
    }
    if (await _id(bytes) != id) throw StickerImportFailure.invalidData;
    return _decode(id, _labels[id] ?? id.substring(5, 13), bytes);
  }, readOnly: true);

  Future<StickerSource> _decode(
    String id,
    String label,
    Uint8List bytes, {
    bool importing = false,
  }) async {
    final cached = _sources[id] as _StickerImage?;
    final image = cached ?? await _acquire(id, label, bytes);
    try {
      if (_disposed) throw StateError('Sticker library closed');
      final thumb = _thumbs[id] ?? await image.thumbnail();
      if (importing) await _write(_asset(id, 'asset'), bytes);
      if (importing) await _write(_asset(id, 'png'), thumb);
      if (importing && !_labels.containsKey(id)) {
        await _save(labels: {..._labels, id: label});
        _labels[id] = label;
      }
      if (_disposed) throw StateError('Sticker library closed');
      _thumbs[id] = thumb;
      _sources[id] = image;
      notifyListeners();
      return image;
    } catch (_) {
      if (cached == null) image.dispose();
      rethrow;
    }
  }

  Future<_StickerImage> _acquire(
    String id,
    String label,
    Uint8List bytes,
  ) async {
    // A different recording can use the very same file. Transfer ownership
    // back before the old painter's end-of-frame disposal runs.
    final previous = _retired.where((image) => image.id == id).firstOrNull;
    if (previous != null) {
      _retired.remove(previous);
      return previous;
    }
    final active = _sources.values.whereType<_StickerImage>().fold<int>(
      0,
      (sum, source) => sum + source.pixels,
    );
    final retiring = _retired.fold<int>(
      0,
      (sum, source) => sum + source.pixels,
    );
    try {
      return await _StickerImage.decode(
        id,
        label,
        bytes,
        _budget - active - retiring,
      );
    } on StickerImportFailure catch (failure) {
      if (failure != StickerImportFailure.memoryLimit || retiring == 0) rethrow;
      // A large clip switch may need the previous frame's memory. Wait for
      // its paint to finish instead of holding two full caches concurrently.
      if (_retired.isNotEmpty) {
        await SchedulerBinding.instance.endOfFrame.timeout(
          const Duration(seconds: 1),
          onTimeout: () => throw StickerImportFailure.memoryLimit,
        );
      }
      if (_disposed) throw StateError('Sticker library closed');
      return _StickerImage.decode(id, label, bytes, _budget - active);
    }
  }

  /// Call on recording changes, keeping every source needed for undo/export.
  /// A painter from the previous build can still be on screen this frame.
  void retain(Set<String> ids) {
    if (_disposed) return;
    if (_queued == 0) return _release(ids);
    // A decode started by the preceding clip may still be in flight. Apply
    // this eviction after it finishes but before the next recording loads.
    final keep = Set.of(ids);
    _pending = _pending.then((_) {
      if (!_disposed) _release(keep);
    });
  }

  void _release(Set<String> ids) {
    final unused = _sources.values
        .whereType<_StickerImage>()
        .where((source) => !ids.contains(source.id))
        .toList();
    if (unused.isEmpty) return;
    for (final image in unused) {
      _sources.remove(image.id);
      _retired.add(image);
    }
    SchedulerBinding.instance.addPostFrameCallback((_) {
      for (final image in unused) {
        if (_retired.remove(image)) image.dispose();
      }
    });
    SchedulerBinding.instance.ensureVisualUpdate();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final source in _sources.values.whereType<_StickerImage>()) {
      source.dispose();
    }
    for (final source in _retired) {
      source.dispose();
    }
    _retired.clear();
    _sources.clear();
    _thumbs.clear();
    super.dispose();
  }
}
