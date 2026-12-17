import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

// Model two port mappings on real UDP sockets. Each peer only sees the
// other mapping. The first unauthenticated STUN request discovers the port.
final _ip = InternetAddress.loopbackIPv4;

final class _Mapping {
  _Mapping(this.socket);
  final RawDatagramSocket socket;
  int? privatePort;
  bool drop = false;
  final received = Completer<Uint8List>();

  late final agent = IceAgent(
    configuration: WebRtcConfiguration(
      bindAddresses: [_ip],
      iceServers: [
        IceServer(urls: ['stun:127.0.0.1:${socket.port}']),
      ],
      connectionTimeout: const Duration(seconds: 5),
    ),
    onDatagram: received.complete,
  );

  static Future<_Mapping> bind() async {
    final socket = await RawDatagramSocket.bind(_ip, 0, reuseAddress: false);
    socket.writeEventsEnabled = false;
    addTearDown(socket.close);
    final mapping = _Mapping(socket);
    addTearDown(mapping.agent.close);
    return mapping;
  }

  Future<IceCandidate> gather(_Mapping other) async {
    socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      for (
        var packet = socket.receive();
        packet != null;
        packet = socket.receive()
      ) {
        if (drop) continue;
        if (privatePort == null) {
          final request = StunMessage.decode(packet.data);
          expect(request.isBindingRequest, isTrue);
          expect(request.username, isNull);
          privatePort = packet.port;
          socket.send(
            request.success(_ip, socket.port).bytes,
            _ip,
            packet.port,
          );
        } else if (packet.port == other.privatePort) {
          other.socket.send(packet.data, _ip, privatePort!);
        }
      }
    });
    final candidates = await agent.gather();
    return candidates.singleWhere((c) => c.type == IceCandidateType.srflx);
  }
}

Future<(_Mapping, _Mapping)> _connect() async {
  final left = await _Mapping.bind();
  final right = await _Mapping.bind();
  final publicLeft = await left.gather(right);
  await right.gather(left);
  left.agent.start(
    remoteUfrag: right.agent.ufrag,
    remotePassword: right.agent.password,
    candidates: const [],
    role: IceRole.controlling,
  );
  right.agent.start(
    remoteUfrag: left.agent.ufrag,
    remotePassword: left.agent.password,
    candidates: [publicLeft],
  );
  final a = await left.agent.connected;
  final b = await right.agent.connected;
  expect(a.local.type, IceCandidateType.srflx);
  expect(b.local.type, IceCandidateType.srflx);
  expect(a.remote.type, IceCandidateType.prflx);
  expect(b.remote.type, IceCandidateType.srflx);
  expect(a.remote.port, right.socket.port);
  expect(b.remote.port, left.socket.port);
  return (left, right);
}

void main() {
  test(
    'two port mappings support nomination and bidirectional payloads',
    () async {
      final (left, right) = await _connect();
      left.agent.send(Uint8List.fromList([22, 11]));
      right.agent.send(Uint8List.fromList([23, 33]));
      expect(await left.received.future, [23, 33]);
      expect(await right.received.future, [22, 11]);
    },
  );

  if (Platform.environment['ICE_LONG_TESTS'] == '1') {
    test('consent is refreshed and traffic stops after a lost path', () async {
      final (left, right) = await _connect();
      final deadline = Stopwatch()..start();
      while (left.agent.consentResponses == 0 ||
          right.agent.consentResponses == 0) {
        if (deadline.elapsed.inSeconds > 8) fail('No consent response');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final states = <IceConnectionState>[];
      final subscription = left.agent.states.listen(states.add);
      addTearDown(subscription.cancel);
      final failed = left.agent.states.firstWhere(
        (s) => s == IceConnectionState.failed,
      );
      left.drop = right.drop = true;
      await failed;
      expect(deadline.elapsed.inSeconds, greaterThanOrEqualTo(34));
      expect(states, contains(IceConnectionState.disconnected));
      expect(() => left.agent.send(Uint8List(1)), throwsStateError);
    }, timeout: const Timeout(Duration(seconds: 50)));
  }
}
