import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'exception.dart';
import 'upload_chunk.dart';
import 'upload_state.dart';
import 'video_limits.dart';

export 'exception.dart';

typedef UploadReport = void Function(
  String event,
  int confirmedBytes,
  int retries,
  int? httpStatus,
  String? transportError,
);

final class TikTokTransport {
  const TikTokTransport(this.origin, {this.delay = Future<void>.delayed});
  final Future<void> Function(Duration) delay;
  final Uri origin;

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    String? session,
    Map<String, Object>? body,
    Duration timeout = const Duration(seconds: 25),
  }) => _withClient(timeout, (client) async {
    // Development sessions must stay on loopback, even with HTTP_PROXY set.
    if (origin.host == '127.0.0.1') client.findProxy = (_) => 'DIRECT';
    final request = await client.openUrl(method, origin.resolve(path));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (method == 'GET' && path.startsWith('/v1/posts/')) {
      // We bound polling locally and need the original byte count to
      // reconcile slow transfers, even after legacy polling has paused.
      request.headers.set('X-Pam-Status-Mode', 'bounded');
    }
    if (session != null) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $session');
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close();
    final status = response.statusCode;
    if (status == HttpStatus.noContent && method == 'DELETE') return {};
    // An empty or non-JSON 401 must still invalidate the saved credential.
    if (session != null && status == HttpStatus.unauthorized) {
      throw TikTokException('unauthorized', httpStatus: status);
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 65536) {
        throw const TikTokException('invalid_response');
      }
      bytes.addAll(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) {
      throw const TikTokException('invalid_response');
    }
    if (status < 200 || status >= 300 || data.containsKey('error')) {
      final error = data['error'];
      throw TikTokException(
        error is String && RegExp(r'^[a-z][a-z0-9_]{0,79}$').hasMatch(error)
            ? error
            : 'invalid_response',
        httpStatus: status,
      );
    }
    return data;
  });

  static Future<void> checkFile(File file, int size, DateTime modified) async {
    final stat = await file.stat();
    if (stat.type != FileSystemEntityType.file ||
        stat.size != size ||
        stat.modified != modified) {
      throw const TikTokException('file_changed');
    }
  }

  Future<TikTokStatus> upload(
    String signedUrl, {
    required File file,
    required DateTime modified,
    required int size,
    required int chunkSize,
    void Function(TikTokTransfer)? onTransfer,
    Future<TikTokPostCheck> Function()? checkStatus,
    UploadReport? report,
    Duration lifetime = const Duration(hours: 1),
  }) async {
    final uri = Uri.tryParse(signedUrl);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment ||
        uri.path.isEmpty ||
        uri.query.isEmpty ||
        uri.host.startsWith('.') ||
        uri.host.contains('..') ||
        !uri.host.endsWith('.tiktokapis.com')) {
      throw const TikTokException('invalid_response');
    }
    if (size <= 0 ||
        size > TikTokVideoLimits.maxBytes ||
        chunkSize <= 0 ||
        chunkSize > size ||
        chunkSize > 64_000_000 ||
        (chunkSize != size &&
            (chunkSize < 5 * 1024 * 1024 || size ~/ chunkSize < 2))) {
      throw const TikTokException('invalid_response');
    }
    final upload = _Upload(
      uri,
      file,
      modified,
      size,
      lifetime,
      delay,
      checkStatus,
      onTransfer,
      report,
    );
    return upload.send(chunkSize);
  }

  Future<T> _withClient<T>(
    Duration timeout,
    Future<T> Function(HttpClient) run,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      return await run(client).timeout(timeout);
    } on TikTokException {
      rethrow;
    } on FormatException {
      throw const TikTokException('invalid_response');
    } on FileSystemException {
      throw const TikTokException('file_changed');
    } catch (_) {
      throw const TikTokException('network_error');
    } finally {
      client.close(force: true);
    }
  }
}

/// One signed URL, one open clip, and one retry budget per byte range.
final class _Upload {
  _Upload(
    this.uri,
    this.file,
    this.modified,
    this.size,
    this.lifetime,
    this.delay,
    this.checkStatus,
    this.onTransfer,
    this.report,
  );

  final Uri uri;
  final File file;
  final DateTime modified;
  final int size;
  final Duration lifetime;
  final Future<void> Function(Duration) delay;
  final Future<TikTokPostCheck> Function()? checkStatus;
  final void Function(TikTokTransfer)? onTransfer;
  final UploadReport? report;
  final _elapsed = Stopwatch()..start();
  static const _delays = [
    Duration(seconds: 2),
    Duration(seconds: 5),
    Duration(seconds: 10),
  ];

  int _sent = 0;
  int _confirmed = 0;
  int _retries = 0;
  int _rangeRetries = 0;
  int? _httpStatus;
  String? _transportError;

