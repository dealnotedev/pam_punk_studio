import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/src/ice/loopback_ice.dart';
import 'package:pam_punk_webrtc/src/ice/loopback_offer.dart';
import 'package:pam_punk_webrtc/src/ice/stun_binding.dart';
import 'package:test/test.dart';

// Chrome 159 localDescription after ICE gathering. Session values, ports,
// mDNS labels and credentials are synthetic.
String _chromeOffer(List<int> ports) => [
  'v=0',
  'o=- 1 2 IN IP4 127.0.0.1',
  's=-',
  't=0 0',
  'a=group:BUNDLE 0',
  'a=extmap-allow-mixed',
  'a=msid-semantic: WMS',
  'm=application 9 UDP/DTLS/SCTP webrtc-datachannel',
  'c=IN IP4 0.0.0.0',
  for (final (i, port) in ports.indexed)
    'a=candidate:${100 + i} 1 udp 2113937151 '
        '${i.toString().padLeft(8, '0')}-0000-4000-8000-000000000000.local '
        '$port typ host generation 0 network-cost 999',
  'a=ice-ufrag:fixture1',
  'a=ice-pwd:publicTestCredential0001',
  'a=ice-options:trickle',
  'a=fingerprint:sha-256 ${List.filled(32, '02').join(':')}',
  'a=setup:actpass',
  'a=mid:0',
  'a=sctp-port:5000',
  'a=max-message-size:262144',
  '',
].join('\r\n');

