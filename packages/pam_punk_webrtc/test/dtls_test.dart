// Key expansion vector from pion/dtls pkg/crypto/prf/prf_test.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/dtls.dart';
import 'package:pam_punk_webrtc/src/dtls/handshake.dart';
import 'package:pam_punk_webrtc/src/dtls/records.dart';
import 'package:pam_punk_webrtc/src/dtls/server.dart';
import 'package:test/test.dart';

Uint8List _hex(String s) => Uint8List.fromList([
  for (var i = 0; i < s.length; i += 2)
    int.parse(s.substring(i, i + 2), radix: 16),
]);

Uint8List _hello({bool ems = true}) => Uint8List.fromList([
  0xfe,
  0xfd,
  ...Uint8List(32),
  0,
  0,
  0,
  2,
  0xc0,
  0x2b,
  1,
  0,
  ...vector16([
    0,
    10,
    0,
    4,
    0,
    2,
    0,
    23,
    0,
    13,
    0,
    4,
    0,
    2,
    4,
    3,
    if (ems) ...[0, 23, 0, 0],
  ]),
]);

Uint8List _fragment(Uint8List hello, int start, int end) => Uint8List.fromList([
  1,
  ...u24(hello.length),
  0,
  0,
  ...u24(start),
  ...vector24(hello.sublist(start, end)),
]);

final _serverConfig = DtlsConfig(
  credentials: DtlsCredentials.selfSigned(),
  verifyCookie: false,
);

DtlsConnection _server([List<Uint8List>? output]) {
  final connection = DtlsConnection(
    isClient: false,
    config: _serverConfig,
    transmit: (data) => output?.add(data),
  );
  addTearDown(connection.close);
  return connection;
}

