import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Never include HTTP bodies, authorization codes, tokens or upload URLs in errors.
final class TikTokException implements Exception {
  const TikTokException(this.code, {this.httpStatus, this.terminal = false});
  final String code;
  final int? httpStatus;

  /// No further status checks are possible for this attempt.
  final bool terminal;

  @override
  String toString() => 'TikTokException($code)';
}

final class TikTokTransport {
  const TikTokTransport(this.origin);
  final Uri origin;
  static const maxVideoBytes = 4_000_000_000;

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    String? session,
    Map<String, Object>? body,
  }) => _withClient(const Duration(seconds: 25), (client) async {
    // Development sessions must stay on loopback, even with HTTP_PROXY set.
    if (origin.host == '127.0.0.1') client.findProxy = (_) => 'DIRECT';
    final request = await client.openUrl(method, origin.resolve(path));
    request.followRedirects = false;
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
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

  Future<void> upload(
    String signedUrl, {
    required File file,
    required DateTime modified,
    required int size,
    required int chunkSize,
    void Function(double progress)? onProgress,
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
        size > maxVideoBytes ||
        chunkSize <= 0 ||
        chunkSize > size ||
        chunkSize > 64_000_000 ||
        (chunkSize != size &&
            (chunkSize < 5 * 1024 * 1024 || size ~/ chunkSize < 2))) {
      throw const TikTokException('invalid_response');
    }
    // The signed URL is valid for an hour. TikTok expects floor division:
    // the final PUT includes the trailing bytes, even for an uneven file.
    final count = size ~/ chunkSize;
    // A separate client sends the video straight to TikTok, with no app session.
    await _withClient(const Duration(hours: 1), (client) async {
      // Keep one handle across all PUTs, including retries, so replacing
      // the path cannot mix bytes from two exports.
      final source = await file.open();
      var reported = 0;
      void progress(int sent) {
        if (sent < size && sent - reported >= max(1, size ~/ 1000)) {
          reported = sent;
          onProgress?.call(sent / size);
        }
      }

      try {
        if (Platform.isWindows) await source.lock(FileLock.shared, 0, size);
        for (var index = 0; index < count; index++) {
          final last = index == count - 1;
          final start = index * chunkSize;
          final end = last ? size : start + chunkSize;
          final expected = last
              ? HttpStatus.created
              : HttpStatus.partialContent;
          for (var attempt = 0; ; attempt++) {
            await checkFile(file, size, modified);
            final status = await _put(
              client,
              uri,
              source,
              size: size,
              start: start,
              end: end,
              progress: progress,
            );
            if (status == expected) break;
            // Only a 5xx explicitly permits retrying this same chunk.
            if (status < 500 || status > 599 || attempt >= 2) {
              throw const TikTokException('upload_failed');
            }
            await Future<void>.delayed(Duration(seconds: 1 << attempt));
          }
        }
        onProgress?.call(1);
      } finally {
        await source.close();
      }
    });
  }

  Future<int> _put(
    HttpClient client,
    Uri uri,
    RandomAccessFile source, {
    required int size,
    required int start,
    required int end,
    required void Function(int sent) progress,
  }) async {
    await source.setPosition(start);
    final request = await client.putUrl(uri);
    request
      ..followRedirects = false
      ..contentLength = end - start
      ..bufferOutput = false;
    request.headers
      ..contentType = ContentType('video', 'mp4')
      ..set(HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/$size');
    var sent = start;
    await request.addStream(
      _read(source, end - start).map((bytes) {
        sent += bytes.length;
        progress(sent);
        return bytes;
      }),
    );
    final response = await request.close();
    await response.drain<void>();
    return response.statusCode;
  }

  Stream<List<int>> _read(RandomAccessFile source, int remaining) async* {
    while (remaining > 0) {
      final bytes = await source.read(min(remaining, 64 * 1024));
      if (bytes.isEmpty) throw const TikTokException('file_changed');
      remaining -= bytes.length;
      yield bytes;
    }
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