void main() {
  final fixture = File('test/fixtures/pion/offer.sdp').readAsStringSync();
  final fingerprint = List.filled(32, 'ab').join(':');

  test('Answers the Pion offer with one passive DTLS loopback candidate', () {
    final offer = LoopbackOffer.parse(fixture);
    expect(offer.ports, {49001});
    expect(offer.fingerprint, List.filled(32, 1));
    expect(() => offer.fingerprint[0] = 0, throwsUnsupportedError);
    expect(offer.maxMessageSize, 16384);
    final local = offer.answer(50001, fingerprint);
    final other = offer.answer(50002, fingerprint);
    expect(local.ufrag, isNot(other.ufrag));
    expect(local.password, isNot(other.password));
    expect(local.sdp, contains('a=ice-lite\r\n'));
    expect(local.sdp, contains('a=fingerprint:sha-256 $fingerprint\r\n'));
    expect(local.sdp, contains('a=setup:passive\r\n'));
    expect(local.sdp, contains('a=max-message-size:16384\r\n'));
    expect(local.sdp, contains('a=group:BUNDLE 0\r\n'));
    expect(
      local.sdp,
      endsWith('127.0.0.1 50001 typ host\r\na=end-of-candidates\r\n'),
    );
    expect(
      () => offer.answer(50001, '$fingerprint\r\na=ice-lite'),
      throwsFormatException,
    );
  });

  test('Keeps the MID and observes both peer and local message limits', () {
    final offer = fixture
        .replaceAll('BUNDLE 0', 'BUNDLE app')
        .replaceAll('mid:0', 'mid:app');
    final sdp = LoopbackOffer.parse(offer).answer(50001, fingerprint).sdp;
    expect(sdp, contains('a=group:BUNDLE app\r\n'));
    expect(sdp, contains('a=mid:app\r\n'));
    const size = 'a=max-message-size:1073741823\r\n';
    for (final (attribute, limit) in [
      ('', 16384),
      ('a=max-message-size:0\r\n', 16384),
      ('a=max-message-size:4000\r\n', 4000),
    ]) {
      expect(
        LoopbackOffer.parse(offer.replaceFirst(size, attribute)).maxMessageSize,
        limit,
      );
    }
  });

  test('Chrome mDNS names yield only a bounded set of UDP ports', () {
    final sdp = _chromeOffer([51001, 51002]);
    final offer = LoopbackOffer.parse(sdp);
    expect(offer.ports, {51001, 51002});
    expect(() => offer.ports.add(51003), throwsUnsupportedError);
    expect(offer.fingerprint, List.filled(32, 2));
    final answer = offer.answer(50001, fingerprint).sdp;
    expect(answer, contains('127.0.0.1 50001 typ host'));
    expect(answer, isNot(contains('.local')));
    expect(answer, isNot(contains('trickle')));
    for (final invalid in [
      _chromeOffer([]),
      _chromeOffer(List.generate(17, (i) => 51000 + i)),
      _chromeOffer([0]),
      _chromeOffer([65536]),
      sdp.replaceFirst('udp', 'tcp'),
      sdp.replaceFirst('.local ', '.local.example '),
      sdp.replaceFirst(RegExp(r'[0-9-]+\.local'), '192.0.2.1'),
      sdp.replaceFirst('generation 0', 'generation 0 ufrag other'),
      sdp.replaceFirst('a=ice-options:trickle\r\n', ''),
      sdp.replaceFirst('a=ice-options:trickle', 'a=ice-options:other'),
    ]) {
      expect(() => LoopbackOffer.parse(invalid), throwsFormatException);
    }
  });

  test('Rejects ambiguous SDP and every non-loopback candidate', () {
    for (final invalid in [
      '',
      'x' * 32769,
      fixture.replaceFirst('s=-', 's=-\ra=ice-lite'),
      '${fixture}m=audio 9 UDP/TLS/RTP/SAVPF 111',
      '${fixture}a=setup:actpass',
      fixture.replaceFirst('sha-256', 'sha-1'),
      fixture.replaceFirst('BUNDLE 0', 'BUNDLE 1'),
      fixture.replaceFirst('1073741823', '-1'),
      fixture.replaceFirst('sctp-port:5000', 'sctp-port:5001'),
      fixture.replaceFirst('actpass', 'active'),
      fixture.replaceFirst('a=end-of-candidates', 'a=ice-lite'),
      fixture.replaceFirst('publicTestCredential0001', 'short'),
      fixture.replaceFirst('ufrag fixture1', 'ufrag unknown'),
      fixture.replaceFirst('2 udp', '1 udp'),
      fixture.replaceFirst('udp', 'tcp'),
      fixture.replaceFirst('49001', '0'),
      fixture.replaceFirst('49001', '49002'),
      fixture.replaceFirst('typ host', 'typ relay'),
      fixture.replaceFirst('127.0.0.1', '127.0.0.2'),
      fixture.replaceFirst('127.0.0.1', 'peer.local'),
      fixture.replaceFirst('127.0.0.1', '192.0.2.1'),
    ]) {
      expect(() => LoopbackOffer.parse(invalid), throwsFormatException);
    }
  });

  // Independently calculated with Node's createHmac('sha1') and zlib.crc32.
  // The request has two padding octets after USERNAME.
  final nomination = _hex(
    '000100482112a4420102030405060708090a0b0c0006000a6c6f63616c3a746573740000'
    '00250000802a00080001020304050607002400046e0001ff00080014'
    '53b90bc40e25243aa1101c1aad796dc953395a9180280004a3b64eda',
  );
  const password = 'publicTestCredential0002';
  final binding = StunBinding(username: 'local:test', password: password);
  test('Authenticated nomination echoes transaction ID and XOR address', () {
    final expected = _hex(
      '0101002c2112a4420102030405060708090a0b0c0020000800019e7b5e12a443'
      '00080014b51542a5f082df7ccfdc6bf7f6b8056407dd3d7a80280004aadc884d',
    );
    for (var i = 0; i < 2; i++) {
      final answer = binding.answer(nomination, 49001)!;
      expect(answer.nominated, isTrue);
      expect(answer.response, expected);
    }
  });

  test('Drops bad credentials, corrupt checks, wrong role and duplicate nomination', () {
    final wrongUser = StunBinding(username: 'other:test', password: password);
    final wrongKey = StunBinding(username: 'local:test', password: 'wrong');
    expect(wrongUser.answer(nomination, 49001), isNull);
    expect(wrongKey.answer(nomination, 49001), isNull);
    for (var i = 0; i < nomination.length; i++) {
      expect(binding.answer(nomination.sublist(0, i), 49001), isNull);
      final corrupt = Uint8List.fromList(nomination);
      corrupt[i] ^= 1;
      expect(binding.answer(corrupt, 49001), isNull);
    }
    for (final malformed in [
      '000100482112a4420102030405060708090a0b0c0006000a6c6f63616c3a746573740000'
          '00250000802900080001020304050607002400046e0001ff00080014'
          '13c1201e3b99cb951944d866c57daa5604f63b1780280004ac51e166',
      '0001004c2112a4420102030405060708090a0b0c0006000a6c6f63616c3a746573740000'
          '0025000000250000802a00080001020304050607002400046e0001ff00080014'
          '87cb114f1f2066bfbe8f7f64adfde2ffc6ff3ade802800044613dcda',
    ]) {
      expect(binding.answer(_hex(malformed), 49001), isNull);
    }
  });

  for (final browser in [false, true]) {
    test(
      '${browser ? 'Chrome' : 'Pion'} pins UDP to the first authenticated nomination',
      () async {
        final host = InternetAddress.loopbackIPv4;
        final remote = await RawDatagramSocket.bind(
          host,
          0,
          reuseAddress: false,
        );
        addTearDown(remote.close);
        final other = await RawDatagramSocket.bind(
          host,
          0,
          reuseAddress: false,
        );
        addTearDown(other.close);
        final replies = StreamIterator(
          remote.where((event) => event == RawSocketEvent.read),
        );
        addTearDown(replies.cancel);
        final delivered = <Uint8List>[];
        final ice = LoopbackIce(
          onDatagram: delivered.add,
          onError: (error) => fail('$error'),
        );
        addTearDown(ice.close);
        final offer = browser
            ? _chromeOffer([other.port, remote.port])
            : fixture.replaceAll('49001', remote.port.toString());
        final answer = await ice.answer(offer, fingerprint: fingerprint);
        final port = int.parse(
          RegExp(r'127\.0\.0\.1 (\d+) typ host').firstMatch(answer)![1]!,
        );
        await expectLater(
          ice.answer(offer, fingerprint: fingerprint),
          throwsStateError,
        );
        final payload = Uint8List.fromList([22, 0xfe, 0xfd]);
        Future<Uint8List> reply() async {
          expect(
            await replies.moveNext().timeout(const Duration(seconds: 3)),
            isTrue,
          );
          return remote.receive()!.data;
        }

        // Windows can return zero until the previous write has completed.
        Future<void> send(List<int> bytes, {RawDatagramSocket? from}) async {
          while ((from ?? remote).send(bytes, host, port) == 0) {
            await Future<void>.delayed(const Duration(milliseconds: 1));
          }
        }

        final check = _request(answer, nominate: false);
        final nominate = _request(answer, nominate: true);
        await send(nominate.sublist(0, 20));
        await send(payload);
        await send(check);
        expect(await reply(), hasLength(64));
        expect(delivered, isEmpty);
        expect(() => ice.send(payload), throwsStateError);

        await send(nominate);
        expect(await reply(), hasLength(64));
        // Even a valid check from another signaled port cannot switch DTLS.
        await send(nominate, from: other);
        await send(payload, from: other);
        await send([128]);
        await send(payload);
        await send(check);
        expect(await reply(), hasLength(64));
        expect(delivered, [payload]);
        for (var i = 0; i < 8; i++) {
          ice.send(Uint8List.fromList([22, i]));
        }
        for (var i = 0; i < 8; i++) {
          expect(await reply(), [22, i]);
        }
        await ice.close();
        await ice.close();
        expect(() => ice.send(payload), throwsStateError);
      },
    );
  }
}

