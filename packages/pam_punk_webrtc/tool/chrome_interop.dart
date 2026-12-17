// Local Dart-to-Chrome smoke test. The HTTP server only hosts the receiver,
// exchanges SDP and collects diagnostics. It has no file download endpoint.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

import 'harness_ice.dart';
import 'harness_sctp.dart';
import 'transfer.dart';

Future<void> main(List<String> arguments) async {
  try {
    final args = arguments.toList();
    final tcp = args.isNotEmpty && args.last == '--tcp';
    if (tcp) args.removeLast();
    final transport = harnessRelay(args);
    final relay = transport != null;
    if (tcp && relay) throw ArgumentError('Select a single transport');
    final address = await harnessAddress(args);
    if (args.length != 3 ||
        args[1] != '--file' ||
        (relay && !address.isLoopback)) {
      stderr.writeln(
        'Usage: chrome_interop <chrome-executable> --file path.mp4 [--interface IPv4|auto] [--tcp | --relay | --relay-tcp]',
      );
      exitCode = 64;
      return;
    }
    final pion = Platform.environment['PION_INTEROP'];
    if (relay && pion == null) {
      throw ArgumentError('Set PION_INTEROP for the isolated TURN relay');
    }
    Future<Map<String, Object?>> run(WebRtcConfiguration configuration) =>
        runChrome(
          configuration: configuration,
          chrome: args.first,
          file: File(args.last),
          receiver: File.fromUri(
            Platform.script.resolve('../tool/chrome/receiver.js'),
          ),
        );
    final result = relay
        ? await withPionTurn(pion!, run, transport: transport)
        : await run(
            WebRtcConfiguration(
              bindAddresses: [address],
              networkTypes: tcp ? {IceNetworkType.tcp4} : {IceNetworkType.udp4},
              tcpType: tcp ? IceTcpType.passive : null,
            ),
          );
    stdout.writeln(jsonEncode(result));
  } catch (error) {
    stderr.writeln('Dart to Chrome: $error');
    exitCode = 1;
  }
}

typedef _Json = Map<String, dynamic>;

