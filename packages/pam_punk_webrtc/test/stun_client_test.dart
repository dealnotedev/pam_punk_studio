import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

void main() {
  const password = '1234567890';
  final host = InternetAddress.loopbackIPv4;
  const port = 3478;

  test('Matching requires source, ID, method, fingerprint, and authenticated reply', () async {
    final client = StunClient(send: (_, _, _) {});
    addTearDown(client.close);
    final request = StunMessage.bindingRequest(password: password);
    final pending = client.transact(
      request,
      host,
      port,
      password: password,
      requireFingerprint: true,
    );
    final ok = request.success(host, 9000, password: password);
    expect(client.receive(ok, host, port + 1), isFalse);
    expect(client.receive(ok, InternetAddress('192.0.2.7'), port), isFalse);
    for (final response in [
      request,
      request.success(host, 9000, password: 'wrong'),
      request.success(host, 9000, password: password, fingerprint: false),
      request.success(host, 9000),
      request.error(487),
      StunMessage.bindingRequest().success(host, 9000, password: password),
      StunMessage.decode(Uint8List.fromList(ok.bytes)..last ^= 1),
      StunMessage(
        method: StunMethod.allocate,
        transactionId: request.transactionId,
        messageClass: StunClass.success,
        integrityKey: password.codeUnits,
        fingerprint: true,
      ),
      StunMessage(
        transactionId: request.transactionId,
        messageClass: StunClass.success,
        integrityKey: password.codeUnits,
        fingerprint: true,
      ),
    ]) {
      expect(client.receive(response, host, port), isFalse);
    }
    expect(client.pending, 1);
    expect(client.receive(ok, host, port), isTrue);
    expect(client.receive(ok, host, port), isFalse);
    expect(await pending, same(ok));
    expect(client.pending, 0);
  });

  test(
    'A signed 487 is delivered even if the request is completed synchronously',
    () async {
      late final StunClient client;
      client = StunClient(
        send: (data, ip, p) {
          final request = StunMessage.decode(data);
          client.receive(request.error(487, password: password), ip, p);
        },
      );
      addTearDown(client.close);
      final result = await client.transact(
        StunMessage.bindingRequest(password: password),
        host,
        port,
        password: password,
      );
      expect(result.errorCode, 487);
      expect(client.pending, 0);
    },
  );

  test(
    'Only opted-in TURN transactions accept an unsigned nonce challenge',
    () async {
      final client = StunClient(send: (_, _, _) {});
      addTearDown(client.close);
      final key = StunMessage.longTermKey('user', 'realm', 'pwd');
      final req = StunMessage(method: StunMethod.refresh, integrityKey: key);
      StunMessage challenge(int code, {bool valid = true}) => StunMessage(
        transactionId: req.transactionId,
        method: req.method,
        messageClass: StunClass.error,
        attributes: [
          StunAttribute.error(code),
          StunAttribute.text(StunAttr.realm, 'realm'),
          if (valid) StunAttribute.text(StunAttr.nonce, 'new-nonce'),
        ],
      );
      final rejected = client.transact(req, host, port, integrityKey: key);
      expect(client.receive(challenge(438), host, port), isFalse);
      client.cancel(req.transactionId);
      await expectLater(rejected, throwsStateError);
      final allowed = client.transact(
        req,
        host,
        port,
        integrityKey: key,
        allowUnauthenticatedError: true,
      );
      expect(client.receive(challenge(438, valid: false), host, port), isFalse);
      expect(client.receive(challenge(403), host, port), isFalse);
      expect(client.receive(challenge(438), host, port), isTrue);
      expect((await allowed).nonce, 'new-nonce');
    },
  );

  test(
    'UDP retransmits the exact packet after loss and matches the reply',
    () async {
      final a = await RawDatagramSocket.bind(host, 0);
      final b = await RawDatagramSocket.bind(host, 0);
      addTearDown(a.close);
      addTearDown(b.close);
      final client = StunClient(
        send: (data, ip, p) {
          a.send(data, ip, p);
        },
      );
      addTearDown(client.close);
      final request = StunMessage.bindingRequest();
      a.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = a.receive()!;
        client.receive(
          StunMessage.decode(packet.data),
          packet.address,
          packet.port,
        );
      });
      var requests = 0;
      b.listen((event) {
        if (event != RawSocketEvent.read) return;
        final packet = b.receive()!;
        expect(packet.data, request.bytes);
        if (++requests == 1) return;
        final reply = StunMessage.decode(packet.data)
            .success(packet.address, packet.port, fingerprint: false);
        b.send(reply.bytes, packet.address, packet.port);
      });
      final reply = await client.transact(
        request,
        host,
        b.port,
        initialRto: const Duration(milliseconds: 30),
        timeout: const Duration(seconds: 3),
      );
      expect(requests, greaterThanOrEqualTo(2));
      expect(reply.xorMappedAddress, (address: host, port: a.port));
      expect(client.pending, 0);
    },
  );

  test(
    'Cancellation, duplicate IDs, transport errors and close settle once',
    () async {
      final client = StunClient(
        send: (_, _, p) {
          if (p != port) throw const SocketException('Failed send');
        },
      );
      final request = StunMessage.bindingRequest();
      final first = client.transact(request, host, port);
      expect(() => client.transact(request, host, port), throwsStateError);
      client.cancel(request.transactionId);
      await expectLater(first, throwsStateError);
      expect(client.pending, 0);
      await expectLater(
        client.transact(request, host, port + 1),
        throwsA(isA<SocketException>()),
      );
      final waiting = client.transact(request, host, port);
      client.close();
      client.close();
      await expectLater(waiting, throwsStateError);
      await expectLater(client.transact(request, host, port), throwsStateError);
      expect(client.pending, 0);
    },
  );

  test(
    'Transaction timeout and explicit deadline cancel scheduled retries',
    () async {
      var writes = 0;
      final client = StunClient(
        send: (_, _, _) {
          writes++;
        },
      );
      addTearDown(client.close);
      for (final deadline in [false, true]) {
        writes = 0;
        final result = client.transact(
          StunMessage.bindingRequest(),
          host,
          port,
          attempts: 3,
          initialRto: Duration(milliseconds: deadline ? 500 : 2),
          timeout: deadline ? const Duration(milliseconds: 10) : null,
        );
        await expectLater(result, throwsA(isA<TimeoutException>()));
        expect(client.pending, 0);
        expect(writes, deadline ? 1 : 3);
      }
    },
  );
}
