import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/src/ice/transport.dart' show UdpTransport;
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

const _timeout = Duration(seconds: 3);
final _ip = InternetAddress.loopbackIPv4;

final class _Peer {
  _Peer(this.socket) {
    socket.listen((bytes, address, port) {
      received++;
      _incoming.add(Datagram(bytes, address, port));
    }, _incoming.addError);
  }
  final UdpTransport socket;
  final _incoming = StreamController<Datagram>();
  late final _packets = StreamIterator(_incoming.stream);
  int received = 0;
  int get port => socket.port;

  Future<Datagram> read() async {
    expect(await _packets.moveNext().timeout(_timeout), isTrue);
    return _packets.current;
  }

  void send(Uint8List bytes, IceUdpMux mux) =>
      socket.send(bytes, socket.address, mux.port);

  Future<void> close() async {
    await socket.close();
    await _packets.cancel();
    unawaited(_incoming.close());
  }
}

Future<_Peer> _peer([InternetAddress? ip]) async {
  final result = _Peer(await UdpTransport.bind(ip ?? _ip));
  addTearDown(result.close);
  return result;
}

Future<IceUdpMux> _mux({
  Duration ttl = const Duration(seconds: 25),
  PacketHandler? unhandled,
}) async {
  final result = await IceUdpMux.bind(
    _ip,
    xorMappedAddressCacheTtl: ttl,
    onUnhandledPacket: unhandled,
  );
  addTearDown(result.close);
  return result;
}

