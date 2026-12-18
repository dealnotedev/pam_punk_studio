// Cases adapted from pion/sdp v3.0.20 jsep_test.go, direction_test.go,
// extmap_test.go and util_test.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'package:pam_punk_webrtc/sdp.dart';
import 'package:test/test.dart';

const _opus = 'minptime=10;useinbandfec=1';
const _h264 = 'profile-level-id=42e01f;level-asymmetry-allowed=1';
const _h264Mode1 = '$_h264;packetization-mode=1';
const _h264Other = 'profile-level-id=42e01e; packetization-mode=1';
const _vp = 'max-fs=12288;max-fr=60';

SessionDescription _video() {
  final media = MediaDescription.jsep('video');
  // Pion supports attributes stored entirely in the key.
  for (final line in [
    'fmtp:126 $_h264Mode1',
    'fmtp:97 $_h264',
    'fmtp:98 $_h264Other',
    'fmtp:120 $_vp',
    'fmtp:121 $_vp',
    'rtpmap:120 VP8/90000',
    'rtpmap:121 VP9/90000',
    'rtpmap:126 H264/90000',
    'rtpmap:97 H264/90000',
    'rtpmap:98 H264/90000',
    'rtcp-fb:97 ccm fir',
    'rtcp-fb:97 nack',
    'rtcp-fb:97 nack pli',
    'rtcp-fb:* transport-cc',
    'rtcp-fb:* nack',
  ]) {
    media.withPropertyAttribute(line);
  }
  return SessionDescription.jsep().withMedia(media);
}

