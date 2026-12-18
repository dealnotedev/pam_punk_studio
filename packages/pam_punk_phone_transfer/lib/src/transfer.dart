import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

import 'failure.dart';

/// Inclusive limit shared by the Studio encoder and the browser file protocol.
const phoneMaxBytes = 48 * 1024 * 1024;

const _window = 1024 * 1024;
const _changed = TransferException(
  TransferFailure.fileChanged,
  'The input file changed.',
);
const _protocol = TransferException(
  TransferFailure.interrupted,
  'Invalid response from the phone.',
);
const _integrity = TransferException(
  TransferFailure.integrity,
  'Invalid response from the phone.',
);
const _unconfirmed = TransferException(
  TransferFailure.unconfirmed,
  'Could not confirm receipt. Check the phone before retrying.',
);

/// One attempted transfer. Keep the same handle from selection through receipt.
final class Clip {
  Clip._(this._file, this._input, this._original);

  final File _file;
  final RandomAccessFile _input;
  final FileStat _original;
  int get size => _original.size;
  bool _used = false;
  Future<void>? _closing;

  static Future<Clip> open(String path) async {
    try {
      final file = File(path).absolute;
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file || stat.size < 1) {
        throw const TransferException(
          TransferFailure.fileMissing,
          'Could not open the input file.',
        );
      }
      if (stat.size > phoneMaxBytes) {
        throw const TransferException(
          TransferFailure.tooLarge,
          'Expected a file of 1 byte to 48 MiB.',
        );
      }
      return Clip._(file, await file.open(), stat);
    } on FileSystemException {
      throw const TransferException(
        TransferFailure.fileMissing,
        'Could not open the input file.',
      );
    }
  }

  Future<void> _checkFile() async {
    final now = await _file.stat();
    if (now.type != FileSystemEntityType.file ||
        now.size != _original.size ||
        now.modified != _original.modified ||
        now.changed != _original.changed ||
        await _input.length() != _original.size) {
      throw _changed;
    }
  }

  Future<({int bytes, int chunks, String sha256})> send(
    DataChannel channel, {
    void Function()? onReady,
    void Function(int bytes, int total)? onProgress,
    void Function()? onVerifying,
    Future<String>? stop,
  }) async {
    if (_used || _closing != null) {
      throw const TransferException(
        TransferFailure.fileMissing,
        'Open the clip again before retrying.',
      );
    }
    _used = true;
    final chunkSize = min(16 * 1024, channel.maxMessageSize);
    if (chunkSize < 1) {
      throw const TransferException(
        TransferFailure.interrupted,
        'Invalid channel capacity.',
      );
    }
    final phone = _Phone(channel);
    if (stop != null) unawaited(stop.then(phone.cancel));
    try {
      await _checkFile();
      await phone.write(
        () => channel.sendText(
          jsonEncode({
            'type': 'begin',
            'version': 1,
            'bytes': size,
            'mime': 'video/mp4',
            'chunkSize': chunkSize,
            'fileName': _file.uri.pathSegments.last,
          }),
        ),
        expect: const {'type': 'ready'},
      );
      onReady?.call();
      final digest = _Digest();
      final hash = sha256.startChunkedConversion(digest);
      final buffer = Uint8List(chunkSize);
      var sent = 0;
      var chunks = 0;
      var nextProgress = _window;
      while (sent < size) {
        final length = min(size - sent, chunkSize);
        var offset = 0;
        while (offset < length) {
          final n = await _input.readInto(buffer, offset, length);
          if (n == 0) throw _changed;
          offset += n;
        }
        final chunk = Uint8List.sublistView(buffer, 0, length);
        hash.add(chunk);
        sent += length;
        chunks++;
        // The receiver acknowledges the first chunk crossing each MiB mark.
        final wait = sent >= nextProgress || sent == size;
        await phone.write(
          () => channel.sendBytes(chunk),
          expect: wait ? {'type': 'progress', 'bytes': sent} : null,
        );
        if (wait) {
          onProgress?.call(sent, size);
          nextProgress += _window;
        }
      }
      hash.close();
      await _checkFile();
      final hex = digest.value.toString();
      final summary = {'bytes': size, 'sha256': hex};
      onVerifying?.call();
      await phone.write(
        () => channel.sendText(jsonEncode({'type': 'end', ...summary})),
        expect: {'type': 'received', ...summary},
      );
      return (bytes: size, chunks: chunks, sha256: hex);
    } on FileSystemException {
      throw const TransferException(
        TransferFailure.fileChanged,
        'Could not read the input file.',
      );
    } finally {
      await phone.finish();
    }
  }

  Future<void> close() =>
      _closing ??= _input.close().onError<FileSystemException>(
        (_, _) => throw const TransferException(
          TransferFailure.interrupted,
          'Could not close the input file.',
        ),
      );
}

