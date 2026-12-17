import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _host = InternetAddress.loopbackIPv4;

final class _Datagrams implements StunDtlsTransport {
  @override
  String get verifiedServerName => 'relay.example';
  final input = StreamController<Uint8List>();
  final sent = <StunMessage>[];
  @override
  StunAddress get local => (address: _host, port: 8888);
  @override
  StunAddress get remote => (address: _host, port: 5349);
  @override
  Stream<Uint8List> get packets => input.stream;
  @override
  void send(Uint8List bytes) => sent.add(StunMessage.decode(bytes));
  @override
  Future<void> close() async {
    unawaited(input.close());
  }
}

void main() {
  test(
    'stream decoder splits concatenated frames even at one byte per read',
    () async {
      final messages = [
        StunMessage(),
        StunMessage.bindingRequest(password: 'secret'),
        StunMessage(attributes: [StunAttribute(0x9000, Uint8List(65528))]),
        StunMessage(messageClass: StunClass.indication),
      ];
      final stream = Uint8List.fromList(
        messages.expand((m) => m.bytes).toList(),
      );
      for (final parts in [
        [stream],
        [
          for (var i = 0; i < 100; i++) stream.sublist(i, i + 1),
          stream.sublist(100),
        ],
      ]) {
        final decoded = await Stream.fromIterable(parts)
            .transform(const StunStreamDecoder())
            .toList();
        expect(decoded.map((m) => m.bytes), messages.map((m) => m.bytes));
      }
    },
  );

  test(
    'stream decoder reports truncated bodies, invalid cookies and bad lengths',
    () async {
      final full = StunMessage.bindingRequest().bytes;
      for (final packet in [
        full.sublist(0, 3),
        full.sublist(0, 22),
        full.sublist(0)..[4] ^= 1,
        full.sublist(0)..[3] = 1,
      ]) {
        await expectLater(
          Stream.value(packet)
              .transform(const StunStreamDecoder())
              .drain<void>(),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'DTLS dialer is mandatory for secure UDP and only its records reach STUN',
    () async {
      final uri = StunUri.parse('turns:relay.example?transport=udp');
      await expectLater(StunConnection.connect(uri), throwsUnsupportedError);
      final socket = _Datagrams();
      final conn = await StunConnection.connect(
        uri,
        bindAddress: _host,
        dtls: (request) async {
          expect(request.uri.host, 'relay.example');
          expect(request.bindAddress, _host);
          expect(request.timeout, greaterThan(Duration.zero));
          return socket;
        },
      );
      addTearDown(conn.close);
      expect(conn.rto, const Duration(milliseconds: 300));
      expect(() => conn.rto = Duration.zero, throwsArgumentError);
      final req = StunMessage.bindingRequest();
      final tx = conn.transact(req);
      expect(socket.sent.single.transactionId, req.transactionId);
      final incoming = conn.messages.first;
      final indication = StunMessage(
        method: StunMethod.data,
        messageClass: StunClass.indication,
      );
      socket.input.add(Uint8List(2));
      socket.input.add(indication.bytes);
      socket.input.add(req.success(_host, 8888).bytes);
      expect((await incoming).bytes, indication.bytes);
      expect((await tx).xorMappedAddress, conn.local);
      conn.send(indication);
      expect(socket.sent.last.bytes, indication.bytes);
      expect(conn.pending, 0);
      await conn.close();
      expect(conn.isClosed, isTrue);
      expect(socket.input.isClosed, isTrue);
    },
  );

  test(
    'late completion after DTLS dial timeout releases the transport',
    () async {
      final dial = Completer<StunDtlsTransport>();
      await expectLater(
        StunConnection.connect(
          StunUri.parse('turns:relay.example?transport=udp'),
          timeout: const Duration(milliseconds: 5),
          dtls: (_) => dial.future,
        ),
        throwsA(isA<TimeoutException>()),
      );
      final socket = _Datagrams();
      dial.complete(socket);
      await Future<void>.delayed(Duration.zero);
      expect(socket.input.isClosed, isTrue);
    },
  );

  test(
    'unanswered UDP follows the Pion attempt count and can be cancelled',
    () async {
      final socket = _Datagrams();
      final conn = StunConnection.fromDatagrams(socket)
        ..rto = const Duration(milliseconds: 2);
      addTearDown(conn.close);
      final request = StunMessage.bindingRequest();
      await expectLater(
        conn.transact(request),
        throwsA(isA<TimeoutException>()),
      );
      expect(socket.sent, hasLength(8));
      expect(socket.sent.map((m) => m.bytes), everyElement(request.bytes));
      final pending = conn.transact(request);
      conn.cancel(request.transactionId);
      await expectLater(pending, throwsStateError);
      expect(conn.pending, 0);
    },
  );

  test('reliable requests are sent once and integrity failures end the transaction', () async {
    var writes = 0;
    final client = StunClient(
      send: (_, _, _) {
        writes++;
      },
      reliable: true,
    );
    addTearDown(client.close);
    final request = StunMessage.bindingRequest(password: 'right');
    final pending = client.transact(request, _host, 3478, password: 'right');
    expect(
      client.receive(
        request.success(_host, 9000, password: 'wrong'),
        _host,
        3478,
      ),
      isFalse,
    );
    await expectLater(pending, throwsA(isA<StunIntegrityException>()));
    await expectLater(
      client.transact(
        request,
        _host,
        3478,
        password: 'right',
        initialRto: const Duration(milliseconds: 1),
        timeout: const Duration(milliseconds: 50),
      ),
      throwsA(isA<TimeoutException>()),
    );
    expect(writes, 2);
  });

  test('TCP close interrupts an outstanding transaction and ends the message stream', () async {
    final server = await ServerSocket.bind(_host, 0);
    addTearDown(server.close);
    final accepted = server.first;
    final conn = await StunConnection.tcp(_host.address, server.port);
    addTearDown(conn.close);
    final peer = await accepted;
    addTearDown(peer.destroy);
    final done = conn.messages.drain<void>();
    final tx = conn.transact(StunMessage.bindingRequest());
    final checked = expectLater(tx, throwsA(isA<SocketException>()));
    await peer.first.timeout(const Duration(seconds: 2));
    peer.destroy();
    await checked.timeout(const Duration(seconds: 2));
    await done.timeout(const Duration(seconds: 2));
    expect(conn.pending, 0);
    expect(conn.isClosed, isTrue);
  });

  test(
    'a stalled TLS handshake times out and closes the underlying connection',
    () async {
      final server = await ServerSocket.bind(_host, 0);
      addTearDown(server.close);
      final accepted = server.first;
      final attempt = StunConnection.tcp(
        _host.address,
        server.port,
        tls: true,
        timeout: const Duration(milliseconds: 250),
      );
      final checked = expectLater(attempt, throwsA(isA<TimeoutException>()));
      final peer = await accepted.timeout(const Duration(seconds: 2));
      addTearDown(peer.destroy);
      final done = peer.drain<void>();
      await checked;
      await done.timeout(const Duration(seconds: 2));
    },
  );
}
