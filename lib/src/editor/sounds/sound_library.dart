import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../library_failure.dart';
import 'sound_pack.dart';
import 'sound_source.dart';

enum SoundImportFailure implements Exception {
  format,
  size,
  duration,
  capacity,
  decode,
}

enum _CatalogState { closed, partial, ready }

typedef _SoundRead = (Map<String, SoundSource>, Object?);

/// Keeps decoded effects independent of the original file location.
/// All synthesis, waveform scans, decoding and hashing run off the UI isolate.
final class SoundLibrary {
  SoundLibrary({
    this.directory,
    required this.ffmpeg,
    Duration durationBudget = maxTotalDuration,
  }) : _capacity = (durationBudget.inMicroseconds * _bytesPerSecond ~/ 1000000)
           .clamp(0, maxTotalDuration.inSeconds * _bytesPerSecond);

  final Directory? directory;
  final String ffmpeg;
  final int _capacity;
  static const maxFileBytes = 16 << 20;
  static const maxDuration = Duration(seconds: 15);
  static const maxTotalDuration = Duration(minutes: 5);
  static const maxImports = 128;
  static const _bytesPerSecond =
      SoundSource.sampleRate * SoundSource.channels * 2;
  static final _maxPcm = _bytesPerSecond * maxDuration.inSeconds;
  static final _stored = RegExp(r'^file-[a-f0-9]{64}\.sfx$');
  final _sounds = <String, SoundSource>{};
  final _hidden = <String>{};
  Set<String> _retained = const {};
  Map<String, SoundSource> get playable => UnmodifiableMapView(_sounds);
  Map<String, SoundSource> get sources => _hidden.isEmpty
      ? playable
      : Map.unmodifiable({
          for (final sound in _sounds.values)
            if (!_hidden.contains(sound.id)) sound.id: sound,
        });
  _CatalogState _state = _CatalogState.closed;
  Future<void> _pending = Future.value();
  Future<void> get pendingWrite => _pending;