final class _Digest implements Sink<Digest> {
  late final Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

/// Listen continuously so cancellation also interrupts a blocked write.
final class _Phone {
  _Phone(this._channel) {
    _subscription = _channel.messages.listen(
      _read,
      onError: (Object _) => _fail(_lost),
      onDone: () => _fail(_lost),
    );
  }

  final DataChannel _channel;
  late final StreamSubscription<DataChannelMessage> _subscription;
  final _sinceProgress = Stopwatch()..start();
  Map<String, Object>? _expected;
  Completer<void>? _pending;
  TransferException? _failure;
  bool _received = false;
  bool _cancelledLocally = false;

  void cancel(String _) {
    if (_received || _failure != null) return;
    _cancelledLocally = true;
    _fail(cancelled);
  }

  bool get _verifying => _expected?['type'] == 'received';
  TransferException get _lost => _verifying
      ? _unconfirmed
      : const TransferException(
          TransferFailure.interrupted,
          'Connection to the phone lost.',
        );

  void _fail(TransferException error) {
    if (_received || _failure != null) return;
    _failure = error;
    final pending = _pending;
    if (pending != null && !pending.isCompleted) pending.completeError(error);
  }

  void _read(DataChannelMessage frame) {
    if (_received || _failure != null) return;
    if (frame is! TextMessage ||
        frame.text.length > 1024 ||
        utf8.encode(frame.text).length > 1024) {
      return _fail(_protocol);
    }
    final Object? message;
    try {
      message = jsonDecode(frame.text);
    } on FormatException {
      return _fail(_protocol);
    }
    if (message is! Map<String, dynamic>) return _fail(_protocol);
    if (message['type'] == 'cancel' || message['type'] == 'error') {
      final code = message['code'];
      if (message.length != (code == null ? 1 : 2) ||
          (code != null &&
              (code is! String ||
                  !RegExp(r'^[a-z0-9_-]{1,32}$').hasMatch(code)))) {
        return _fail(_protocol);
      }
      if (message['type'] == 'cancel') {
        return _fail(
          const TransferException(
            TransferFailure.cancelled,
            'The phone cancelled the transfer.',
          ),
        );
      }
      return _fail(
        TransferException(switch (code) {
          'integrity' => TransferFailure.integrity,
          'size' => TransferFailure.tooLarge,
          _ => TransferFailure.interrupted,
        }, 'The phone rejected the transfer.'),
      );
    }
    final expected = _expected;
    if (expected == null ||
        _pending!.isCompleted ||
        message.length != expected.length ||
        (message.containsKey('bytes') && message['bytes'] is! int)) {
      return _fail(_protocol);
    }
    for (final entry in expected.entries) {
      if (message[entry.key] != entry.value) {
        return _fail(
          _verifying && message['type'] == 'received' ? _integrity : _protocol,
        );
      }
    }
    _received = _verifying;
    _pending!.complete();
  }

  Future<void> write(
    Future<void> Function() send, {
    Map<String, Object>? expect,
  }) async {
    if (_failure != null) throw _failure!;
    _expected = expect;
    final pending = _pending = Completer<void>();
    final remaining = _verifying
        ? const Duration(seconds: 15)
        : const Duration(seconds: 30) - _sinceProgress.elapsed;
    try {
      if (remaining <= Duration.zero) throw TimeoutException('No progress');
      final written = Future<void>.sync(send).then((_) {
        if (expect == null && !pending.isCompleted) pending.complete();
      });
      await Future.wait([
        written,
        pending.future,
      ], eagerError: true).timeout(remaining);
      if (_failure != null) throw _failure!;
      if (expect != null) _sinceProgress.reset();
    } on TimeoutException {
      throw _verifying
          ? _unconfirmed
          : const TransferException(
              TransferFailure.interrupted,
              'The transfer timed out.',
            );
    } catch (_) {
      throw _failure ?? _lost;
    } finally {
      _pending = null;
      _expected = null;
    }
  }

  Future<void> finish() async {
    await _subscription.cancel();
    if (!_received && (_failure == null || _cancelledLocally)) {
      try {
        await _channel
            .sendText('{"type":"cancel","code":"cancelled"}')
            .timeout(const Duration(seconds: 1));
      } catch (_) {
        // Best effort only. A closed channel cannot deliver a cancellation.
      }
    }
  }
}
