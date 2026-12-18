import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

import 'failure.dart';

const defaultOrigin = String.fromEnvironment(
  'PAM_TRANSFER_ORIGIN',
  defaultValue: 'https://dealnote.dev',
);

Uri parseOrigin(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.port < 1 ||
      uri.port > 65535 ||
      !(uri.scheme == 'https' ||
          (uri.scheme == 'http' && uri.host == '127.0.0.1' && uri.hasPort)) ||
      uri.origin != value) {
    throw const FormatException(
      'Expected an HTTPS origin or HTTP on 127.0.0.1 with a port.',
    );
  }
  return uri;
}

typedef Invitation = ({String url, Duration lifetime});
typedef Offer = ({String sdp, List<IceServer> servers});

const _invalid = TransferException(
  TransferFailure.signaling,
  'Invalid signaling response.',
);
const _lost = TransferException(
  TransferFailure.signaling,
  'Signaling connection closed.',
);
const _limit = 32 * 1024;

// Match the signaling server's flat, numeric-only receiver report schema.
const _statsKeys = {
  'ms',
  'phase',
  'available',
  'ice',
  'dtls',
  'sctp',
  'channel',
  'local',
  'remote',
  'protocol',
  'switches',
  'selected',
  'pairIn',
  'pairOut',
  'packetsIn',
  'packetsOut',
  'checksIn',
  'checksOut',
  'repliesIn',
  'repliesOut',
  'transportIn',
  'transportOut',
  'messagesIn',
  'messagesOut',
  'dataIn',
  'dataOut',
  'ready',
  'clipBytes',
  'buffered',
  'rttMs',
  'retransmits',
  'unacked',
  'cwnd',
  'rwnd',
  'visibility',
};

// WebSocket.connect uses openUrl for its HTTP upgrade. Do not follow an HTTP
// redirect to a different signaling endpoint or downgrade the TLS connection.
final class _UpgradeClient implements HttpClient {
  final _client = HttpClient()..connectionTimeout = const Duration(seconds: 10);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = await _client.openUrl(method, url);
    return request..followRedirects = false;
  }

  @override
  void close({bool force = false}) => _client.close(force: force);

  @override
  Never noSuchMethod(Invocation invocation) =>
      throw UnsupportedError('Expected a WebSocket upgrade.');
}

/// Only diagnostic invitations keep the socket open after pairing.
final class Signaling {
  Signaling(this.origin, {this.onReceiverStats});

  final Uri origin;
  final void Function(Map<String, int>)? onReceiverStats;
  final _client = _UpgradeClient();
  WebSocket? _socket;
  StreamIterator<dynamic>? _messages;
  Future<bool>? _reading;
  bool _closed = false;
  bool _receivingStats = false;

  Future<Invitation> create() async {
    final endpoint = origin.replace(
      scheme: origin.scheme == 'https' ? 'wss' : 'ws',
      path: '/v1/transfers/connect',
    );
    final socket = await WebSocket.connect(
      endpoint.toString(),
      customClient: _client,
      compression: CompressionOptions.compressionOff,
    );
    if (_closed) {
      unawaited(socket.close());
      throw _lost;
    }
    _socket = socket;
    _messages = StreamIterator(socket);
    final stats = onReceiverStats != null;
    socket.add(
      stats
          ? '{"type":"createStats","version":1}'
          : '{"type":"create","version":1}',
    );
    final created = await _read('created');
    final ticket = created['ticket'];
    final seconds = created['expiresIn'];
    // A 32-byte unpadded base64url ticket has two unused low bits in its last digit.
    if (ticket is! String ||
        ticket.length != 43 ||
        !RegExp(r'^[A-Za-z0-9_-]{42}[AEIMQUYcgkosw048]$').hasMatch(ticket) ||
        seconds is! int ||
        seconds < 1 ||
        seconds > 120) {
      throw _invalid;
    }
    final fragment = stats ? '$ticket.stats' : ticket;
    return (
      url: origin.replace(path: '/receive/', fragment: fragment).toString(),
      lifetime: Duration(seconds: seconds),
    );
  }

