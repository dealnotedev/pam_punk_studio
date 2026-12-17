import 'dart:io';

import 'package:pam_punk_webrtc/ice.dart';
import 'package:pam_punk_webrtc/sdp.dart';
import 'package:pam_punk_webrtc/src/ice/description.dart';
import 'package:pam_punk_webrtc/src/ice/loopback_offer.dart';
import 'package:test/test.dart';

void main() {
  final fixture = File('test/fixtures/pion/offer.sdp').readAsStringSync();
  final fingerprint = List.filled(32, 'ab').join(':');
  const password = 'publicTestCredential0002';
  const host = 'a=candidate:1 1 udp 2130706431 192.0.2.11 50001 typ host';
  const connection = 'c=IN IP4 0.0.0.0';

  String answer(DataOffer offer, List<IceCandidate> candidates) => offer.answer(
    ufrag: 'local',
    password: password,
    candidates: candidates,
    fingerprint: fingerprint,
    renomination: offer.renomination,
  );

  test('Both peers accept LF, CRLF and a missing final line terminator', () {
    for (final text in [
      fixture,
      fixture.trimRight(),
      fixture.replaceAll('\r\n', '\n'),
      fixture.replaceAll('\r\n', '\n').trimRight(),
    ]) {
      expect(DataOffer.parse(text).candidates.single.port, 49001);
      expect(LoopbackOffer.parse(text).ports, {49001});
    }
  });

  test('Typed session defaults, media ICE overrides and a fresh JSEP answer', () {
    final offer = SessionDescription.parse(fixture)
      ..connectionInformation = const ConnectionInformation(
        addressType: 'IP6',
        address: Address('2001:db8::a'),
      )
      ..withIceTrickleAdvertised()
      ..withIceRenomination()
      ..withIceSped()
      ..withValueAttribute('ice-ufrag', 'session')
      ..withValueAttribute('ice-pwd', password)
      ..withValueAttribute('x-vendor', 'a:b:c');
    offer.mediaDescriptions.single.connectionInformation = null;
    final parsed = DataOffer.parse(offer.marshal());
    expect(parsed.ufrag, 'fixture1');
    expect(parsed.password, 'publicTestCredential0001');
    expect(parsed.candidates.single.address, '127.0.0.1');
    expect(parsed.trickle, isTrue);
    expect(parsed.renomination, isTrue);
    expect(parsed.endOfCandidates, isTrue);
    expect(() => LoopbackOffer.parse(offer.marshal()), throwsFormatException);

    const tcp =
        'a=candidate:2 1 tcp 1518280447 2001:db8::2 9 typ host tcptype active';
    final text = answer(parsed, [
      IceCandidate.parse(host),
      IceCandidate.parse(tcp),
    ]);
    final local = SessionDescription.parse(text);
    expect(local.marshal(), text);
    expect(local.origin.sessionId.bitLength, lessThanOrEqualTo(63));
    expect(local.origin.sessionVersion, BigInt.one);
    expect(local.origin.unicastAddress, '0.0.0.0');
    expect(local.timeDescriptions.single.timing.toString(), '0 0');
    expect(local.attributes.map((a) => a.toString()), [
      'ice-options:trickle renomination',
      'fingerprint:sha-256 $fingerprint',
      'group:BUNDLE 0',
    ]);
    final media = local.mediaDescriptions.single;
    expect(
      media.mediaName.toString(),
      'application 9 UDP/DTLS/SCTP webrtc-datachannel',
    );
    expect(media.connectionInformation?.address?.address, '0.0.0.0');
    expect(media.attributes.map((a) => 'a=$a'), [
      'a=setup:passive',
      'a=mid:0',
      'a=sendrecv',
      'a=sctp-port:5000',
      'a=max-message-size:16384',
      'a=ice-ufrag:local',
      'a=ice-pwd:$password',
      host,
      tcp,
      'a=end-of-candidates',
    ]);
  });

  test(
    'Loopback returns only its ephemeral credentials and local endpoint',
    () {
      final offer = SessionDescription.parse(fixture);
      offer.attributes.removeWhere((a) => a.key == attrKeyGroup);
      final reply = LoopbackOffer.parse(offer.marshal())
          .answer(49090, fingerprint);
      final session = SessionDescription.parse(reply.sdp);
      expect(session.marshal(), reply.sdp);
      expect(session.origin.unicastAddress, '127.0.0.1');
      expect(session.attribute(attrKeyGroup), isNull);
      expect(session.attribute(attrKeyIceLite), '');
      expect(session.attribute('fingerprint'), 'sha-256 $fingerprint');
      final media = session.mediaDescriptions.single;
      expect(media.attribute('ice-ufrag'), reply.ufrag);
      expect(media.attribute('ice-pwd'), reply.password);
      expect(
        media.attribute(attrKeyCandidate),
        '1 1 udp 2130706431 127.0.0.1 49090 typ host',
      );
      expect(media.attribute(attrKeyEndOfCandidates), '');
      expect(reply.sdp, isNot(contains('fixture1')));
      expect(reply.sdp, isNot(contains('publicTestCredential0001')));
    },
  );

  test(
    'Pion compatibility normalizations do not relax either offer profile',
    () {
      // Each document has a valid representation in the general SDP model.
      final unsupported = [
        fixture.replaceFirst('o=- 1 1 IN IP4 0.0.0.0', 'o=- 1 1 IN'),
        fixture.replaceFirst('s=-', 's=-\r\n'),
        fixture.replaceFirst('t=0 0', 't=0 0\r\nt=0 0'),
        fixture.replaceFirst('t=0 0', 'b=AS:32\r\nt=0 0'),
        fixture.replaceFirst('t=0 0', 't=0 0\r\nk=prompt'),
        fixture.replaceFirst('t=0 0', 't=0 0\r\nr=1h 20m 0'),
        fixture.replaceFirst('application 9', 'application 9/2'),
        fixture.replaceFirst('application 9', 'application +9'),
        fixture.replaceFirst('application 9', 'application  9'),
        fixture.replaceFirst('UDP/DTLS/SCTP', 'TCP/DTLS/SCTP'),
        fixture.replaceFirst('webrtc-datachannel', 'webrtc-datachannel 0'),
        fixture.replaceFirst(connection, 'c=IN IP4 192.0.2.1\r\n$connection'),
        fixture.replaceFirst(connection, 'c=IN IP6 0.0.0.0'),
        fixture.replaceFirst('a=sendrecv', 'a=sendrecv:'),
        fixture.replaceFirst('a=end-of-candidates', 'a=end-of-candidates:'),
        fixture.replaceFirst('a=mid:0', 'a=mid:0\r\na=mid:0'),
        fixture.replaceFirst('a=candidate:', 'a=candidate:candidate:'),
        fixture.replaceFirst('a=ice-pwd:', 'a=ice-pwd:\r\na=ice-pwd:'),
        '${fixture}m=audio 9 RTP/AVP 0\r\n',
      ];
      for (final (index, text) in unsupported.indexed) {
        expect(
          () => SessionDescription.parse(text),
          returnsNormally,
          reason: 'case $index',
        );
        expect(
          () => DataOffer.parse(text),
          throwsFormatException,
          reason: 'case $index',
        );
        expect(
          () => LoopbackOffer.parse(text),
          throwsFormatException,
          reason: 'case $index',
        );
      }
    },
  );

  test(
    'Only the full peer permits session and media connection defaults together',
    () {
      final text = fixture.replaceFirst('t=0 0', 'c=IN IP6 ::\r\nt=0 0');
      expect(DataOffer.parse(text).candidates.single.address, '127.0.0.1');
      expect(() => LoopbackOffer.parse(text), throwsFormatException);
      final missing = fixture.replaceFirst('$connection\r\n', '');
      expect(() => DataOffer.parse(missing), throwsFormatException);
      expect(() => LoopbackOffer.parse(missing), throwsFormatException);
    },
  );

  test(
    'Offer profiles enforce byte limits and the full peer bounds extensions',
    () {
      final padded = fixture.replaceFirst(
        's=-',
        's=-${'x' * (32768 - fixture.length)}',
      );
      expect(DataOffer.parse(padded).ufrag, 'fixture1');
      expect(LoopbackOffer.parse(padded).ufrag, 'fixture1');
      for (final malformed in [
        padded.replaceFirst('s=-', 's=--'),
        fixture.replaceFirst('s=-', 's=\u00e9'),
        fixture.replaceFirst('a=mid:0', 'a=mid:\t0'),
      ]) {
        expect(() => DataOffer.parse(malformed), throwsFormatException);
        expect(() => LoopbackOffer.parse(malformed), throwsFormatException);
      }
      final count = '\n'.allMatches(fixture).length;
      final full = fixture + 'a=x-vendor:opaque\r\n' * (128 - count);
      expect(DataOffer.parse(full).ufrag, 'fixture1');
      expect(() => DataOffer.parse('${full}a=x-extra'), throwsFormatException);
    },
  );

  test(
    'Local answer validates every candidate and bounds the serialized size',
    () {
      final parsed = DataOffer.parse(fixture);
      final long = IceCandidate.parse(
        '$host vendor1 ${'v' * 256} vendor2 ${'v' * 256}',
      );
      for (final invalid in [
        <IceCandidate>[],
        [IceCandidate.parse(host.replaceFirst(' 1 udp', ' 2 udp'))],
        [IceCandidate.parse(host.replaceFirst('typ host', 'typ prflx'))],
        [IceCandidate.parse('$host ufrag stale')],
        List.filled(65, IceCandidate.parse(host)),
        List.filled(64, long),
      ]) {
        expect(() => answer(parsed, invalid), throwsFormatException);
      }
      final loopback = LoopbackOffer.parse(fixture);
      for (final port in [0, 65536]) {
        expect(() => loopback.answer(port, fingerprint), throwsFormatException);
      }
    },
  );
}