  Directory get _folder {
    if (directory case final dir?) return dir;
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) {
      throw const FileSystemException('Local application data unavailable');
    }
    return Directory.fromUri(
      Directory(local).absolute.uri.resolve('Pam%20Punk%20Studio/sounds/'),
    );
  }

  Future<void> open() => _serial(() => _open(retry: true));

  // Report independent file failures to the editor, but keep the rest of
  // the catalog available for playback, removal or repair by reimport.
  Future<void> _open({bool retry = false}) async {
    if (_state == _CatalogState.ready ||
        !retry && _state == _CatalogState.partial) {
      return;
    }
    _state = _CatalogState.closed;
    final _SoundRead loaded;
    try {
      loaded = await _load(_folder.path, _capacity);
    } catch (_) {
      if (_sounds.isEmpty) _sounds.addAll(await Isolate.run(_builtIns));
      rethrow;
    }
    final (sounds, issue) = loaded;
    _sounds.removeWhere((id, _) => !_hidden.contains(id));
    _hidden.removeAll(sounds.keys);
    _sounds.addAll(sounds);
    _state = issue == null ? _CatalogState.ready : _CatalogState.partial;
    if (retry && issue != null) throw issue;
  }

  static Map<String, SoundSource> _builtIns() => {
    for (final source in buildSoundPack()) source.id: source,
  };

  static Future<_SoundRead> _load(
    String folder,
    int capacity,
  ) => Isolate.run(() async {
    final result = _builtIns();
    final dir = Directory(folder);
    if (await FileSystemEntity.type(folder) == FileSystemEntityType.notFound) {
      return (result, null);
    }
    final files = await dir
        .list(followLinks: false)
        .where(
          (entry) =>
              entry is File && _stored.hasMatch(entry.uri.pathSegments.last),
        )
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return _readSounds(files, result, remaining: capacity);
  });

  // Only visible imports count against the catalog quota. Archived copies
  // are resolved by project references, never by scanning the archive.
  static Future<_SoundRead> _readSounds(
    Iterable<File> files,
    Map<String, SoundSource> result, {
    int? remaining,
  }) async {
    Object? issue;
    var count = 0;
    for (final entry in files) {
      if (remaining != null && (count >= maxImports || remaining <= 0)) break;
      try {
        final source = await _readCache(entry);
        if (remaining != null) {
          if (source.samples.lengthInBytes > remaining) continue;
          remaining -= source.samples.lengthInBytes;
        }
        result[source.id] = source;
        count++;
      } on NewerLibraryException catch (error) {
        issue = error;
      } on PathNotFoundException {
        // An unresolved project layer is reported by the editor.
      } on FileSystemException catch (error) {
        issue ??= error;
      } on FormatException catch (error) {
        issue ??= error;
      }
    }
    return (result, issue);
  }

  Future<T> _serial<T>(Future<T> Function() action) {
    final next = _pending.then((_) => action());
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  // Archive just the app-owned PCM. Even a recovery copy outside the catalog
  // can still resolve the original content ID without consuming an import slot.
  Future<void> removeImport(String id) => _serial(() async {
    await _open();
    if (!_stored.hasMatch('$id.sfx') || sources[id]?.imported != true) {
      throw ArgumentError.value(id, 'id', 'Unknown imported sound');
    }
    final file = File.fromUri(_folder.uri.resolve('$id.sfx'));
    final archive = File.fromUri(_folder.uri.resolve('archive/$id.sfx'));
    await _archive(file, archive);
    _hidden.add(id);
  });

  static Future<void> _archive(File file, File archive) =>
      Isolate.run(() async {
        // The visible copy could have changed since the catalog was loaded.
        // Verify it before replacing the last playable copy of a saved edit.
        await _readCache(file);
        await archive.parent.create(recursive: true);
        await _rejectNewer(archive);
        await file.rename(archive.path);
      });

  static Future<_SoundRead> _restoreFiles(List<File> files) =>
      Isolate.run(() => _readSounds(files, {}));

  Future<void> restore(Set<String> ids) {
    final retained = _retained;
    return _serial(() async {
      await _open();
      final files = [
        for (final id in ids)
          if (!_sounds.containsKey(id) && _stored.hasMatch('$id.sfx'))
            File.fromUri(_folder.uri.resolve('archive/$id.sfx')),
      ];
      if (files.isEmpty) return;
      final (sounds, issue) = await _restoreFiles(files);
      // A clip switch may release references during the read or while queued.
      if (!identical(retained, _retained)) {
        sounds.removeWhere((id, _) => !_retained.contains(id));
      }
      _sounds.addAll(sounds);
      _hidden.addAll(sounds.keys);
      if (issue != null) throw issue;
    });
  }

  void retainArchived(Set<String> ids) {
    _retained = Set.of(ids);
    _sounds.removeWhere((id, _) => _hidden.contains(id) && !ids.contains(id));
    _hidden.retainAll(ids);
  }

  // Serialize imports so two concurrent picks cannot exceed the same budget.
  Future<SoundSource> importFile(File file) => _serial(() async {
    await _open();
    final imports = sources.values.where((source) => source.imported);
    final sizes = {
      for (final entry in imports) entry.id: entry.samples.lengthInBytes,
    };
    final source = await _import(
      file.absolute.path,
      _folder.path,
      ffmpeg,
      sizes,
      _capacity,
    );
    _hidden.remove(source.id);
    return _sounds[source.id] = source;
  });

  static Future<SoundSource> _import(
    String path,
    String folder,
    String ffmpeg,
    Map<String, int> sizes,
    int capacity,
  ) => Isolate.run(() async {
    final file = File(path);
    final name = file.uri.pathSegments.last;
    final dot = name.lastIndexOf('.');
    final format = dot < 0 ? '' : name.substring(dot + 1).toLowerCase();
    if (format != 'wav' && format != 'mp3') throw SoundImportFailure.format;
    final bytes = await _read(file, maxFileBytes);
    if (bytes == null) throw SoundImportFailure.size;
    if (!_hasHeader(format, bytes)) throw SoundImportFailure.format;
    final id = 'file-${sha256.convert(bytes)}';
    sizes.remove(id);
    if (sizes.length >= maxImports) throw SoundImportFailure.capacity;
    final dir = Directory(folder);
    await dir.create(recursive: true);
    final destination = File.fromUri(dir.uri.resolve('$id.sfx'));
    await _rejectNewer(destination);
    final work = await dir.createTemp('.decode-');
    try {
      // A seekable snapshot preserves MP3 encoder padding metadata. It is
      // also the exact byte sequence whose digest identifies the asset.
      final input = File.fromUri(work.uri.resolve('source.$format'));
      await input.writeAsBytes(bytes);
      final pcm = await _decode(ffmpeg, format, input);
      final used = sizes.values.fold(0, (a, b) => a + b);
      if (pcm.lengthInBytes + used > capacity) {
        throw SoundImportFailure.capacity;
      }
      final source = SoundSource(
        id: id,
        label: dot <= 0 ? format.toUpperCase() : name.substring(0, dot),
        category: 'Imported',
        imported: true,
        samples: pcm,
      );
      final staging = File.fromUri(work.uri.resolve('decoded.sfx'));
      await _writeCache(staging, source);
      await _rejectNewer(destination);
      await staging.rename(destination.path);
      return source;
    } finally {
      await work.delete(recursive: true);
    }
  });

  static bool _hasHeader(String format, Uint8List bytes) {
    if (bytes.length < 12) return false;
    bool matches(String tag, [int at = 0]) =>
        String.fromCharCodes(bytes, at, at + tag.length) == tag;
    if (format == 'wav') return matches('RIFF') && matches('WAVE', 8);
    return matches('ID3') || bytes[0] == 0xff && (bytes[1] & 0xe0) == 0xe0;
  }

  static Future<Int16List> _decode(
    String ffmpeg,
    String format,
    File input,
  ) async {
    final Process process;
    try {
      process = await Process.start(ffmpeg, [
        '-nostdin', '-hide_banner', '-loglevel', 'error', '-xerror',
        '-protocol_whitelist', 'file', '-f', format, '-i', input.path,
        '-map', '0:a:0', '-vn', '-sn', '-dn',
        // Read slightly past the limit so overlong sounds are rejected.
        '-t',
        '${maxDuration.inSeconds}.01',
        '-ar',
        '${SoundSource.sampleRate}',
        '-ac',
        '${SoundSource.channels}',
        '-c:a', 'pcm_s16le', '-f', 's16le', 'pipe:1',
      ]);
    } on ProcessException {
      throw SoundImportFailure.decode;
    }
    final timer = Timer(const Duration(seconds: 20), process.kill);
    final pcm = BytesBuilder(copy: false);
    try {
      final errors = process.stderr.drain<void>();
      await for (final bytes in process.stdout) {
        if (pcm.length + bytes.length > _maxPcm) {
          process.kill();
          await process.exitCode;
          await errors;
          throw SoundImportFailure.duration;
        }
        pcm.add(bytes);
      }
      await errors;
      if (await process.exitCode != 0 || pcm.isEmpty || pcm.length % 4 != 0) {
        throw SoundImportFailure.decode;
      }
      return Int16List.sublistView(pcm.takeBytes());
    } finally {
      timer.cancel();
    }
  }

  static Future<Uint8List?> _read(File file, int maxBytes) async {
    final input = await file.open();
    try {
      final length = await input.length();
      if (length > maxBytes) return null;
      return await input.read(length);
    } finally {
      await input.close();
    }
  }

  // One file per sound permits atomic replacement and recovery without
  // maintaining a separate index. The JSON prefix is padded to a PCM frame.
  static Future<void> _writeCache(File file, SoundSource source) async {
    final data = Uint8List.sublistView(source.samples);
    final header = utf8.encode(
      jsonEncode({
        'version': 1,
        'id': source.id,
        'label': source.label,
        'checksum': sha256.convert(data).toString(),
      }),
    );
    final offset = (header.length + 7) & ~3;
    final bytes = Uint8List(offset + data.length);
    ByteData.sublistView(bytes).setUint32(0, header.length);
    bytes.setRange(4, 4 + header.length, header);
    bytes.setRange(offset, bytes.length, data);
    await file.writeAsBytes(bytes, flush: true);
  }

  // Check the version before applying any v1 PCM size or alignment rules.
  // A later editor may use another payload behind the same header.
  static Object? _header(Uint8List bytes) {
    if (bytes.length < 4) return null;
    final length = ByteData.sublistView(bytes).getUint32(0);
    if (length > 4092 || 4 + length > bytes.length) return null;
    final header = jsonDecode(utf8.decode(bytes.sublist(4, 4 + length)));
    if (header case {'version': int version} when version > 1) {
      throw const NewerLibraryException();
    }
    return header;
  }

  static Future<void> _rejectNewer(File file) async {
    try {
      final input = await file.open();
      try {
        _header(await input.read(4096));
      } finally {
        await input.close();
      }
    } on PathNotFoundException {
      // This sound has no previous copy.
    } on NewerLibraryException {
      rethrow;
    } on FormatException {
      // Reimport may repair a damaged cache of a supported version.
    }
  }

  static Future<SoundSource> _readCache(File file) async {
    Never invalid() => throw const FormatException('Damaged sound cache');
    final bytes = await _read(file, _maxPcm + 4096);
    if (bytes == null) {
      await _rejectNewer(file);
      invalid();
    }
    final header = _header(bytes);
    if (header == null || bytes.length % 4 != 0) invalid();
    final offset = (ByteData.sublistView(bytes).getUint32(0) + 7) & ~3;
    if (offset >= bytes.length || bytes.length - offset > _maxPcm) invalid();
    if (header case {
      'version': 1,
      'id': String id,
      'label': String label,
      'checksum': String hash,
    }) {
      if ('$id.sfx' != file.uri.pathSegments.last) invalid();
      final pcm = Uint8List.sublistView(bytes, offset);
      if (sha256.convert(pcm).toString() != hash) invalid();
      return SoundSource(
        id: id,
        label: label,
        category: 'Imported',
        imported: true,
        samples: Int16List.sublistView(pcm),
      );
    }
    invalid();
  }
}
