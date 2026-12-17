// Candidate priorities from pion/ice v4.4.10 candidate_test.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/ice/candidate.dart';
import 'package:pam_punk_webrtc/src/ice/description.dart';
import 'package:pam_punk_webrtc/src/ice/tcp.dart';
import 'package:pam_punk_webrtc/src/stun/message.dart';
import 'package:test/test.dart';

void main() {
  final v4 = InternetAddress.loopbackIPv4;
  final v6 = InternetAddress.loopbackIPv6;
  const tcp =
      'a=candidate:5 1 tcp 1518280447 192.168.1.17 9 typ host tcptype active';
  const timeout = Duration(seconds: 3);

  test('TCP candidate directions and preferences match Pion vectors', () {
    for (final (direction, expected) in [
      (IceTcpType.active, 1675566847),
      (IceTcpType.passive, 1671372543),
      (IceTcpType.so, 1667178239),
    ]) {
      final sdp = tcp.replaceFirst('active', direction.name);
      final candidate = IceCandidate.parse(sdp);
      expect(candidate.tcpType, direction);
      expect(candidate.toSdp(), sdp);
      expect(IceCandidate.parseUdp(sdp), isNull);
      expect(
        IceCandidate.priorityFor(
          IceCandidateType.host,
          localPreference: IceCandidate.localPreferenceFor(v4),
          tcpType: direction,
        ),
        expected,
      );
      expect(candidate.peerReflexivePriority >> 24, 83);
    }
    expect(
      IceCandidate.priorityFor(
        IceCandidateType.prflx,
        localPreference: IceCandidate.localPreferenceFor(
          InternetAddress('2001:db8::7'),
        ),
        tcpType: IceTcpType.passive,
      ),
      1398745343,
    );
    expect(
      IceCandidate.priorityFor(
        IceCandidateType.relay,
        localPreference: IceCandidate.localPreferenceFor(
          v4,
          relayProtocol: 'tcp',
        ),
      ),
      4136703,
    );
    expect(
      IceCandidate.priorityFor(
            IceCandidateType.host,
            tcpType: IceTcpType.passive,
            tcpPriorityOffset: 0,
          ) >>
          24,
      126,
    );
    for (final invalid in [
      tcp.replaceFirst(' tcptype active', ''),
      tcp.replaceFirst('tcp ', 'udp '),
      '$tcp tcptype active',
    ]) {
      expect(() => IceCandidate.parse(invalid), throwsFormatException);
    }
  });

  test('Trickle offers may start empty until end of candidates', () {
    final offer = File('test/fixtures/pion/offer.sdp').readAsStringSync();
    final empty = offer.substring(0, offer.indexOf('a=candidate:'));
    final trickle = '${empty}a=ice-options:trickle renomination\r\n';
    final parsed = DataOffer.parse(trickle);
    expect(parsed.trickle, isTrue);
    expect(parsed.renomination, isTrue);
    expect(parsed.candidates, isEmpty);
    expect(parsed.endOfCandidates, isFalse);
    expect(() => DataOffer.parse(empty), throwsFormatException);
    expect(
      () => DataOffer.parse('${trickle}a=end-of-candidates\r\n'),
      throwsFormatException,
    );
    final sdp = parsed.answer(
      ufrag: 'answer',
      password: 'publicTestCredential0002',
      fingerprint: List.filled(32, 'ab').join(':'),
      candidates: [IceCandidate.parse(tcp)],
      lite: true,
      renomination: true,
    );
    expect(sdp, contains('a=ice-lite\r\n'));
    expect(sdp, contains('a=ice-options:trickle renomination\r\n'));
    expect(sdp, contains('$tcp\r\n'));
  });

  test(
    'RFC 4571 accepts split lengths, null frames, and coalesced packets',
    () {
      final decoder = IceTcpFrames();
      final output = <Uint8List>[];
      for (final chunk in [
        [0],
        [0, 0],
        [3],
        [1, 2],
        [3, 0, 1, 4, 0, 0, 0, 2, 5],
        [6],
      ]) {
        decoder.add(Uint8List.fromList(chunk), output.add);
      }
      expect(output, [
        [1, 2, 3],
        [4],
        [5, 6],
      ]);
      final longest = Uint8List(65537)..fillRange(0, 2, 255);
      decoder.add(longest, output.add);
      expect(output.last, hasLength(65535));
    },
  );

  Uint8List check(String name) => StunMessage.bindingRequest(
    username: '$name:remote',
    password: 'publicTestCredential0002',
  ).bytes;

  test(
    'A rejected first check cannot introduce peer data on a new stream',
    () async {
      final listener = await TcpTransport.bind(
        v4,
        timeout: const Duration(milliseconds: 500),
      );
      addTearDown(listener.close);
      final delivered = <Uint8List>[];
      // A real ICE agent also gives no response when the password is wrong.
      listener.listen(
        (bytes, _, _) => delivered.add(bytes),
        (error) => fail(error.toString()),
      );
      final peer = await Socket.connect(v4, listener.port);
      addTearDown(peer.destroy);
      final binding = check('local');
      peer.add([
        binding.length >> 8,
        binding.length & 255,
        ...binding,
        0,
        3,
        23,
        1,
        2,
      ]);
      await peer.drain<void>().timeout(timeout);
      expect(delivered, [binding]);

      final dialer = TcpTransport.active(v4);
      addTearDown(dialer.close);
      expect(
        () => dialer.send(Uint8List.fromList([23, 1, 2]), v4, listener.port),
        throwsA(isA<SocketException>()),
      );
    },
  );

  for (final ip in [v4, v6]) {
    test(
      'ICE TCP active and passive exchange STUN then opaque packets via ${ip.address}',
      () async {
        final listener = await TcpTransport.bind(ip);
        addTearDown(listener.close);
        final dialer = TcpTransport.active(ip);
        addTearDown(dialer.close);
        final replies = <Uint8List>[];
        final sourcePorts = <int>{};
        final done = Completer<void>();
        listener.listen((data, address, port) {
          sourcePorts.add(port);
          listener.send(data, address, port);
        }, done.completeError);
        dialer.listen((data, address, port) {
          replies.add(data);
          if (replies.length == 3) done.complete();
        }, done.completeError);
        final binding = check('local');
        final opaque = Uint8List.fromList([23, 0xfe, 0xfd, 42]);
        dialer.send(binding, ip, listener.port);
        dialer.send(opaque, ip, listener.port);
        opaque[3] = 43;
        dialer.send(opaque, ip, listener.port);
        await done.future.timeout(timeout);
        expect(replies, [
          binding,
          [23, 0xfe, 0xfd, 42],
          opaque,
        ]);
        expect(sourcePorts.single, isNot(dialer.port));
        expect(dialer.tcpType, IceTcpType.active);
        expect(dialer.port, 9);
        expect(listener.tcpType, IceTcpType.passive);
      },
    );
  }

  test('Shared TCP listener picks a generation by STUN username and releases it independently', () async {
    final mux = await IceTcpMux.bind(v4);
    addTearDown(mux.close);
    final first = mux.attach('alpha');
    final second = mux.attach('bravo');
    expect(() => mux.attach('alpha'), throwsA(isA<SocketException>()));
    final errors = <Object>[];
    void respond(TcpTransport route, int marker) {
      route.listen((bytes, address, port) {
        route.send(Uint8List.fromList([marker]), address, port);
      }, errors.add);
    }

    respond(first, 1);
    respond(second, 2);
    Future<int> exchange(String ufrag) async {
      final peer = TcpTransport.active(v4);
      addTearDown(peer.close);
      final done = Completer<int>();
      peer.listen(
        (bytes, _, _) => done.complete(bytes.single),
        done.completeError,
      );
      peer.send(check(ufrag), v4, mux.port);
      return done.future.timeout(timeout);
    }

    expect(await Future.wait([exchange('alpha'), exchange('bravo')]), [1, 2]);
    await first.close();
    respond(mux.attach('alpha'), 3);
    expect(await exchange('bravo'), 2);
    expect(await exchange('alpha'), 3);
    expect(errors, isEmpty);
  });

  test('Invalid and unaddressed first packets close only their respective TCP streams', () async {
    final mux = await IceTcpMux.bind(
      v4,
      timeout: const Duration(milliseconds: 250),
    );
    addTearDown(mux.close);
    final events = <Object>[];
    mux.attach('local').listen((bytes, _, _) => events.add(bytes), events.add);
    for (final bytes in [
      Uint8List.fromList([1, 2]),
      check('wrong'),
      Uint8List(0),
    ]) {
      final peer = await Socket.connect(v4, mux.port);
      addTearDown(peer.destroy);
      peer.add([bytes.length >> 8, bytes.length & 255, ...bytes]);
      await peer.drain<void>().timeout(timeout);
    }
    expect(events, isEmpty);
  });

  test(
    'Cancelling a TCP transport closes the socket and discards pending output',
    () async {
      final stopped = Completer<void>();
      final listener = await ServerSocket.bind(v4, 0);
      addTearDown(listener.close);
      final dialer = TcpTransport.active(v4, cancelled: stopped.future);
      addTearDown(dialer.close);
      dialer.listen((_, _, _) {}, (_) {});
      final accepted = listener.first;
      dialer.send(check('local'), v4, listener.port);
      final peer = await accepted.timeout(timeout);
      addTearDown(peer.destroy);
      stopped.complete();
      await peer.drain<void>().timeout(timeout);
      expect(
        () => dialer.send(check('local'), v4, listener.port),
        throwsA(isA<SocketException>()),
      );
    },
  );
}