  Future<Offer> offer() async {
    final frame = await _read('offer');
    final sdp = frame['sdp'];
    final servers = frame['iceServers'] ?? const [];
    if (sdp is! String ||
        !sdp.startsWith('v=0') ||
        servers is! List ||
        servers.length > 16) {
      throw _invalid;
    }
    try {
      return (
        sdp: sdp,
        servers: [
          for (final server in servers)
            IceServer(
              urls: List<String>.from(server['urls'] as List),
              username: server['username'] as String?,
              credential: server['credential'] as String?,
            ),
        ],
      );
    } catch (_) {
      // Parse failures may contain server credentials or host addresses.
      throw _invalid;
    }
  }

  Future<void> answer(String sdp, {required Future<void> channelReady}) async {
    final data = jsonEncode({'type': 'answer', 'sdp': sdp});
    if (utf8.encode(data).length > _limit) {
      throw const TransferException(
        TransferFailure.signaling,
        'The session description is too large.',
      );
    }
    _socket!.add(data);
    // The browser may already have applied our answer and completed the
    // authenticated handshake when the last signaling response is lost.
    var ready = false;
    channelReady.then((_) => ready = true).ignore();
    try {
      final paired = await _read('paired').timeout(const Duration(seconds: 30));
      final report = onReceiverStats;
      if (!_closed && report != null && paired['stats'] == true) {
        _receivingStats = true;
        _receiveStats(report).ignore();
        return;
      }
    } on TransferException catch (error) {
      if (!ready || !identical(error, _lost)) rethrow;
    } on IOException {
      if (!ready) rethrow;
    } on TimeoutException {
      if (!ready) rethrow;
    }
    await close();
  }

  Future<void> _receiveStats(void Function(Map<String, int>) report) async {
    try {
      for (var i = 0; i < 48 && !_closed; i++) {
        final frame = await _read('stats');
        final sample = frame['sample'];
        if (_closed ||
            frame.length != 2 ||
            sample is! Map<String, dynamic> ||
            sample.isEmpty) {
          return;
        }
        final counters = <String, int>{};
        for (final entry in sample.entries) {
          final value = entry.value;
          if (!_statsKeys.contains(entry.key) ||
              value is! int ||
              value < 0 ||
              value > 0x7fffffff) {
            return;
          }
          counters[entry.key] = value;
        }
        report(counters);
      }
    } catch (_) {
      // Diagnostic transport and sink failures never interrupt file delivery.
    } finally {
      await close();
    }
  }

  Future<Map<String, dynamic>> _read(String type) async {
    final messages = _messages!;
    final next = _reading = messages.moveNext();
    if (!await next) throw _lost;
    final raw = messages.current;
    if (raw is! String ||
        raw.length > _limit ||
        utf8.encode(raw).length > _limit) {
      throw _invalid;
    }
    final dynamic frame;
    try {
      frame = jsonDecode(raw);
    } on FormatException {
      throw _invalid;
    }
    if (frame is! Map<String, dynamic>) throw _invalid;
    if (frame['type'] == 'cancel') {
      throw const TransferException(
        TransferFailure.cancelled,
        'Pairing cancelled.',
      );
    }
    if (frame['type'] == 'error') {
      if (frame['code'] == 'disconnected') throw _lost;
      if (frame['code'] == 'expired') throw expired;
      throw TransferException(
        TransferFailure.signaling,
        switch (frame['code']) {
          'busy' => 'Signaling is busy. Try again later.',
          'timeout' => 'Pairing timed out.',
          _ => 'Pairing failed.',
        },
      );
    }
    if (frame['type'] != type) throw _invalid;
    return frame;
  }

  Future<void> _finish(WebSocket socket) async {
    await socket.close(WebSocketStatus.normalClosure);
    // close() flushes the outbound frame. Let the iterator consume the
    // peer's close frame too, or Dart's close timer keeps the worker alive.
    // Cancellation can race a read that is still waiting for the offer.
    await _reading;
    while (await _messages!.moveNext()) {
      // Ignore in-flight replies after shutdown.
    }
  }

  Future<void> close({bool cancel = false}) async {
    if (_closed) return;
    _closed = true;
    final socket = _socket;
    try {
      if (socket != null) {
        if (cancel && !_receivingStats && socket.readyState == WebSocket.open) {
          socket.add('{"type":"cancel"}');
        }
        await _finish(socket).timeout(const Duration(seconds: 2));
      }
    } catch (_) {
      // A paired phone no longer needs signaling.
    } finally {
      _client.close(force: true);
      await _messages?.cancel();
    }
  }
}