Future<Map<String, Object?>> runChrome({
  WebRtcConfiguration? configuration,
  required String chrome,
  required File file,
  required File receiver,
}) async {
  final size = await file.length();
  checkTransferSize(size);
  final script = await receiver.readAsString();
  final session = _Session(
    configuration ??
        WebRtcConfiguration(bindAddresses: [InternetAddress.loopbackIPv4]),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  final origin = 'http://127.0.0.1:${server.port}';
  final random = Random.secure();
  final path =
      '/${base64Url.encode(List.generate(24, (_) => random.nextInt(256)))}/';
  server.listen(
    (r) => session.handle(r, origin, path, script),
    onError: session.fail,
  );
  final timer = Stopwatch()..start();
  Directory? profile;
  Process? browser;
  try {
    profile = await Directory.systemTemp.createTemp('pam-webrtc-');
    browser = await Process.start(File(chrome).absolute.path, [
      '--user-data-dir=${profile.path}',
      '--headless',
      '--no-first-run',
      '--no-default-browser-check',
      '--disable-background-networking',
      '--disable-extensions',
      '--disable-sync',
      '--mute-audio',
      '$origin$path',
    ]);
    unawaited(browser.stdout.drain<void>());
    unawaited(browser.stderr.drain<void>());
    unawaited(
      browser.exitCode.then((code) {
        session.fail(StateError('Chrome exited early ($code)'));
      }),
    );
    return await session.run(file, size, timer);
  } finally {
    await session.close();
    await server.close(force: true);
    if (browser != null) {
      browser.kill();
      await browser.exitCode;
    }
    if (profile != null) await _removeProfile(profile);
  }
}

// Windows can retain file locks briefly while Chrome's child processes exit.
Future<void> _removeProfile(Directory profile) async {
  for (var i = 0; i < 20; i++) {
    try {
      if (await profile.exists()) await profile.delete(recursive: true);
      return;
    } on FileSystemException {
      if (i == 19) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

final class _Session {
  final WebRtcPeer _peer;
  final _result = Completer<_Json>();
  final _failure = Completer<Never>();
  bool _offered = false;
  bool _closed = false;
  String _stage = 'loading receiver';

  _Session(WebRtcConfiguration configuration)
    : _peer = WebRtcPeer(configuration: configuration) {
    _failure.future.ignore();
  }

  void fail(Object error) {
    if (!_closed && !_failure.isCompleted) _failure.completeError(error);
  }

  Future<Map<String, Object?>> run(File file, int size, Stopwatch timer) {
    return Future.any([_transfer(file, size, timer), _failure.future]).timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        throw TimeoutException('Chrome transfer timed out during $_stage');
      },
    );
  }

  Future<Map<String, Object?>> _transfer(
    File file,
    int size,
    Stopwatch timer,
  ) async {
    final DataChannel channel;
    try {
      channel = await _peer.connected;
    } on TimeoutException {
      throw TimeoutException('Connection timed out during $_stage');
    }
    final opened = timer.elapsedMilliseconds;
    final input = await file.open();
    final Report sent;
    try {
      sent = await sendFile(channel, size, input);
    } finally {
      await input.close();
    }
    final sctp = describeSctp(_peer);
    final received = await _result.future;
    if (received['bytes'] != sent.bytes ||
        received['chunks'] != sent.chunks ||
        received['sha256'] != sent.sha256) {
      throw StateError('Browser report does not match the DataChannel receipt');
    }
    final ice = describeIce(_peer);
    await _peer.shutdown();
    return {
      'sender': 'dart',
      'receiver': 'chrome',
      'ice': ice,
      'sctp': sctp,
      'bytes': sent.bytes,
      'chunks': sent.chunks,
      'sha256': sent.sha256,
      'width': received['width'],
      'height': received['height'],
      'duration': received['duration'],
      'pair': received['pair'],
      'openedMs': opened,
      'elapsedMs': timer.elapsedMilliseconds,
    };
  }

  Future<void> handle(
    HttpRequest request,
    String origin,
    String path,
    String script,
  ) async {
    final response = request.response;
    response.headers
      ..set('Cache-Control', 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set(
        'Content-Security-Policy',
        "default-src 'none'; script-src 'self'; connect-src 'self'; media-src blob:; frame-ancestors 'none'",
      );
    try {
      final route = request.uri.path;
      if (request.headers.value('host') != Uri.parse(origin).authority) {
        response.statusCode = 403;
      } else if (request.method == 'GET' && route == path) {
        response.headers.contentType = ContentType.html;
        response.write(
          '<!doctype html><title>WebRTC test</title><script src="receiver.js"></script>',
        );
      } else if (request.method == 'GET' && route == '${path}receiver.js') {
        response.headers.contentType = ContentType(
          'application',
          'javascript',
          charset: 'utf-8',
        );
        response.write('$script\n$_bootstrap');
      } else if (request.method == 'POST' &&
          route == '${path}signal' &&
          request.headers.value('origin') == origin &&
          request.headers.contentType?.mimeType == 'application/json') {
        final body = BytesBuilder(copy: false);
        await for (final part in request) {
          if (body.length + part.length > 65536) {
            throw const FormatException('Signal too large');
          }
          body.add(part);
        }
        final signal = jsonDecode(utf8.decode(body.takeBytes())) as _Json;
        final reply = await _signal(signal);
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(reply));
      } else {
        response.statusCode = 404;
      }
    } catch (error) {
      response.statusCode = 400;
      fail(error);
    } finally {
      await response.close().catchError((Object error) => fail(error));
    }
  }

  Future<_Json> _signal(_Json signal) async {
    switch (signal['type']) {
      case 'configuration' when !_offered:
        final config = _peer.configuration;
        final relay = config.iceTransportPolicy == IceTransportPolicy.relay;
        return {
          'iceTransportPolicy': relay ? 'relay' : 'all',
          'iceServers': [
            if (relay)
              for (final server in config.iceServers)
                {
                  'urls': server.urls.map((u) => u.toString()).toList(),
                  'username': server.username,
                  'credential': server.credential,
                },
          ],
        };
      case 'offer' when !_offered:
        _offered = true;
        _stage = 'SDP';
        final answer = await _peer.answer(
          signal['sdp'] as String,
          negotiatedChannelId: 0,
        );
        _stage = 'ICE';
        return {'type': 'answer', 'sdp': answer};
      case 'state':
        _stage = signal['state'] as String;
      case 'report' when _offered && !_result.isCompleted:
        _result.complete(signal['result'] as _Json);
      case 'error':
        fail(StateError('Chrome ($_stage): ${signal["message"]}'));
      default:
        throw const FormatException('Unexpected browser signal');
    }
    return {};
  }

  Future<void> close() {
    _closed = true;
    return _peer.close();
  }
}

const _bootstrap = r'''
async function signal(message) {
  const response = await fetch("signal", {
    method: "POST", headers: {"Content-Type": "application/json"},
    body: JSON.stringify(message),
  });
  if (!response.ok) throw new Error("Signaling failed");
  return response.json();
}
runReceiver(signal).then(
  result => signal({type: "report", result}),
  error => signal({type: "error", message: String(error)}),
);
''';
