import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/src/ice/gather.dart';
import 'package:pam_punk_webrtc/src/ice/turn.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _host = InternetAddress.loopbackIPv4;
const _url = 'turns:relay.example:5349?transport=udp';
const _timeout = Duration(seconds: 2);

/// In-memory records exercise the adapter boundary, not a DTLS handshake.
final class _Records implements StunDtlsTransport {
  _Records({
    this.verifiedServerName = 'relay.example',
    int port = 5349,
    InternetAddress? bind,
  }) : remote = (address: _host, port: port),
       local = (address: bind ?? _host, port: 51000);
  @override
  final String verifiedServerName;
  @override
  final StunAddress remote;
  @override
  final StunAddress local;
  final input = StreamController<Uint8List>();
  final output = StreamController<Uint8List>();

  @override
  Stream<Uint8List> get packets => input.stream;
  @override
  void send(Uint8List bytes) => output.add(bytes);
  @override
  Future<void> close() async {
    unawaited(output.close());
    unawaited(input.close());
  }
}

Future<TurnTransport> _allocate({
  StunDtlsDialer? dial,
  Future<void>? cancelled,
}) => TurnTransport.allocate(
  bindAddress: _host,
  server: _host,
  serverPort: 5349,
  username: 'alice',
  password: 'secret',
  url: StunUri.parse(_url),
  timeout: _timeout,
  dtlsDialer: dial,
  cancelled: cancelled,
);

void main() {
  test(
    'secure UDP TURN rejects a missing provider without sending anything',
    () async {
      expect(
        () => IceServer(urls: [_url], username: 'alice', credential: 'secret'),
        throwsUnsupportedError,
      );
      await expectLater(_allocate(), throwsUnsupportedError);
    },
  );

  test('reject wrong DTLS identity, port or local interface before TURN credentials', () async {
    for (final records in [
      _Records(verifiedServerName: 'another.example'),
      _Records(port: 3478),
      _Records(bind: InternetAddress('192.0.2.10')),
    ]) {
      final writes = records.output.stream.toList();
      await expectLater(
        _allocate(dial: (_) async => records),
        throwsA(isA<HandshakeException>()),
      );
      expect(records.input.isClosed, isTrue);
      expect(await writes, isEmpty);
    }
  });

  test('cancelling a DTLS handshake disposes late results', () async {
    final cancel = Completer<void>();
    final future = Completer<StunDtlsTransport>();
    final request = Completer<StunDtlsRequest>();
    final allocating = _allocate(
      cancelled: cancel.future,
      dial: (r) {
        request.complete(r);
        return future.future;
      },
    );
    final checked = expectLater(allocating, throwsA(isA<SocketException>()));
    final started = await request.future;
    cancel.complete();
    await checked;
    await started.cancelled.timeout(_timeout);
    final records = _Records();
    future.complete(records);
    await Future<void>.delayed(Duration.zero);
    expect(records.input.isClosed, isTrue);
  });

  test('relay gathering authenticates TURN and preserves ChannelData over injected DTLS', () async {
    final records = _Records();
    final server = IceServer(
      urls: [_url],
      username: 'alice',
      credential: 'secret',
      dtlsDialer: (request) async {
        expect(request.uri.host, 'relay.example');
        expect(request.uri.password, isNull);
        expect(request.serverAddress, _host);
        expect(request.bindAddress, _host);
        return records;
      },
    );
    final response = Completer<Uint8List>();
    final config = WebRtcConfiguration(
      iceServers: [server],
      bindAddresses: [_host],
      iceTransportPolicy: IceTransportPolicy.relay,
      gatherTimeout: _timeout,
    );
    final gatherer = IceGatherer(
      config,
      (_, bytes, ip, port) {
        expect(ip, _host);
        expect(port, 51515);
        response.complete(bytes);
      },
      (_, error) => fail(error.toString()),
      lookup: (host) async => [_host],
    );
    addTearDown(gatherer.close);
    final key = StunMessage.longTermKey('alice', 'realm', 'secret');
    final first = Completer<void>();
    final deleted = Completer<void>();
    final subscription = records.output.stream.listen((data) {
      if (data.first & 0xc0 == 0x40) {
        expect(data, [0x40, 0, 0, 3, 4, 5, 6]);
        records.input.add(data);
        return;
      }
      final message = StunMessage.decode(data);
      expect(message.checkFingerprint(), isTrue);
      if (message.method == StunMethod.allocate && message.username == null) {
        records.input.add(
          message
              .error(
                401,
                attributes: [
                  StunAttribute.realm('realm'),
                  StunAttribute.nonce('nonce'),
                ],
              )
              .bytes,
        );
        return;
      }
      if (message.method == StunMethod.send) {
        expect(message.get(StunAttr.data), [1, 2, 3]);
        first.complete();
        return;
      }
      expect(message.checkIntegrityKey(key), isTrue);
      expect(message.username, 'alice');
      if (message.method == StunMethod.refresh) {
        expect(message.uint32(StunAttr.lifetime), 0);
        deleted.complete();
        return;
      }
      records.input.add(
        message
            .reply(
              integrityKey: key,
              attributes: [
                if (message.method == StunMethod.allocate) ...[
                  StunAttribute.address(
                    StunAttr.xorRelayedAddress,
                    _host,
                    50000,
                    transactionId: message.transactionId,
                  ),
                  StunAttribute.uint32(StunAttr.lifetime, 1200),
                ],
              ],
            )
            .bytes,
      );
    });
    addTearDown(subscription.cancel);

    final relay = (await gatherer.gather()).single;
    expect(relay.type, IceCandidateType.relay);
    expect(relay.port, 50000);
    expect(
      relay.priority,
      IceCandidate.priorityFor(
        IceCandidateType.relay,
        localPreference: IceCandidate.localPreferenceFor(
          _host,
          relayProtocol: 'dtls',
        ),
      ),
    );
    final transport = gatherer.routes.single.transport;
    transport.send(Uint8List.fromList([1, 2, 3]), _host, 51515);
    await first.future.timeout(_timeout);
    await Future<void>.delayed(Duration.zero);
    transport.send(Uint8List.fromList([4, 5, 6]), _host, 51515);
    expect(await response.future.timeout(_timeout), [4, 5, 6]);
    await gatherer.close();
    await deleted.future.timeout(_timeout);
    expect(records.input.isClosed, isTrue);
  });
}