Uint8List _hex(String text) => Uint8List.fromList([
  for (var i = 0; i < text.length; i += 2)
    int.parse(text.substring(i, i + 2), radix: 16),
]);

// Build a Pion-shaped check with the random credentials in this UDP answer.
Uint8List _request(String answer, {required bool nominate}) {
  String attribute(String name) =>
      RegExp('a=$name:([^\\r\\n]+)').firstMatch(answer)![1]!;
  final user = ascii.encode("${attribute('ice-ufrag')}:fixture1");
  final key = ascii.encode(attribute('ice-pwd'));
  final body = Uint8List.fromList([
    ..._hex('000100002112a4420102030405060708090a0b0c'),
    0,
    6,
    0,
    user.length,
    ...user,
    ...List.filled((-user.length) % 4, 0),
    if (nominate) ..._hex('00250000'),
    ..._hex('802a00080001020304050607002400046e0001ff'),
  ]);
  body[3] = body.length + 4;
  final mac = Hmac(sha1, key).convert(body).bytes;
  body[3] += 8;
  final signed = [...body, 0, 8, 0, 20, ...mac];
  // Use the gzip footer as an independent IEEE CRC-32 implementation.
  final gzipBytes = Uint8List.fromList(gzip.encode(signed));
  final crc = ByteData.sublistView(
    gzipBytes,
    gzipBytes.length - 8,
  ).getUint32(0, Endian.little);
  final checksum = ByteData(4)..setUint32(0, crc ^ 0x5354554e);
  return Uint8List.fromList([
    ...signed,
    ..._hex('80280004'),
    ...checksum.buffer.asUint8List(),
  ]);
}
