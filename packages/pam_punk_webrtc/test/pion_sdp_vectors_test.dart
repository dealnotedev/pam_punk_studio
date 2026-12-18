import 'dart:convert' show jsonDecode, utf8;
import 'dart:io';

import 'package:pam_punk_webrtc/sdp.dart';
import 'package:test/test.dart';

void main() {
  final vectors = jsonDecode(
    File('test/fixtures/pion/sdp.json').readAsStringSync(),
  ) as Map<String, dynamic>;

  group('pion/sdp v3.0.20', () {
    for (final vector in (vectors['sessions'] as List).cast<Map>()) {
      test('session ${vector['name']}', () {
        final input = vector['input'] as String;
        final bytes = utf8.encode(input);
        if (vector['valid'] == false) {
          expect(() => SessionDescription.parse(input), throwsFormatException);
          expect(
            () => SessionDescription.fromBytes(bytes),
            throwsFormatException,
          );
          return;
        }
        final wire = vector['wire'] as String;
        for (final session in [
          SessionDescription.parse(input),
          SessionDescription.fromBytes(bytes),
        ]) {
          expect(session.marshal(), wire);
          expect(session.marshalBytes(), utf8.encode(wire));
          expect(session.marshalSize(), vector['size']);
        }
        final raw = SessionDescription.fromBytes(bytes, raw: true);
        expect(raw.marshalBytes(), utf8.encode(wire));
        expect(raw.marshalSize(), vector['size']);
      });
    }

    void checkTokens(String section, String Function(String) parse) {
      test(section, () {
        for (final vector in (vectors[section] as List).cast<Map>()) {
          final input = vector['input'] as String;
          if (vector['valid'] == true) {
            expect(parse(input), vector['wire'], reason: input);
          } else {
            expect(() => parse(input), throwsFormatException, reason: input);
          }
        }
      });
    }

    checkTokens('directions', (input) => Direction.parse(input).toString());
    checkTokens('extmaps', (input) => ExtMap.parse(input).marshal());

    test('JSEP builder produces the same session and media lines', () {
      final session = SessionDescription.jsep(identity: true);
      session.origin
        ..sessionId = BigInt.from(123)
        ..sessionVersion = BigInt.from(456);
      final audio = MediaDescription.jsep('audio')
          .withValueAttribute('mid', 'audio')
          .withPropertyAttribute('sendrecv')
          .withIceCredentials('test', 'publicTestCredential0001')
          .withFingerprint('sha-256', 'CC:DD')
          .withCodec(111, 'opus', 48000, 2, 'minptime=10')
          .withCodec(0, 'PCMU', 8000)
          .withMediaSource(42, 'source', 'stream', 'track')
          .withCandidate('1 1 UDP 2113667327 203.0.113.1 54400 typ host')
          .withTransportCcExtMap();
      session
          .withPropertyAttribute('ice-options')
          .withIceTrickleAdvertised()
          .withIceRenomination()
          .withIceSped()
          .withFingerprint('sha-256', 'AA:BB')
          .withValueAttribute('group', 'BUNDLE audio')
          .withMedia(audio);
      expect(session.marshal(), vectors['jsep']);
      expect(
        SessionDescription.parse(session.marshal()).marshal(),
        vectors['jsep'],
      );
    });

    test('codec map and ordered lookup including missing payloads', () {
      final vector = vectors['codecs'] as Map;
      final session = SessionDescription.parse(vector['input'] as String);
      expect(
        session.getCodecMap().map((key, value) => MapEntry('$key', '$value')),
        vector['map'],
      );
      final requested = (vector['requested'] as List).cast<int>();
      expect(
        session.getCodecsForPayloadTypes(requested).map((c) => '$c'),
        vector['selected'],
      );
    });
  });
}