  void _event(String name) =>
      report?.call(name, _confirmed, _retries, _httpStatus, _transportError);

  void _show(TikTokTransferPhase phase, {int retry = 0}) {
    onTransfer?.call(
      TikTokTransfer(phase, progress: _sent / size, retry: retry),
    );
  }

  Future<TikTokStatus> send(int chunkSize) async {
    // Keep one handle across retries so a path replacement cannot mix files.
    RandomAccessFile? source;
    try {
      source = await file.open();
      if (Platform.isWindows) await source.lock(FileLock.shared, 0, size);
      // TikTok uses floor division. The last range includes the remainder.
      final count = size ~/ chunkSize;
      for (var index = 0; index < count; index++) {
        final end = index == count - 1 ? size : (index + 1) * chunkSize;
        final result = await _sendRange(source, index * chunkSize, end);
        if (result != null) {
          final received =
              result == TikTokStatus.published ||
              result == TikTokStatus.processing;
          if (received) _confirmed = size;
          _event(received ? 'completed' : 'interrupted');
          return result;
        }
        _confirmed = end;
        _event(end == size ? 'completed' : 'progress');
      }
      return TikTokStatus.processing;
    } on FileSystemException {
      _transportError = 'file_changed';
      _event('interrupted');
      throw const TikTokException('file_changed');
    } on TikTokException catch (error) {
      if (error.code == 'file_changed') _transportError = error.code;
      _event('interrupted');
      rethrow;
    } finally {
      try {
        await source?.close();
      } on FileSystemException {
        // Cleanup cannot undo a PUT or invalidate a pending publication.
      }
    }
  }

  /// A null result advances to the next range. A status ends the transfer.
  Future<TikTokStatus?> _sendRange(
    RandomAccessFile source,
    int start,
    int end,
  ) async {
    final last = end == size;
    _rangeRetries = 0;
    while (true) {
      _httpStatus = null;
      _transportError = null;
      await TikTokTransport.checkFile(file, size, modified);
      _sent = start;
      _show(TikTokTransferPhase.uploading);
      TikTokException? interruption;
      try {
        _httpStatus = await const UploadChunk().send(
          uri,
          source,
          size: size,
          start: start,
          end: end,
          remaining: lifetime - _elapsed.elapsed,
          onBodySent: () {
            if (last) {
              _sent = size;
              _show(TikTokTransferPhase.verifying);
            }
          },
          progress: (bytes) {
            if (bytes < size && bytes - _sent >= max(1, size ~/ 1000)) {
              _sent = bytes;
              _show(TikTokTransferPhase.uploading);
            }
          },
        );
      } on TikTokException catch (error) {
        if (error.code == 'file_changed') rethrow;
        _transportError = error.code;
        interruption = error;
      }
      final code = _httpStatus;
      if (code == (last ? HttpStatus.created : HttpStatus.partialContent)) {
        return null;
      }
      // TikTok explicitly permits replaying the same range on 5xx.
      if (code != null && code >= 500 && code < 600 && await _backoff()) {
        continue;
      }

      final probe = checkStatus;
      if (probe == null) {
        throw interruption ??
            TikTokException('upload_failed', httpStatus: code);
      }
      final check = await _verify(probe);
      final bytes = check.uploadedBytes;
      if (bytes != null && bytes >= _confirmed && bytes <= size) {
        _confirmed = bytes;
      }
      if (check.status != TikTokStatus.uncertain) return check.status;

      // Never infer a resume offset from local progress, or replay a
      // complete final PUT just because its response was lost.
      final resumable =
          code == HttpStatus.requestedRangeNotSatisfiable ||
          interruption?.code == 'network_error' ||
          interruption?.code == 'upload_timeout';
      if (!resumable || (last && (interruption?.mayHaveSentBody ?? false))) {
        return TikTokStatus.uncertain;
      }
      if (!last && bytes == end) return null;
      if (bytes != start || !await _backoff()) return TikTokStatus.uncertain;
    }
  }

  Future<TikTokPostCheck> _verify(
    Future<TikTokPostCheck> Function() probe,
  ) async {
    while (true) {
      _show(TikTokTransferPhase.verifying);
      try {
        return await probe();
      } on TikTokException catch (error) {
        // While offline, retry the status check before touching the video.
        final transient =
            error.code == 'network_error' || (error.httpStatus ?? 0) >= 500;
        if (error.terminal || !transient || !await _backoff()) rethrow;
      }
    }
  }

  Future<bool> _backoff() async {
    if (_rangeRetries >= _delays.length) return false;
    final wait = _delays[_rangeRetries];
    if (_elapsed.elapsed + wait >= lifetime) return false;
    _rangeRetries++;
    _retries++;
    _event('retry');
    _show(TikTokTransferPhase.reconnecting, retry: _rangeRetries);
    await delay(wait);
    return _elapsed.elapsed < lifetime;
  }
}
