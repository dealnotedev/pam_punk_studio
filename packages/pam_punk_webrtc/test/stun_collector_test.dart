import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

final _host = InternetAddress.loopbackIPv4;
const _step = Duration(milliseconds: 10);

final class _ManualCollector implements StunCollector {
  _ManualCollector({this.failOnStart = false});

  final bool failOnStart;
  late void Function() tick;
  late Duration interval;
  DateTime now = DateTime.utc(2026);
  int closes = 0;
  final agent = StunAgent();

  StunClientOptions get options => StunClientOptions(
    agent: agent,
    clock: () => now,
    collector: this,
    collectionInterval: const Duration(milliseconds: 2),
  );

  @override
  void start(Duration interval, void Function() collect) {
    this.interval = interval;
    tick = collect;
    if (failOnStart) throw const SocketException('startup failed');
  }

  void elapse(int milliseconds) {
    now = now.add(Duration(milliseconds: milliseconds));
    tick();
  }

  @override
  void close() => closes++;
}

final class _Packets implements StunDatagramTransport {
  final events = StreamController<Uint8List>();
  final sent = <Uint8List>[];
  @override
  StunAddress get local => (address: _host, port: 1234);
  @override
  StunAddress get remote => (address: _host, port: 3478);
  @override
  Stream<Uint8List> get packets => events.stream;
  @override
  void send(Uint8List bytes) => sent.add(bytes);
  @override
  Future<void> close() => events.close();
}

