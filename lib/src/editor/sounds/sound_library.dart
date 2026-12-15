import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'sound_pack.dart';
import 'sound_source.dart';

enum SoundImportFailure implements Exception {
  format,
  size,
  duration,
  capacity,
  decode,
}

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
  Map<String, SoundSource> get sources => UnmodifiableMapView(_sounds);
  Future<void>? _opening;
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

  Future<void> open() => _opening ??= _open();

  Future<void> _open() async {
    final sounds = await _load(_folder.path, _capacity);
    _sounds.addAll(sounds);
  }

  static Future<Map<String, SoundSource>> _load(
    String folder,
    int capacity,
  ) => Isolate.run(() async {
    final result = {for (final source in buildSoundPack()) source.id: source};
    final dir = Directory(folder);
    if (!await dir.exists()) return result;
    var count = 0;
    var remaining = capacity;
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is! File || !_stored.hasMatch(entry.uri.pathSegments.last)) {
        continue;
      }
      if (count >= maxImports || remaining <= 0) break;
      try {
        final source = await _readCache(entry);
        if (source == null || source.samples.lengthInBytes > remaining) {
          continue;
        }
        result[source.id] = source;
        remaining -= source.samples.lengthInBytes;
        count++;
      } on FileSystemException {
        // One missing or locked file must not prevent using other effects.
      } on FormatException {
        // Importing the same original again repairs a damaged cache entry.
      }
    }
    return result;
  });

  // Serialize imports so two concurrent picks cannot exceed the same budget.
  Future<SoundSource> importFile(File file) {
    final next = _pending.then((_) async {
      await open();
      final imports = _sounds.values.where((source) => source.imported);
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
      return _sounds[source.id] = source;
    });
    _pending = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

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
      await staging.rename(File.fromUri(dir.uri.resolve('$id.sfx')).path);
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

  static Future<SoundSource?> _readCache(File file) async {
    final bytes = await _read(file, _maxPcm + 4096);
    if (bytes == null || bytes.length < 8 || bytes.length % 4 != 0) return null;
    final length = ByteData.sublistView(bytes).getUint32(0);
    final offset = (length + 7) & ~3;
    if (offset > 4096 ||
        offset >= bytes.length ||
        bytes.length - offset > _maxPcm) {
      return null;
    }
    final header = jsonDecode(utf8.decode(bytes.sublist(4, 4 + length)));
    if (header case {
      'version': 1,
      'id': String id,
      'label': String label,
      'checksum': String hash,
    }) {
      if ('$id.sfx' != file.uri.pathSegments.last) return null;
      final pcm = Uint8List.sublistView(bytes, offset);
      if (sha256.convert(pcm).toString() != hash) return null;
      return SoundSource(
        id: id,
        label: label,
        category: 'Imported',
        imported: true,
        samples: Int16List.sublistView(pcm),
      );
    }
    return null;
  }
}