void main() {
  test('Handshake fields reject overflow before encoding or advancing', () {
    final reader = Reader(_hex('01ffff'));
    expect(reader.byte(), 1);
    expect(() => reader.take(-1), throwsFormatException);
    expect(() => reader.take(3), throwsFormatException);
    expect(reader.short(), 0xffff);
    reader.finish();
    expect(u16(0xffff), [255, 255]);
    expect(u24(0xffffff), [255, 255, 255]);
    expect(() => u16(-1), throwsFormatException);
    expect(() => u24(-1), throwsFormatException);
    expect(() => vector16(Uint8List(1 << 16)), throwsFormatException);
    final oversized = Uint8List(1 << 24);
    expect(() => vector24(oversized), throwsFormatException);
    expect(() => handshake(1, 0, oversized), throwsFormatException);
    expect(() => handshake(1, 65536, []), throwsFormatException);
    expect(() => handshake(256, 0, []), throwsFormatException);
    expect(handshake(1, 0xabcd, [1, 2]), _hex('01000002abcd0000000000020102'));
  });

  test(
    'Chrome legacy envelope is allowed only for the initial ClientHello',
    () {
      final hello = _hello();
      final packet = plainRecord(22, 2, _fragment(hello, 0, 15))..[2] = 0xff;
      expect(records(packet).single.body, _fragment(hello, 0, 15));
      for (final index in [0, 4, 13, 18, 24]) {
        final changed = Uint8List.fromList(packet);
        changed[index] ^= 1;
        expect(records(changed), isEmpty);
      }
      hello[1] = 0xff;
      expect(
        () => _server().receive(
          plainRecord(22, 0, handshake(1, 0, hello))..[2] = 0xff,
        ),
        throwsFormatException,
      );
    },
  );

  test('Out-of-order and overlapping fragments yield one canonical hello', () {
    final hello = _hello();
    final output = <Uint8List>[];
    final server = _server(output);
    final second = _fragment(hello, 16, hello.length);
    server.receive(plainRecord(22, 1, second));
    server.receive(plainRecord(22, 2, second));
    expect(output, isEmpty);
    server.receive(plainRecord(22, 0, _fragment(hello, 0, 19)));
    server.receive(plainRecord(22, 3, second));
    expect(output.map((packet) => records(packet).single.body.first), [
      2,
      11,
      12,
      14,
    ]);
  });

  test('Rejects conflicting overlaps and large or inconsistent lengths', () {
    final hello = _hello();
    for (final bad in [
      _fragment(hello, 8, 20)..[12] ^= 1,
      _fragment(hello, 12, 20)..[3] += 1,
      _fragment(hello, 12, 20)..[1] = 255,
      _fragment(hello, 12, 20)..[0] = 11,
      _fragment(hello, 12, 12),
    ]) {
      final server = _server();
      server.receive(plainRecord(22, 0, _fragment(hello, 0, 12)));
      expect(
        () => server.receive(plainRecord(22, 1, bad)),
        throwsFormatException,
      );
      expect(server.isClosed, isTrue);
    }
  });

  test('Key expansion reproduces both Pion write keys and salts', () {
    final secret = _hex(
      '916abf9da55973e13614ae0a3f5d3f37b023ba129aee02cc9134338127cd7049'
      '781c8e19fc1eb2a7387ac06ae237344c',
    );
    final seed = [
      ...List.generate(32, (i) => i + 0x70),
      ...List.generate(32, (i) => i),
    ];
    expect(
      prf(secret, 'key expansion', seed, 40),
      _hex(
        '1b7d117c7d5f690bc263cae8ef60af0f1878acc22ad8bdd8c601a617126f6354'
        '0eb20906f781fad2',
      ),
    );
  });

  test('Record layer ignores truncated headers, lengths and invalid tails', () {
    final record = plainRecord(22, 0, Uint8List(12));
    for (var i = 0; i < record.length; i++) {
      expect(records(record.sublist(0, i)), isEmpty);
    }
    final datagram = Uint8List.fromList([...record, ...record, 23, 0xfe]);
    expect(records(datagram).length, 2);
    record[2] = 0xff;
    expect(records(record), isEmpty);
  });

  test('Unauthenticated changes never advance the replay window', () {
    final sender = RecordCipher(Uint8List(16), Uint8List(4));
    final receiver = RecordCipher(Uint8List(16), Uint8List(4));
    addTearDown(sender.dispose);
    addTearDown(receiver.dispose);
    final data = Uint8List.fromList([2, 5, 8]);
    final packet = sender.seal(23, data);
    // Content type, sequence, explicit nonce, ciphertext and tag.
    for (final i in [0, 5, 13, 21, packet.length - 1]) {
      final changed = Uint8List.fromList(packet);
      changed[i] ^= 1;
      expect(receiver.open(records(changed).single), isNull);
    }
    final record = records(packet).single;
    expect(receiver.open(record), data);
    expect(receiver.open(record), isNull);
  });

  test('Only unseen records inside the 64-record window can be reordered', () {
    final sender = RecordCipher(Uint8List(16), Uint8List(4));
    final receiver = RecordCipher(Uint8List(16), Uint8List(4));
    addTearDown(sender.dispose);
    addTearDown(receiver.dispose);
    final packets = List.generate(
      66,
      (i) => records(sender.seal(23, Uint8List.fromList([i]))).single,
    );
    expect(receiver.open(packets[65]), [65]);
    expect(receiver.open(packets[1]), isNull);
    expect(receiver.open(packets[2]), [2]);
    expect(receiver.open(packets[2]), isNull);
    expect(receiver.open(packets[64]), [64]);
  });

  test(
    'Missing EMS, malformed lengths and invalid fragment bounds fail closed',
    () {
      void receiveHello(Uint8List hello) {
        _server().receive(plainRecord(22, 0, handshake(1, 0, hello)));
      }

      expect(
        () => receiveHello(_hello(ems: false)),
        throwsA(isA<HandshakeException>()),
      );
      final hello = _hello();
      for (var i = 0; i < hello.length; i++) {
        expect(
          () => receiveHello(hello.sublist(0, i)),
          throwsA(anyOf(isA<FormatException>(), isA<HandshakeException>())),
        );
      }
      final fragment = handshake(1, 0, hello)..[8] = 1;
      expect(
        () => _server().receive(plainRecord(22, 0, fragment)),
        throwsFormatException,
      );
    },
  );

  test(
    'Hello retries keep the transcript and change record sequence numbers',
    () {
      final output = <Uint8List>[];
      final server = DtlsServer(
        identity: DtlsIdentity(),
        fingerprint: Uint8List(32),
        transmit: output.add,
        onConnected: () => fail('Premature connection'),
        onData: (_) => fail('Premature application data'),
      );
      addTearDown(server.close);
      final hello = handshake(1, 0, _hello());
      server.receive(plainRecord(22, 0, hello));
      server.receive(plainRecord(22, 1, hello));
      expect(output.length, 10);
      for (var i = 0; i < 5; i++) {
        final first = records(output[i]).single;
        final second = records(output[i + 5]).single;
        expect(first.body, second.body);
        expect(first.sequence, i);
        expect(second.sequence, i + 5);
      }
      expect(
        () => server.receive(plainRecord(23, 2, Uint8List(8))),
        throwsFormatException,
      );
      // A failed handshake is terminal. A late CCS cannot reopen it.
      server.receive(plainRecord(20, 3, Uint8List.fromList([1])));
      expect(records(output.last).single.type, 21);
      expect(() => server.send(Uint8List(4)), throwsStateError);
    },
  );
}