void main() {
  test(
    'The second agent reuses a completed mapping after the first agent closes',
    () async {
      final server = await _peer();
      final mux = await _mux();
      IceAgent agent() {
        final value = IceAgent(
          configuration: WebRtcConfiguration(
            bindAddresses: [_ip],
            networkTypes: {IceNetworkType.udp4},
            udpMuxes: [mux],
            iceServers: [
              IceServer(urls: ['stun:127.0.0.1:${server.port}']),
            ],
          ),
          onDatagram: (_) => fail('STUN reached application data'),
        );
        addTearDown(value.close);
        return value;
      }

      final a = agent();
      final b = agent();
      final gathering = a.gather();
      final request = await server.read();
      expect(request.port, mux.port);
      final port = mux.port == 17001 ? 17002 : 17001;
      server.send(
        StunMessage.decode(request.data).success(_ip, port).bytes,
        mux,
      );
      expect((await gathering).last.port, port);
      await a.close();
      final candidates = await b.gather().timeout(_timeout);
      expect(candidates.map((c) => c.type), [
        IceCandidateType.host,
        IceCandidateType.srflx,
      ]);
      expect(candidates.last.port, port);
      expect(server.received, 1);
      expect(b.gatheringErrors, isEmpty);
    },
  );

  test('A mapping expires from successful completion and is scoped to the STUN endpoint', () async {
    const ttl = Duration(milliseconds: 100);
    final mux = await _mux(ttl: ttl);
    final a = await _peer();
    final b = await _peer();
    Future<StunAddress> discover(_Peer peer, int port) async {
      final result = mux.getXorMappedAddress(_ip, peer.port);
      final request = StunMessage.decode((await peer.read()).data);
      peer.send(request.success(_ip, port).bytes, mux);
      return result.timeout(_timeout);
    }

    final first = await discover(a, 17001);
    expect(await mux.getXorMappedAddress(_ip, a.port), first);
    expect((await discover(b, 17002)).port, 17002);
    await Future<void>.delayed(ttl + const Duration(milliseconds: 30));
    expect((await discover(a, 17003)).port, 17003);
    expect(a.received, 2);
    expect(b.received, 1);
  });

  test('Discovery checks source, transaction, method and fingerprint before caching', () async {
    final mux = await _mux();
    final server = await _peer();
    final other = await _peer();
    final result = mux.getXorMappedAddress(_ip, server.port);
    final request = StunMessage.decode((await server.read()).data);
    final bad = request.success(_ip, 17000);
    other.send(bad.bytes, mux);
    server.send(StunMessage.bindingRequest().success(_ip, 17000).bytes, mux);
    server.send(
      StunMessage(
        method: StunMethod.allocate,
        messageClass: StunClass.success,
        transactionId: request.transactionId,
        attributes: bad.attributes.where((a) => a.type != StunAttr.fingerprint),
      ).bytes,
      mux,
    );
    server.send(Uint8List.fromList(bad.bytes)..last ^= 1, mux);
    server.send(request.success(_ip, 17000, password: 'unexpected').bytes, mux);
    server.send(request.success(_ip, 17001).bytes, mux);
    expect((await result.timeout(_timeout)).port, 17001);
    expect((await mux.getXorMappedAddress(_ip, server.port)).port, 17001);
    expect(server.received, 1);
  });

  test('Invalid mappings, error responses and cancellation leave the next lookup usable', () async {
    final server = await _peer();
    final mux = await _mux();
    Future<StunMessage> next() async =>
        StunMessage.decode((await server.read()).data);
    final invalid = expectLater(
      mux.getXorMappedAddress(_ip, server.port),
      throwsFormatException,
    );
    server.send(
      (await next()).success(InternetAddress.anyIPv4, 17000).bytes,
      mux,
    );
    await invalid;
    final refused = expectLater(
      mux.getXorMappedAddress(_ip, server.port),
      throwsA(isA<SocketException>()),
    );
    server.send((await next()).error(400).bytes, mux);
    await refused;
    final stop = Completer<void>();
    final cancelled = expectLater(
      mux.getXorMappedAddress(_ip, server.port, cancelled: stop.future),
      throwsA(isA<SocketException>()),
    );
    final stale = await next();
    stop.complete();
    await cancelled.timeout(_timeout);
    server.send(stale.success(_ip, 17000).bytes, mux);
    final retry = mux.getXorMappedAddress(_ip, server.port);
    server.send((await next()).success(_ip, 17003).bytes, mux);
    expect((await retry).port, 17003);
  });

  test(
    'Closing a lease cancels only its own discovery and never retires the mux',
    () async {
      final server = await _peer();
      final mux = await _mux();
      final a = mux.attach('first');
      final b = mux.attach('second');
      final cancelled = expectLater(
        a.getXorMappedAddress(_ip, server.port),
        throwsA(isA<SocketException>()),
      );
      final first = StunMessage.decode((await server.read()).data);
      final another = b.getXorMappedAddress(_ip, server.port);
      final second = StunMessage.decode((await server.read()).data);
      expect(first.transactionId, isNot(second.transactionId));
      await a.close();
      await cancelled.timeout(_timeout);
      server.send(first.success(_ip, 17001).bytes, mux);
      server.send(second.success(_ip, 17002).bytes, mux);
      expect((await another).port, 17002);
      expect(mux.isClosed, isFalse);
      await b.close();
      final stalled = await _peer();
      final closed = expectLater(
        mux.getXorMappedAddress(_ip, stalled.port),
        throwsA(isA<SocketException>()),
      );
      await stalled.read();
      await mux.close();
      await closed.timeout(_timeout);
      expect(mux.isClosed, isTrue);
      expect(() => mux.attach('closed'), throwsA(isA<SocketException>()));
    },
  );

  test('Wildcard binds route one ufrag over a single port on both address families', () async {
    final ips = [_ip, InternetAddress.loopbackIPv6];
    final mux = await IceUdpMux.bind(
      InternetAddress.anyIPv6,
      listenAddresses: ips,
    );
    addTearDown(mux.close);
    expect(mux.listenAddresses, unorderedEquals(ips));
    expect(() => mux.attach('local'), throwsArgumentError);
    for (final ip in ips) {
      expect(mux.supports(ip), isTrue);
      final peer = await _peer(ip);
      final route = mux.attach('local', address: ip);
      addTearDown(route.close);
      expect(route.address, ip);
      expect(route.port, mux.port);
      route.listen((bytes, address, port) {
        final request = StunMessage.decode(bytes);
        route.send(request.success(address, port).bytes, address, port);
      }, (error) => fail(error.toString()));
      final request = StunMessage.bindingRequest(username: 'local:remote');
      peer.send(request.bytes, mux);
      final reply = await peer.read();
      expect(reply.address, ip);
      expect(reply.port, mux.port);
      expect(
        StunMessage.decode(reply.data).transactionId,
        request.transactionId,
      );
    }
  });

  test(
    'URL-specific transactions cannot steal another owner’s response',
    () async {
      final mux = await _mux();
      final server = await _peer();
      final a = mux.attach('first', url: 'stun:a');
      final b = mux.attach('first', url: 'stun:b');
      final replyA = Completer<Uint8List>();
      final replyB = Completer<Uint8List>();
      a.listen((data, _, _) => replyA.complete(data), replyA.completeError);
      b.listen((data, _, _) => replyB.complete(data), replyB.completeError);
      final one = StunMessage.bindingRequest();
      final two = StunMessage.bindingRequest();
      a.send(one.bytes, _ip, server.port);
      expect(
        () => b.send(one.bytes, _ip, server.port),
        throwsA(isA<SocketException>()),
      );
      b.send(two.bytes, _ip, server.port);
      expect((await server.read()).data, one.bytes);
      expect((await server.read()).data, two.bytes);
      final second = two.success(_ip, 17002);
      final first = one.success(_ip, 17001);
      server.send(second.bytes, mux);
      expect(await replyB.future.timeout(_timeout), second.bytes);
      expect(replyA.isCompleted, isFalse);
      server.send(first.bytes, mux);
      expect(await replyA.future.timeout(_timeout), first.bytes);
      await mux.removeByUfrag('first');
    },
  );

  test('URL-specific handles isolate selected streams and share ownership until last close', () async {
    final unmatched = Completer<int>();
    final mux = await _mux(
      unhandled: (bytes, _, _) => unmatched.complete(bytes.single),
    );
    final peer = await _peer();
    final a = mux.attach('first', url: 'stun:a');
    final b = mux.attach('first', url: 'stun:b');
    final again = mux.attach('first', url: 'stun:a');
    final arrived = Completer<int>();
    again.listen(
      (bytes, _, _) => arrived.complete(bytes.single),
      (error) => fail(error.toString()),
    );
    expect(a.select(_ip, peer.port), isTrue);
    expect(b.select(_ip, peer.port), isFalse);
    await a.close();
    expect(a.select(_ip, peer.port), isFalse);
    peer.send(Uint8List.fromList([23]), mux);
    expect(await arrived.future.timeout(_timeout), 23);
    await again.close();
    expect(b.select(_ip, peer.port), isTrue);
    await mux.removeByUfrag('first');
    expect(b.select(_ip, peer.port), isFalse);
    peer.send(Uint8List.fromList([24]), mux);
    expect(await unmatched.future.timeout(_timeout), 24);
  });
}
