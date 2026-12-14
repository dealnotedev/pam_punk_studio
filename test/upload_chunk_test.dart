import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio/src/tiktok/exception.dart';
import 'package:pam_punk_studio/src/tiktok/upload_chunk.dart';

void main() {
  testWidgets('progress renews the idle limit and headers finish the PUT', (
    tester,
  ) async {
    final client = _Client();
    client.request.pace = const Duration(seconds: 35);
    final result = await _send(tester, client, seconds: 105);
    expect(result, HttpStatus.partialContent);
    expect(client.request.followRedirects, isFalse);
    expect(client.request.bufferOutput, isFalse);
    expect(client.request.contentLength, 5);
    expect(client.request.headers.contentType?.mimeType, 'video/mp4');
    expect(client.request.headers.range, 'bytes 4-8/12');
    expect(client.request.bytes, [4, 5, 6, 7, 8]);
    expect(client.progress, [6, 8, 9]);
    expect(client.request.aborted, isFalse);
  });

  testWidgets('a stalled connection cannot start a late upload', (
    tester,
  ) async {
    final client = _Client()..connecting = Completer<HttpClientRequest>();
    final result = await _send(tester, client, seconds: 12);
    expect(result, _failure('upload_timeout', sent: false));
    client.connecting!.complete(client.request);
    await tester.pump();
    expect(client.connectionTimeout, const Duration(seconds: 12));
    expect(client.request.bytes, isEmpty);
  });

  testWidgets('a connection failure dispatches no body', (tester) async {
    final client = _Client()..offline = true;
    final result = await _send(tester, client);
    expect(result, _failure('network_error', sent: false));
    expect(client.progress, isEmpty);
  });

  testWidgets('a paused socket aborts without reading the rest of the clip', (
    tester,
  ) async {
    final client = _Client();
    client.request.pause = Completer<void>();
    final result = await _send(tester, client, seconds: 45);
    expect(result, _failure('upload_timeout', sent: false));
    expect(client.request.aborted, isTrue);
    client.request.pause!.complete();
    await tester.pump();
    expect(client.progress, [6]);
    expect(client.request.bytes, [4, 5]);
    expect(client.request.closeCalls, 0);
  });

  testWidgets('a missing response leaves delivery uncertain', (tester) async {
    final client = _Client();
    client.request.response = Completer<HttpClientResponse>();
    final result = await _send(tester, client, seconds: 30);
    expect(result, _failure('upload_timeout', sent: true));
    expect(client.request.aborted, isTrue);
    expect(client.request.closeCalls, 1);
    client.request.response!.completeError(const SocketException('Late error'));
    await tester.pump();
  });

  testWidgets('a stalled final write may already have delivered every byte', (
    tester,
  ) async {
    final client = _Client();
    client.request
      ..pause = Completer<void>()
      ..pauseAfter = 5;
    final result = await _send(tester, client, seconds: 45);
    expect(result, _failure('upload_timeout', sent: true));
    expect(client.progress.last, 9);
    client.request.pause!.complete();
    await tester.pump();
    expect(client.request.closeCalls, 0);
  });

  testWidgets('a lost response hides the URL and preserves uncertainty', (
    tester,
  ) async {
    final client = _Client();
    client.request.loseResponse = true;
    final result = await _send(tester, client);
    expect(result, _failure('network_error', sent: true));
    expect(result.toString(), isNot(contains('signed-token')));
  });

  testWidgets('the signed URL can expire despite steady progress', (
    tester,
  ) async {
    final client = _Client();
    client.request.pace = const Duration(seconds: 35);
    final result = await _send(
      tester,
      client,
      seconds: 60,
      remaining: const Duration(seconds: 60),
    );
    expect(result, _failure('upload_expired', sent: false));
    await tester.pump(const Duration(seconds: 35));
    expect(client.progress, [6, 8]);
    expect(client.request.aborted, isTrue);
  });

  testWidgets('early EOF cannot deliver a complete body', (tester) async {
    final client = _Client()..file.lengthLimit = 6;
    final result = await _send(tester, client);
    expect(result, _failure('file_changed', sent: false));
    expect(client.request.aborted, isTrue);
  });
}

Matcher _failure(String code, {required bool sent}) => isA<TikTokException>()
    .having((e) => e.code, 'code', code)
    .having((e) => e.mayHaveSentBody, 'mayHaveSentBody', sent);

Future<Object> _send(
  WidgetTester tester,
  _Client client, {
  int seconds = 0,
  Duration remaining = const Duration(hours: 1),
}) async {
  final operation = HttpOverrides.runZoned(
    () => const UploadChunk().send(
      Uri.parse('https://example.invalid/video/?id=signed-token'),
      client.file,
      size: 12,
      start: 4,
      end: 9,
      progress: client.progress.add,
      remaining: remaining,
    ),
    createHttpClient: (_) => client,
  ).then<Object>((status) => status, onError: (Object error) => error);
  await tester.pump();
  await tester.pump(Duration(seconds: seconds));
  expect(client.closed, isTrue);
  return operation;
}

class _Client extends Fake implements HttpClient {
  final file = _File();
  final request = _Request();
  final progress = <int>[];
  Completer<HttpClientRequest>? connecting;
  bool offline = false;
  bool closed = false;

  @override
  Duration? connectionTimeout;

  @override
  Future<HttpClientRequest> putUrl(Uri url) {
    if (offline) throw const SocketException('Offline');
    return connecting?.future ?? Future.value(request);
  }

  @override
  void close({bool force = false}) => closed = force;
}

class _File extends Fake implements RandomAccessFile {
  late int offset;
  int lengthLimit = 12;

  @override
  Future<RandomAccessFile> setPosition(int position) async {
    offset = position;
    return this;
  }

  @override
  Future<Uint8List> read(int count) async {
    final length = min(min(count, 2), lengthLimit - offset);
    return Uint8List.fromList(List.generate(length, (_) => offset++));
  }
}

class _Request extends Fake implements HttpClientRequest {
  final bytes = <int>[];
  Duration pace = Duration.zero;
  Completer<void>? pause;
  int pauseAfter = 2;
  Completer<HttpClientResponse>? response;
  bool loseResponse = false;
  bool aborted = false;
  int closeCalls = 0;
  @override
  final _Headers headers = _Headers();
  @override
  bool bufferOutput = true;
  @override
  bool followRedirects = true;
  @override
  int contentLength = 0;

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      bytes.addAll(chunk);
      if (pause case final gate? when bytes.length == pauseAfter) {
        await gate.future;
      }
      if (pace > Duration.zero) await Future<void>.delayed(pace);
    }
  }

  @override
  Future<HttpClientResponse> close() async {
    closeCalls++;
    if (loseResponse) throw const SocketException('Lost signed-token');
    if (response case final reply?) return reply.future;
    return _Response();
  }

  @override
  void abort([Object? exception, StackTrace? stackTrace]) => aborted = true;
}

class _Headers extends Fake implements HttpHeaders {
  @override
  ContentType? contentType;
  Object? range;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {
    if (name == HttpHeaders.contentRangeHeader) range = value;
  }
}

class _Response extends Fake implements HttpClientResponse {
  @override
  int get statusCode => HttpStatus.partialContent;
}
