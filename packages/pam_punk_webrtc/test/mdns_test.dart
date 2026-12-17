import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/ice/mdns.dart';
import 'package:test/test.dart';

const _name = 'browser.local';
final _v4 = Uint8List.fromList([192, 0, 2, 42]);
final _v6 = InternetAddress('2001:db8::42').rawAddress;

Future<RawDatagramSocket> _bind() async {
  final socket = await RawDatagramSocket.bind(
    InternetAddress.loopbackIPv4,
    0,
    reuseAddress: false,
  );
  socket.writeEventsEnabled = false;
  addTearDown(socket.close);
  return socket;
}

Future<void> _respond(
  RawDatagramSocket socket,
  Datagram request,
  List<int> bytes,
) async {
  for (var i = 0; i < 10; i++) {
    if (socket.send(bytes, request.address, request.port) == bytes.length) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Failed to send a loopback mDNS reply');
}

Future<
  ({
    RawDatagramSocket server,
    IceMdnsResolver resolver,
    Future<Datagram> Function() next,
  })
>
_fixture() async {
  final server = await _bind();
  final resolver = IceMdnsResolver.loopback(server.port);
  addTearDown(resolver.close);
  final incoming = StreamIterator(
    server.where((event) => event == RawSocketEvent.read),
  );
  addTearDown(incoming.cancel);
  Future<Datagram> next() async {
    expect(
      await incoming.moveNext().timeout(const Duration(seconds: 3)),
      isTrue,
    );
    return server.receive()!;
  }

  return (server: server, resolver: resolver, next: next);
}

List<int> _record(
  List<int> address, {
  List<int> owner = const [0xc0, 12],
  int ttl = 10,
  int dnsClass = 0x8001,
  int? type,
}) => [
  ...owner,
  0,
  type ?? (address.length == 4 ? 1 : 28),
  dnsClass >> 8,
  dnsClass & 255,
  0,
  0,
  0,
  ttl,
  0,
  address.length,
  ...address,
];

Uint8List _response(
  Datagram query,
  List<List<int>> answers, {
  bool repeatQuestion = true,
}) => Uint8List.fromList([
  ...query.data.take(2),
  0x84,
  0,
  0,
  repeatQuestion ? 1 : 0,
  0,
  answers.length,
  0,
  0,
  0,
  0,
  if (repeatQuestion) ...query.data.skip(12),
  for (final record in answers) ...record,
]);

void main() {
  for (final ipv6 in [false, true]) {
    test(
      'Publisher responds to exact A and AAAA queries over ${ipv6 ? "IPv6" : "IPv4"}',
      () async {
        final records = [
          InternetAddress.fromRawAddress(_v4),
          InternetAddress.fromRawAddress(_v6),
        ];
        final publisher = await IceMdnsPublisher.loopback(
          records,
          hostname: _name,
          ipv6: ipv6,
        );
        addTearDown(publisher.close);
        final resolver = IceMdnsResolver.loopback(publisher.port, ipv6: ipv6);
        addTearDown(resolver.close);
        expect(publisher.nameFor(records.first), _name);
        expect(
          await resolver.resolve(_name.toUpperCase()),
          unorderedEquals(records),
        );
        expect(
          await resolver.resolve(
            'unknown.local',
            timeout: const Duration(milliseconds: 75),
          ),
          isEmpty,
        );
      },
    );
  }

  test('Publisher isolates generated names, rejects invalid input, and expires with the session', () async {
    final ip = InternetAddress.fromRawAddress(_v4);
    final other = InternetAddress.fromRawAddress(_v6);
    final publisher = await IceMdnsPublisher.loopback([ip, other]);
    addTearDown(publisher.close);
    final resolver = IceMdnsResolver.loopback(publisher.port);
    addTearDown(resolver.close);
    final name = publisher.nameFor(ip);
    expect(
      name,
      matches(
        RegExp(
          r'^[a-f0-9]{8}-[a-f0-9]{4}-4[a-f0-9]{3}-[89ab][a-f0-9]{3}-[a-f0-9]{12}\.local$',
        ),
      ),
    );
    expect(publisher.nameFor(other), isNot(name));
    expect(await resolver.resolve(name), [ip]);
    expect(
      () => publisher.nameFor(InternetAddress.loopbackIPv4),
      throwsA(isA<SocketException>()),
    );
    await publisher.close();
    expect(() => publisher.nameFor(ip), throwsA(isA<SocketException>()));
    await expectLater(
      IceMdnsPublisher.bind([ip], hostname: 'outside.example'),
      throwsArgumentError,
    );
    await expectLater(
      IceMdnsPublisher.bind([InternetAddress.loopbackIPv4]),
      throwsArgumentError,
    );
    await expectLater(
      IceMdnsPublisher.bind([]),
      throwsA(isA<SocketException>()),
    );
  });

  test(
    'Publisher ignores malformed questions before replying to a valid request',
    () async {
      final publisher = await IceMdnsPublisher.loopback([
        InternetAddress.fromRawAddress(_v4),
      ], hostname: _name);
      addTearDown(publisher.close);
      final querySocket = await _bind();
      final reply = querySocket
          .where((event) => event == RawSocketEvent.read)
          .map((_) => querySocket.receive()!)
          .first;
      final query = Uint8List.fromList([
        0x12,
        0x34,
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        7,
        ...'browser'.codeUnits,
        5,
        ...'local'.codeUnits,
        0,
        0,
        1,
        0,
        1,
      ]);
      for (final bytes in [
        Uint8List.fromList(query)..[2] = 0x80,
        Uint8List.fromList(query)..[5] = 2,
        Uint8List.fromList(query)
          ..[12] = 0xc0
          ..[13] = 12,
        Uint8List.fromList(query)..[query.length - 1] = 3,
        Uint8List.fromList(query)..[query.length - 3] = 12,
        Uint8List.fromList([...query, 0]),
        query,
      ]) {
        if (bytes != query) bytes[1] = 0x35;
        for (var attempt = 0; attempt < 10; attempt++) {
          if (querySocket.send(
                bytes,
                InternetAddress.loopbackIPv4,
                publisher.port,
              ) >
              0) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }
      final packet = await reply.timeout(const Duration(seconds: 2));
      expect(packet.data.take(2), [0x12, 0x34]);
      expect(packet.data.skip(packet.data.length - 4), _v4);
    },
  );

  test('QU questions are separate, concurrent lookups reuse the same socket and ID', () async {
    final (:server, :resolver, :next) = await _fixture();
    final result = resolver.resolve('BROWser.LOCAL');
    final duplicate = resolver.resolve(_name);
    final a = await next();
    final aaaa = await next();
    expect(a.port, aaaa.port);
    expect(a.data.take(2), aaaa.data.take(2));
    for (final (request, type) in [(a, 1), (aaaa, 28)]) {
      expect(request.data.skip(2), [
        0,
        0,
        0,
        1,
        0,
        0,
        0,
        0,
        0,
        0,
        7,
        ...'browser'.codeUnits,
        5,
        ...'local'.codeUnits,
        0,
        0,
        type,
        0x80,
        1,
      ]);
    }
    await _respond(server, a, _response(a, [_record(_v4), _record(_v4)]));
    await _respond(server, aaaa, _response(aaaa, [_record(_v6, dnsClass: 1)]));
    final expected = [
      InternetAddress.fromRawAddress(Uint8List.fromList(_v4)),
      InternetAddress.fromRawAddress(_v6),
    ];
    expect(await result, unorderedEquals(expected));
    expect(await duplicate, unorderedEquals(expected));
  });

  test(
    'rejects malformed and unrelated packets before accepting a valid answer',
    () async {
      final (:server, :resolver, :next) = await _fixture();
      final other = await _bind();
      final result = resolver.resolve(_name);
      final query = await next();
      final bogus = _record([192, 0, 2, 99]);
      final forged = _response(query, [bogus]);
      await _respond(other, query, forged);
      for (final packet in [
        forged.sublist(0, 11),
        forged.sublist(0, forged.length - 1),
        [...forged, 0],
        forged.sublist(0)..[0] ^= 1,
        forged.sublist(0)..[2] = 0x86,
        forged.sublist(0)..[7] = 65,
        forged.sublist(0)..[13] = 'x'.codeUnitAt(0),
        _response(query, [
          _record(_v4, owner: [0xc0, 12]),
        ], repeatQuestion: false),
        _response(query, [
          _record(_v4, owner: [0xc0, 13]),
        ]),
        _response(query, [
          _record(_v4, owner: [0xc0, 255]),
        ]),
        _response(query, [
          _record(_v4, owner: [1, 120, 0xc0, 20]),
        ]),
        _response(query, [
          _record(_v4, owner: [64, ...List.filled(64, 120), 0]),
        ]),
        _response(query, [_record(_v4, type: 28)]),
        _response(query, [_record(_v4, dnsClass: 3)]),
        _response(query, [_record(_v4, ttl: 0)]),
        _response(query, [
          _record([127, 0, 0, 1]),
          _record([169, 254, 1, 2]),
          _record([224, 0, 0, 251]),
          _record([0, 0, 0, 0]),
          _record(InternetAddress('::1').rawAddress),
          _record(InternetAddress('fe80::1').rawAddress),
          _record(InternetAddress('::ffff:192.0.2.1').rawAddress),
        ]),
      ]) {
        await _respond(server, query, packet);
      }
      await _respond(
        server,
        query,
        _response(query, [
          _record(_v6, owner: [7, ...'BrOWSeR'.codeUnits, 0xc0, 20]),
        ]),
      );
      expect(await result, [InternetAddress.fromRawAddress(_v6)]);
    },
  );

  test('bounded replies may reuse a previously compressed owner', () async {
    final (:server, :resolver, :next) = await _fixture();
    final result = resolver.resolve(_name);
    final query = await next();
    final firstOwner = query.data.length;
    await _respond(
      server,
      query,
      _response(query, [
        _record([192, 0, 2, 1]),
        for (var i = 2; i <= 8; i++)
          _record([192, 0, 2, i], owner: [0xc0, firstOwner]),
      ]),
    );
    expect((await result).map((ip) => ip.address), [
      '192.0.2.1',
      '192.0.2.2',
      '192.0.2.3',
      '192.0.2.4',
    ]);
  });

  test('retries plain IN questions for peers rejecting QU', () async {
    final (:server, :resolver, :next) = await _fixture();
    final result = resolver.resolve(_name, timeout: const Duration(seconds: 4));
    final original = await next();
    await next();
    final retry = await next();
    expect(retry.port, original.port);
    expect(
      retry.data.sublist(0, retry.data.length - 2),
      original.data.sublist(0, original.data.length - 2),
    );
    expect(retry.data.sublist(retry.data.length - 2), [0, 1]);
    await _respond(
      server,
      retry,
      _response(retry, [
        _record(
          _v4,
          owner: [7, ...'browser'.codeUnits, 5, ...'local'.codeUnits, 0],
        ),
      ], repeatQuestion: false),
    );
    expect((await result).single.address, '192.0.2.42');
  });

  test('deadlines, cancellation and capacity fail without leaving pending requests', () async {
    final fixture = await _fixture();
    final resolver = fixture.resolver;
    expect(
      await resolver.resolve(_name, timeout: const Duration(milliseconds: 20)),
      isEmpty,
    );
    final pending = [
      for (var i = 0; i < 8; i++) resolver.resolve('name$i.local'),
    ];
    expect(
      await resolver
          .resolve('excess.local')
          .timeout(const Duration(milliseconds: 100)),
      isEmpty,
    );
    await resolver.close();
    expect(await Future.wait(pending), everyElement(isEmpty));
    expect(await resolver.resolve(_name), isEmpty);
    final second = IceMdnsResolver.loopback(fixture.server.port);
    final interrupted = second.resolve(_name);
    await second.close();
    expect(await interrupted, isEmpty);
  });

  test(
    'accepts only individual .local host names and positive deadlines',
    () async {
      final resolver = IceMdnsResolver.loopback(5353);
      addTearDown(resolver.close);
      for (final name in [
        'host.example',
        '.local',
        '-host.local',
        'host-.local',
        'host.local.',
        'a.b.local',
        'foo bar.local',
        'host.local\n',
        'é.local',
        '${'x' * 64}.local',
      ]) {
        expect(() => resolver.resolve(name), throwsArgumentError);
      }
      expect(
        () => resolver.resolve(_name, timeout: Duration.zero),
        throwsArgumentError,
      );
    },
  );
}