void main() {
  test('failed collector startup releases the registry and collector', () {
    final collector = _ManualCollector(failOnStart: true);
    expect(
      () => StunClient(options: collector.options, send: (_, _, _) {}),
      throwsA(isA<SocketException>()),
    );
    collector.tick();
    expect(collector.closes, 1);
    expect(collector.agent.isClosed, isTrue);
  });

  for (final policy in StunRetryPolicy.values) {
    test(
      'manual collector reproduces ${policy.name} deadlines using a single clock',
      () async {
        final collector = _ManualCollector();
        final sent = <Uint8List>[];
        final client = StunClient(
          options: collector.options,
          send: (bytes, _, _) => sent.add(bytes),
        );
        addTearDown(client.close);
        expect(collector.interval, const Duration(milliseconds: 2));
        final request = StunMessage.bindingRequest();
        final result = client.transact(
          request,
          _host,
          3478,
          attempts: 4,
          initialRto: _step,
          retryPolicy: policy,
        );
        final failed = expectLater(result, throwsA(isA<TimeoutException>()));
        final waits = policy == StunRetryPolicy.pion
            ? [10, 20, 30, 40]
            : [10, 20, 40, 160];
        for (final (index, wait) in waits.indexed) {
          collector.elapse(wait);
          // Pion collects only deadlines strictly earlier than the timestamp.
          expect(sent, hasLength(index + 1));
          expect(collector.agent.pending, 1);
          collector.elapse(1);
        }
        await failed;
        expect(sent, everyElement(request.bytes));
        expect(collector.agent.pending, 0);
        expect(client.pending, 0);
        client.close();
        collector.elapse(1000);
        expect(collector.closes, 1);
        expect(collector.agent.isClosed, isTrue);
      },
    );
  }

  test('validation precedes registry processing and deadlines suppress late retries', () async {
    final collector = _ManualCollector();
    var sent = 0;
    final client = StunClient(
      options: collector.options,
      send: (_, _, _) {
        sent++;
      },
    );
    addTearDown(client.close);
    final left = StunMessage.bindingRequest(password: 'password');
    final right = StunMessage.bindingRequest();
    final first = client.transact(
      left,
      _host,
      3478,
      password: 'password',
      initialRto: _step,
      timeout: const Duration(milliseconds: 15),
    );
    final second = client.transact(right, _host, 3478);
    expect(
      client.receive(left.success(_host, 1, password: 'bad'), _host, 3478),
      isFalse,
    );
    expect(client.receive(right.success(_host, 2), _host, 9999), isFalse);
    expect(collector.agent.pending, 2);
    expect(client.receive(right.success(_host, 2), _host, 3478), isTrue);
    expect((await second).xorMappedAddress!.port, 2);
    collector.elapse(16);
    await expectLater(first, throwsA(isA<StunIntegrityException>()));
    expect(sent, 2);
    expect(collector.agent.pending, 0);
  });

  test(
    'a response submitted directly to a registry cannot bypass authentication',
    () async {
      final collector = _ManualCollector();
      final client = StunClient(options: collector.options, send: (_, _, _) {});
      addTearDown(client.close);
      final message = StunMessage.bindingRequest(password: 'secret');
      final pending = client.transact(message, _host, 3478, password: 'secret');
      collector.agent.process(message.success(_host, 1));
      await expectLater(pending, throwsA(isA<StunIntegrityException>()));
      expect(client.pending, 0);
      expect(collector.agent.pending, 0);
    },
  );

  test('collector unregisters the whole batch before synchronous responses reenter', () async {
    final collector = _ManualCollector();
    const size = 150;
    var replies = false;
    late final StunClient client;
    client = StunClient(
      options: collector.options,
      send: (bytes, ip, port) {
        if (!replies) return;
        final response = StunMessage.decode(bytes).success(ip, port);
        expect(client.receive(response, ip, port), isTrue);
      },
    );
    addTearDown(client.close);
    final pending = List.generate(
      size,
      (i) => client.transact(
        StunMessage.bindingRequest(),
        _host,
        4000 + i,
        initialRto: _step,
      ),
    );
    expect(collector.agent.pending, size);
    replies = true;
    collector.elapse(11);
    final results = await Future.wait(pending);
    for (final (i, reply) in results.indexed) {
      expect(reply.xorMappedAddress!.port, 4000 + i);
    }
    expect(collector.agent.pending, 0);
    expect(client.pending, 0);
  });

  test('callback API delivers errors and responses once and can borrow the transport', () async {
    final inbound = Completer<StunEvent>();
    final collector = _ManualCollector();
    final packets = _Packets();
    addTearDown(packets.close);
    final conn = StunConnection.fromDatagrams(
      packets,
      closeTransport: false,
      options: StunClientOptions(
        agent: collector.agent,
        clock: () => collector.now,
        collector: collector,
        onUnhandled: inbound.complete,
      ),
    )..rto = _step;
    addTearDown(conn.close);
    final message = StunMessage.bindingRequest();
    final expired = Completer<StunEvent>();
    conn.start(message, attempts: 1, handler: expired.complete);
    collector.elapse(11);
    expect((await expired.future).error, isA<TimeoutException>());
    final received = Completer<StunEvent>();
    conn.start(message, handler: received.complete);
    packets.events.add(message.success(_host, 1234).bytes);
    expect((await received.future).message!.xorMappedAddress, packets.local);
    final indication = StunMessage(messageClass: StunClass.indication);
    conn.start(indication);
    packets.events.add(indication.bytes);
    expect((await inbound.future).message!.bytes, indication.bytes);
    expect(packets.sent, hasLength(3));
    await conn.close();
    expect(packets.events.isClosed, isFalse);
    expect(packets.events.hasListener, isFalse);
    expect(collector.closes, 1);
  });

  test(
    'failure on a retry unregisters both maps and permits ID reuse',
    () async {
      final collector = _ManualCollector();
      var attempts = 0;
      final client = StunClient(
        options: collector.options,
        send: (_, _, _) {
          if (++attempts == 2) throw const SocketException('retry failed');
        },
      );
      addTearDown(client.close);
      final request = StunMessage.bindingRequest();
      final first = client.transact(request, _host, 3478, initialRto: _step);
      collector.elapse(11);
      await expectLater(first, throwsA(isA<SocketException>()));
      expect(client.pending, 0);
      expect(collector.agent.pending, 0);
      final second = client.transact(request, _host, 3478);
      client.cancel(request.transactionId);
      await expectLater(second, throwsStateError);
      expect(collector.agent.pending, 0);
    },
  );
}
