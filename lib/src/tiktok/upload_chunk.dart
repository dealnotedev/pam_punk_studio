import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'exception.dart';

/// Sends one range of the open clip. The caller owns the file and any retries.
final class UploadChunk {
  const UploadChunk({
    this.connectTimeout = const Duration(seconds: 12),
    this.idleTimeout = const Duration(seconds: 45),
    this.responseTimeout = const Duration(seconds: 30),
  });

  final Duration connectTimeout;
  final Duration idleTimeout;
  final Duration responseTimeout;

  Future<int> send(
    Uri uri,
    RandomAccessFile source, {
    required int size,
    required int start,
    required int end,
    required void Function(int sent) progress,
    void Function()? onBodySent,
    required Duration remaining,
  }) async {
    var sent = start;
    TikTokException failure(String code) =>
        TikTokException(code, mayHaveSentBody: sent == end);
    if (remaining <= Duration.zero) throw failure('upload_expired');

    final client = HttpClient()..connectionTimeout = connectTimeout;
    HttpClientRequest? inFlight;
    final timeout = Completer<Never>();
    final expiry = Timer(remaining, () {
      timeout.completeError(failure('upload_expired'));
    });
    Timer? watchdog;
    var stopped = false;

    // A paused stream cannot detect its own timeout. Keep this timer running
    // even when the socket stops consuming the file.
    void arm(Duration limit) {
      watchdog?.cancel();
      watchdog = Timer(limit, () {
        timeout.completeError(failure('upload_timeout'));
      });
    }

    Future<T> waitFor<T>(Future<T> operation, Duration limit) {
      arm(limit);
      return Future.any<T>([operation, timeout.future]);
    }

    Stream<List<int>> body() async* {
      while (!stopped && sent < end) {
        final bytes = await source.read(min(end - sent, 64 * 1024));
        if (stopped) return;
        if (bytes.isEmpty) throw failure('file_changed');
        sent += bytes.length;
        arm(idleTimeout);
        progress(sent);
        yield bytes;
      }
    }

    try {
      await waitFor(source.setPosition(start), idleTimeout);
      final request = await waitFor(client.putUrl(uri), connectTimeout);
      inFlight = request;
      request
        ..followRedirects = false
        ..contentLength = end - start
        ..bufferOutput = false;
      request.headers
        ..contentType = ContentType('video', 'mp4')
        ..set(HttpHeaders.contentRangeHeader, 'bytes $start-${end - 1}/$size');
      await waitFor(request.addStream(body()), idleTimeout);
      onBodySent?.call();
      final response = await waitFor(request.close(), responseTimeout);
      // Only the status matters. Closing this dedicated client discards the
      // response body even if the server never finishes sending it.
      inFlight = null;
      return response.statusCode;
    } on TikTokException {
      rethrow;
    } on FileSystemException {
      throw failure('file_changed');
    } on TimeoutException {
      throw failure('upload_timeout');
    } catch (_) {
      throw failure('network_error');
    } finally {
      stopped = true;
      watchdog?.cancel();
      expiry.cancel();
      inFlight?.abort();
      client.close(force: true);
    }
  }
}