void main() {
  group('JSEP', () {
    test('session defaults and optional identity', () {
      final session = SessionDescription.jsep();
      expect(session.version, 0);
      expect(session.origin.username, '-');
      expect(session.origin.networkType, 'IN');
      expect(session.origin.addressType, 'IP4');
      expect(session.origin.unicastAddress, '0.0.0.0');
      expect(session.sessionName, '-');
      final timing = session.timeDescriptions.single.timing;
      expect(timing.startTime, BigInt.zero);
      expect(timing.stopTime, BigInt.zero);
      expect(session.attributes, isEmpty);
      expect(
        SessionDescription.jsep(identity: true).attributes.single.toString(),
        'identity',
      );
    });

    test('session IDs span the non-negative 63-bit range', () {
      var min = BigInt.one << 63;
      var max = BigInt.zero;
      for (var i = 0; i < 10000; i++) {
        final id = newSessionId();
        if (id < min) min = id;
        if (id > max) max = id;
      }
      expect(min, greaterThanOrEqualTo(BigInt.zero));
      expect(min, lessThan(BigInt.one << 60));
      expect(max, greaterThan(BigInt.from(7) << 60));
      expect(max, lessThan(BigInt.one << 63));
    });

    test('session attributes and media append in place', () {
      final session = SessionDescription.jsep();
      final media = MediaDescription.jsep('audio');
      final result = session
          .withPropertyAttribute(attrKeyRtcpMux)
          .withValueAttribute(attrKeyMid, 'audio')
          .withFingerprint('sha-256', 'test')
          .withMedia(media);
      expect(result, same(session));
      expect(session.mediaDescriptions.single, same(media));
      expect(session.attributes.map((a) => a.toString()), [
        'rtcp-mux',
        'mid:audio',
        'fingerprint:sha-256 test',
      ]);
    });

    test('ICE options share one line and preserve call order', () {
      final session = SessionDescription.jsep().withIceTrickleAdvertised();
      expect(session.attributes.single.value, 'trickle');
      session.withIceRenomination();
      expect(
        session.attributes.single.toString(),
        'ice-options:trickle renomination',
      );
      final reversed = SessionDescription.jsep()
          .withIceRenomination()
          .withIceTrickleAdvertised();
      expect(reversed.attributes.single.value, 'renomination trickle');
      final sped = SessionDescription.jsep().withIceSped();
      expect(sped.attributes.single.toString(), 'ice-options:sped');
      expect(
        SessionDescription.jsep()
            .withIceTrickleAdvertised()
            .withIceSped()
            .attributes
            .single
            .value,
        'trickle sped',
      );
    });

    test('only the first ICE options attribute changes, even if empty', () {
      final session = SessionDescription.jsep()
          .withPropertyAttribute(attrKeyIceOptions)
          .withValueAttribute(attrKeyIceOptions, 'other')
          .withIceSped()
          .withIceSped();
      expect(session.attributes.map((a) => a.value), ['sped sped', 'other']);
    });

    test('media defaults ignore the legacy second argument', () {
      final media = MediaDescription.jsep('video', ['96', '97']);
      expect(media.mediaName.media, 'video');
      expect(media.mediaName.port.value, 9);
      expect(media.mediaName.protos, ['UDP', 'TLS', 'RTP', 'SAVPF']);
      expect(media.mediaName.formats, isEmpty);
      expect(media.connectionInformation.toString(), 'IN IP4 0.0.0.0');
    });

    test('media properties, credentials, fingerprints and candidates', () {
      final media = MediaDescription.jsep('audio');
      final result = media
          .withPropertyAttribute(attrKeyRtcpMux)
          .withValueAttribute(attrKeyMid, 'audio')
          .withFingerprint('sha-256', 'test-fingerprint')
          .withIceCredentials('test-ufrag', 'test-pwd')
          .withCandidate('1 1 udp 42 192.0.2.1 2000 typ host');
      expect(result, same(media));
      expect(media.attributes.map((a) => a.toString()), [
        'rtcp-mux',
        'mid:audio',
        'fingerprint:sha-256 test-fingerprint',
        'ice-ufrag:test-ufrag',
        'ice-pwd:test-pwd',
        'candidate:1 1 udp 42 192.0.2.1 2000 typ host',
      ]);
      expect(media.attributes.last.isIceCandidate, isTrue);
    });

    test('media codecs, optional fields and source labels', () {
      final media = MediaDescription.jsep('audio')
          .withCodec(111, 'opus', 48000, 2, _opus)
          .withMediaSource(
            1234567890,
            'test-cname',
            'test-stream',
            'test-label',
          )
          .withCodec(0, 'PCMU', 8000);
      expect(media.mediaName.formats, ['111', '0']);
      expect(media.attributes.map((a) => a.toString()), [
        'rtpmap:111 opus/48000/2',
        'fmtp:111 $_opus',
        'ssrc:1234567890 cname:test-cname',
        'ssrc:1234567890 msid:test-stream test-label',
        'ssrc:1234567890 mslabel:test-stream',
        'ssrc:1234567890 label:test-label',
        'rtpmap:0 PCMU/8000',
      ]);
    });

    test('builder integer widths are enforced before mutation', () {
      final media = MediaDescription.jsep('audio');
      expect(() => media.withCodec(-1, 'x', 0), throwsRangeError);
      expect(() => media.withCodec(256, 'x', 0), throwsRangeError);
      expect(() => media.withCodec(1, 'x', 1 << 32), throwsRangeError);
      expect(() => media.withCodec(1, 'x', 0, 65536), throwsRangeError);
      expect(() => media.withMediaSource(-1, '', '', ''), throwsRangeError);
      expect(media.attributes, isEmpty);
      expect(media.mediaName.formats, isEmpty);
    });
  });

  test('direction tokens are case sensitive, unknown has no token', () {
    expect(Direction.unknown.toString(), '');
    for (final entry in {
      'sendrecv': Direction.sendRecv,
      'sendonly': Direction.sendOnly,
      'recvonly': Direction.recvOnly,
      'inactive': Direction.inactive,
    }.entries) {
      expect(Direction.parse(entry.key), entry.value);
      expect(entry.value.toString(), entry.key);
    }
    for (final value in ['', 'notadirection', 'SENDRECV']) {
      expect(() => Direction.parse(value), throwsFormatException);
    }
  });

  test('connection roles retain Pion labels', () {
    expect(ConnectionRole.values.map((role) => role.toString()), [
      'Unknown',
      'active',
      'passive',
      'actpass',
      'holdconn',
    ]);
  });

  group('extmap', () {
    test('URI fragments, optional directions and extension attributes', () {
      for (final value in [
        'extmap:1 http://example.com/082005/ext.htm#ttime',
        'extmap:2/sendrecv http://example.com/082005/ext.htm#xmeta short',
        'extmap:246/recvonly $audioLevelUri vad',
      ]) {
        expect(ExtMap.parse(value).marshal(), value);
      }
      final map = ExtMap.parse(
        'a=extmap:\t+5/sendonly  $audioLevelUri\u0085vad',
      );
      expect(map.value, 5);
      expect(map.uri, audioLevelUri);
      expect(map.direction, Direction.sendOnly);
      expect(map.extAttr, 'vad');
      expect(map.clone().key, 'extmap');
      expect(map.clone().value, '5/sendonly $audioLevelUri vad');
    });

    test('Pion ignores extra directions and multi-token extensions', () {
      final map = ExtMap.parse('other:1/a/b $sdesMidUri x y');
      expect(map.marshal(), 'extmap:1 $sdesMidUri');
      expect(const ExtMap(value: 7).marshal(), 'extmap:7');
    });

    test('malformed headers, IDs, directions and URIs fail', () {
      for (final value in [
        '',
        'extmap 1 example.com',
        'extmap:1',
        'extmap:0 $sdesMidUri',
        'extmap:247 $sdesMidUri',
        'extmap:257/sendrecv http://example.com/082005/ext.htm#xmeta short',
        'extmap:2/blorg http://example.com/082005/ext.htm#xmeta short',
        'extmap:1/not-a-dir http://example.com',
        'extmap:1 http://example.com/%zz',
        'extmap:0x10 $sdesMidUri',
        'extmap:\ufeff1 $sdesMidUri',
      ]) {
        expect(() => ExtMap.parse(value), throwsFormatException, reason: value);
      }
    });

    test('JSEP uses transport CC ID 3 and stores the full property key', () {
      const ext = ExtMap(value: 3, uri: transportCcUri);
      const expected =
          'extmap:3 http://www.ietf.org/id/draft-holmer-rmcat-transport-wide-cc-extensions-01';
      expect(defExtMapValueTransportCc, 2);
      expect(ext.marshal(), expected);
      final media = MediaDescription.jsep('audio');
      expect(media.withExtMap(ext), same(media));
      expect(media.withTransportCcExtMap(), same(media));
      expect(media.attributes.map((a) => a.key), [expected, expected]);
      expect(media.attributes.map((a) => a.value), ['', '']);
      expect(ext.clone().key, 'extmap');
      expect(ext.clone().value, '3 $transportCcUri');
    });
  });

  group('codec lookup', () {
    test('static payloads work without rtpmap or a media section', () {
      final session = SessionDescription.jsep();
      final codecs = session.getCodecsForPayloadTypes([0, 8, 9]);
      expect(codecs.map((c) => c.name), ['PCMU', 'PCMA', 'G722']);
      expect(codecs.map((c) => c.clockRate), everyElement(8000));
      expect(codecs.map((c) => c.rtcpFeedback), everyElement(isEmpty));
    });

    test('resolve codecs by name and unordered format parameters', () {
      final session = _video();
      for (final (name, fmtp, type) in [
        ('VP8', '', 120),
        ('vp9', '', 121),
        ('H264', _h264, 97),
        ('H264', 'level-asymmetry-allowed=1;profile-level-id=42e01f', 97),
        ('H264', _h264Mode1, 126),
        ('h264', 'packetization-mode=1;profile-level-id=42e01e', 98),
      ]) {
        expect(
          session.getPayloadTypeForCodec(Codec(name: name, fmtp: fmtp)),
          type,
        );
      }
    });

    test('merge rtpmap, fmtp and wildcard feedback into each payload', () {
      final session = _video();
      for (final (type, name, fmtp) in [
        (120, 'VP8', _vp),
        (121, 'VP9', _vp),
        (126, 'H264', _h264Mode1),
        (97, 'H264', _h264),
        (98, 'H264', _h264Other),
      ]) {
        final codec = session.getCodecForPayloadType(type);
        expect(codec.payloadType, type);
        expect(codec.name, name);
        expect(codec.clockRate, 90000);
        expect(codec.fmtp, fmtp);
        expect(
          codec.rtcpFeedback,
          type == 97
              ? ['ccm fir', 'nack', 'nack pli', 'transport-cc']
              : ['transport-cc', 'nack'],
        );
      }
      expect(session.getCodecForPayloadType(0).rtcpFeedback, [
        'transport-cc',
        'nack',
      ]);
      final requested = session.getCodecsForPayloadTypes([120, 121, 42, 120]);
      expect(requested.map((c) => c.payloadType), [120, 121, 120]);
    });

    test('optional encoding parameters and codec display', () {
      final session = SessionDescription.jsep().withMedia(
        MediaDescription.jsep('audio')
            .withValueAttribute('rtpmap', '111 opus/48000')
            .withValueAttribute('rtpmap', '96 MP4A-LATM/44100/2'),
      );
      expect(session.getCodecForPayloadType(111).encodingParameters, '');
      final audio = session.getCodecForPayloadType(96);
      expect(audio.name, 'MP4A-LATM');
      expect(audio.clockRate, 44100);
      expect(audio.encodingParameters, '2');
      const opus = Codec(
        payloadType: 111,
        name: 'opus',
        clockRate: 48000,
        encodingParameters: '2',
        fmtp: _opus,
        rtcpFeedback: ['nack', 'pli'],
      );
      expect(opus.toString(), '111 opus/48000/2 ($_opus) [nack, pli]');
    });

    test('first nonempty fields win across media sections', () {
      final session = SessionDescription.jsep()
          .withValueAttribute('rtpmap', '125 session/5')
          .withMedia(
            MediaDescription.jsep('audio')
                .withValueAttribute('rtpmap', '0 Other/42')
                .withValueAttribute('rtpmap', '111 opus')
                .withValueAttribute('fmtp', '111 first')
                .withValueAttribute('rtcp-fb', '* nack')
                .withValueAttribute('rtcp-fb', '111 nack'),
          )
          .withMedia(
            MediaDescription.jsep('audio')
                .withValueAttribute('rtpmap', '111 second/48000/2/ignored')
                .withValueAttribute('fmtp', '111 second')
                .withValueAttribute('rtcp-fb', '111 nack')
                .withValueAttribute('rtcp-fb', '* nack'),
          );
      final codecs = session.getCodecMap();
      expect(codecs[0].toString(), '0 PCMU/8000/ () [nack]');
      expect(codecs[111].toString(), '111 opus/48000/2 (first) [nack, nack]');
      expect(codecs.containsKey(125), isFalse);
    });

    test('ignore malformed attributes without creating partial codecs', () {
      final media = MediaDescription.jsep('audio');
      for (final attribute in [
        'rtpmap:111',
        'rtpmap111 opus/48000',
        'rtpmap:xx opus/48000',
        'rtpmap:111 opus/notanumber',
        'rtpmap:+111 opus/48000',
        'rtpmap:111 opus/4294967296',
        'rtpmap:111 opus/0x10',
        'rtpmap:111  opus/48000',
        'rtpmap:256 opus/48000',
        'fmtp:111',
        'fmtp111 a=b;c=d',
        'fmtp:xx profile-level-id=42e01f;packetization-mode=1',
        'rtcp-fb:97',
        'rtcp-fb97 nack',
        'rtcp-fb:xx nack',
        'rtcp-fb:256 nack',
      ]) {
        media.withPropertyAttribute(attribute);
      }
      final codecs = SessionDescription.jsep().withMedia(media).getCodecMap();
      expect(codecs.keys, unorderedEquals([0, 8, 9]));
      expect(codecs.values.map((c) => c.rtcpFeedback), everyElement(isEmpty));
    });

    test('missing payload or mismatched fields fail single lookups', () {
      final session = _video();
      expect(() => session.getCodecForPayloadType(42), throwsStateError);
      for (final wanted in const [
        Codec(name: 'doesnotexist'),
        Codec(clockRate: 44100),
        Codec(encodingParameters: '1'),
        Codec(fmtp: 'packetization-mode=0; profile-level-id=42e01e'),
      ]) {
        expect(() => session.getPayloadTypeForCodec(wanted), throwsStateError);
      }
    });

    test(
      'codec matching sorts fmtp before trimming and skips no-op filters',
      () {
        final session = SessionDescription.jsep().withMedia(
          MediaDescription.jsep('video')
              .withCodec(99, 'H264', 90000, 0, 'a=1; b=2')
              .withCodec(96, 'H264', 90000, 0, 'a=1;b=2'),
        );
        expect(session.getPayloadTypeForCodec(const Codec(name: 'h264')), 99);
        expect(
          session.getPayloadTypeForCodec(
            const Codec(
              payloadType: 42,
              name: 'h264',
              clockRate: 90000,
              fmtp: 'b=2;a=1',
              rtcpFeedback: ['nack'],
            ),
          ),
          96,
        );
      },
    );
  });
}
