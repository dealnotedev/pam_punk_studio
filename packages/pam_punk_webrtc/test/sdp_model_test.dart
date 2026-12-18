import 'dart:convert';

import 'package:pam_punk_webrtc/sdp.dart';
import 'package:test/test.dart';

void main() {
  const base = 'v=0\r\no=- 17 2 IN IP4 0.0.0.0\r\ns=-\r\n';
  const timed = '${base}t=0 0\r\n';

  test('A manually built session retains all fields in canonical order', () {
    final session = SessionDescription(
      origin: Origin(sessionId: BigInt.from(17), sessionVersion: BigInt.two),
      sessionInformation: 'Info',
      uri: 'https://example.org/session',
      emailAddress: 'test@example.org',
      phoneNumber: '+1 555 0100',
      connectionInformation: const ConnectionInformation(
        address: Address('224.2.17.12', ttl: 127, range: 2),
      ),
      bandwidth: [Bandwidth('rate', BigInt.one, experimental: true)],
      timeDescriptions: [
        TimeDescription(
          Timing(BigInt.one, BigInt.two),
          repeatTimes: [
            RepeatTime(604800, 3600, offsets: [0, 90000]),
            RepeatTime(7200, 120),
          ],
        ),
        TimeDescription(Timing(BigInt.from(3), BigInt.from(4))),
      ],
      timeZones: [TimeZone(BigInt.one, -3600), TimeZone(BigInt.two, 0)],
      encryptionKey: 'prompt',
      attributes: const [
        Attribute('direction', 'one'),
        Attribute('direction', 'two'),
      ],
      mediaDescriptions: [
        MediaDescription(
          mediaName: MediaName(
            media: 'video',
            port: const RangedPort(49170, range: 2),
            protos: const ['RTP', 'AVP'],
            formats: const ['99', '100'],
          ),
          mediaTitle: 'Camera',
          connectionInformation: const ConnectionInformation(
            addressType: 'IP6',
            address: Address('ff15::101', range: 3),
          ),
          bandwidth: [Bandwidth('AS', BigInt.from(1024))],
          encryptionKey: 'prompt',
          attributes: const [
            Attribute('recvonly'),
            Attribute('direction', 'three'),
          ],
        ),
      ],
    );
    const expected =
        '${base}i=Info\r\nu=https://example.org/session\r\n'
        'e=test@example.org\r\np=+1 555 0100\r\n'
        'c=IN IP4 224.2.17.12/127/2\r\nb=X-rate:1\r\n'
        't=1 2\r\nr=604800 3600 0 90000\r\nr=7200 120\r\nt=3 4\r\n'
        'z=1 -3600 2 0\r\nk=prompt\r\na=direction:one\r\na=direction:two\r\n'
        'm=video 49170/2 RTP/AVP 99 100\r\ni=Camera\r\nc=IN IP6 ff15::101/3\r\n'
        'b=AS:1024\r\nk=prompt\r\na=recvonly\r\na=direction:three\r\n';
    expect(session.marshal(), expected);
    expect(session.marshalSize(), expected.length);
    final read = SessionDescription.parse(expected);
    expect(read.marshal(), expected);
    expect(read.connectionInformation!.address!.address, '224.2.17.12/127/2');
    expect(read.connectionInformation!.address!.ttl, isNull);
    expect(read.bandwidth.single.experimental, isTrue);
    expect(read.timeDescriptions.first.repeatTimes.first.offsets, [0, 90000]);
    expect(read.timeDescriptions.last.repeatTimes, isEmpty);
    expect(read.timeZones.first.offset, -3600);
    expect(read.attribute('direction'), 'one');
    expect(read.attribute('recvonly'), isNull);
    final media = read.mediaDescriptions.single;
    expect(media.mediaName.port.range, 2);
    expect(media.attribute('direction'), 'three');
    expect(media.attribute('recvonly'), '');
  });

  test('Integer domains cover uint64 and signed duration boundaries', () {
    final max = (BigInt.one << 64) - BigInt.one;
    final input =
        'v=0\no=- $max $max IN\ns=-\nb=AS:$max\nt=0 $max\n'
        'r=9223372036854775807 -9223372036854775808 0\nz=$max -1d\n';
    final session = SessionDescription.parse(input);
    expect(session.origin.sessionId, max);
    expect(session.origin.sessionVersion, max);
    expect(session.bandwidth.single.bandwidth, max);
    expect(session.timeDescriptions.single.timing.stopTime, max);
    expect(session.timeZones.single.adjustmentTime, max);
    expect(session.timeZones.single.offset, -86400);
    expect(
      session.marshal(),
      contains('r=9223372036854775807 -9223372036854775808 0\r\n'),
    );
    for (final value in [-BigInt.one, max + BigInt.one]) {
      session.origin.sessionId = value;
      expect(session.marshal, throwsArgumentError);
    }
  });

  test('Parsed flags, multiple colons, duplicates and independent lists', () {
    final session = SessionDescription.parse(
      '${timed}a=flag:\na=key:1:2\na=key:3\n'
      'm=text 9 RTP/AVP 100\na=candidate:test\nm=text 9 RTP/AVP 101\n',
    );
    expect(session.attributes.first.toString(), 'flag');
    expect(session.attribute('key'), '1:2');
    final first = session.mediaDescriptions.first;
    expect(first.attributes.single.isIceCandidate, isTrue);
    first.attributes.clear();
    first.withValueAttribute('key', 'changed');
    expect(session.attribute('key'), '1:2');
    expect(session.mediaDescriptions.last.attributes, isEmpty);
    expect(Attribute.parse(':test').key, ':test');
    expect(const Attribute('Candidate').isIceCandidate, isFalse);
  });

  test('UTF-8 and raw mode preserve their respective byte lengths', () {
    final encoded = utf8.encode('${timed}a=title:Café 東京 🎞\r\n');
    final decoded = SessionDescription.fromBytes(encoded);
    expect(decoded.attribute('title'), 'Café 東京 🎞');
    expect(decoded.marshalSize(), encoded.length);
    expect(decoded.marshalBytes(), encoded);
    final bytes = [...ascii.encode('${timed}a=x:'), 0xff, 0xe9, 13, 10];
    expect(() => SessionDescription.fromBytes(bytes), throwsFormatException);
    final raw = SessionDescription.fromBytes(bytes, raw: true);
    expect(raw.attribute('x')!.codeUnits, [0xff, 0xe9]);
    expect(raw.marshalBytes(), bytes);
    expect(raw.marshalSize(), bytes.length);
    expect(
      () => SessionDescription.fromBytes([0xef, 0xbb, 0xbf, ...encoded]),
      throwsFormatException,
    );
    expect(() => SessionDescription.parse('$timedé'), throwsFormatException);
  });

  test('The size estimate follows Pion for empty formats and negative TTL', () {
    final session = SessionDescription.parse('${timed}m=audio 9 RTP/AVP\n');
    expect(session.marshal(), endsWith('m=audio 9 RTP/AVP \r\n'));
    expect(session.marshalSize(), session.marshalBytes().length - 1);
    session.connectionInformation = const ConnectionInformation(
      address: Address('224.0.0.1', ttl: -1),
    );
    expect(session.marshalSize(), session.marshalBytes().length - 1 + 18);
  });

  test('URI parsing retains raw escapes, host case and opaque scheme data', () {
    String? parse(String uri) =>
        SessionDescription.parse('${base}u=$uri\nt=0 0\n').uri;
    for (final entry in {
      'HTTP://Example.Org:80/a/../b%2fc#id':
          'http://Example.Org:80/a/../b%2fc#id',
      'urn:example:value%ZZ': 'urn:example:value%ZZ',
      'https://a:b:c@host/é?q=a b#with space':
          'https://a:b%3Ac@host/%C3%A9?q=a b#with%20space',
      'https://[fe80::1%25eth0]:443/path': 'https://[fe80::1%25eth0]:443/path',
      '//host/path#': '//host/path',
      'relative path?': 'relative%20path?',
    }.entries) {
      expect(parse(entry.key), entry.value);
    }
    for (final uri in [
      'https://[bad]',
      '//host:no',
      '1:2',
      '%',
      'http://bad host/',
      'a\tb',
      'http://%43/',
      'http://[::1%25]/',
    ]) {
      expect(() => parse(uri), throwsFormatException, reason: uri);
    }
  });

  test('SDP syntax errors do not expose private field contents', () {
    expect(
      () => SessionDescription.parse('${timed}a=ice-pwd:private'),
      throwsA(
        isA<FormatException>().having(
          (e) => e.toString(),
          'diagnostic',
          isNot(contains('private')),
        ),
      ),
    );
  });
}
