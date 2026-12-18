// Priorities adapted from pion/ice v4 candidatepair_test.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:io';

import 'package:pam_punk_webrtc/src/ice/candidate.dart';
import 'package:pam_punk_webrtc/src/ice/description.dart';
import 'package:test/test.dart';

void main() {
  final offer = File('test/fixtures/pion/offer.sdp').readAsStringSync();
  final fingerprint = List.filled(32, 'ab').join(':');
  const pwd = 'publicTestCredential0002';
  const host = 'a=candidate:1 1 udp 2130648831 192.168.1.17 50091 typ host';
  const reflexive =
      'a=candidate:2 1 udp 1694498815 203.0.113.8 32199 typ srflx '
      'raddr 192.168.1.17 rport 50091';
  const relay =
      'a=candidate:3 1 udp 16777215 2001:db8::a 32198 typ relay '
      'raddr :: rport 0 generation 0';
  const dns =
      'a=candidate:4 1 udp 2113937151 '
      '00000000-0000-4000-8000-000000000000.local 50002 typ host generation 0 network-cost 999';
  const tcp =
      'a=candidate:5 1 tcp 1518280447 192.168.1.17 9 typ host tcptype active';
  String replaceCandidates(List<String> candidates) =>
      '${offer.substring(0, offer.indexOf('a=candidate:'))}${candidates.join('\r\n')}\r\n';

  test(
    'Pion IPv4 host foundation, priority and role-dependent pair ordering',
    () {
      expect(
        IceCandidate.foundationFor(IceCandidateType.host, '127.0.0.1'),
        '2878742611',
      );
      final c = DataOffer.parse(offer).candidates.single;
      final preference = 0xff1e;
      int priority(IceCandidateType t) =>
          IceCandidate.priorityFor(t, localPreference: preference);
      expect(priority(IceCandidateType.host), c.priority);
      expect(c.peerReflexivePriority, priority(IceCandidateType.prflx));
      expect(
        IceCandidate.pairPriority(c.priority, c.priority, controlling: false),
        9151067050536279807,
      );
      for (final (type, expected) in [
        (IceCandidateType.srflx, 7277569605986361088),
        (IceCandidateType.prflx, 7998145546197868288),
      ]) {
        expect(
          IceCandidate.pairPriority(
            c.priority,
            priority(type),
            controlling: true,
          ),
          expected,
        );
        expect(
          IceCandidate.pairPriority(
            c.priority,
            priority(type),
            controlling: false,
          ),
          expected - 1,
        );
      }
    },
  );

  test(
    'Public and private IPv4, IPv6 and opaque mDNS survive candidate parsing',
    () {
      for (final candidate in [
        host,
        reflexive,
        relay,
        dns,
        host.replaceFirst('192.168.1.17', '8.8.8.8'),
      ]) {
        expect(IceCandidate.parse(candidate).toSdp(), candidate);
        expect(IceCandidate.parse(candidate.substring(2)).toSdp(), candidate);
      }
      final parsed = DataOffer.parse(
        replaceCandidates([dns, tcp, host, reflexive, relay]),
      );
      expect(parsed.candidates.map((c) => c.type), [
        IceCandidateType.host,
        IceCandidateType.host,
        IceCandidateType.host,
        IceCandidateType.srflx,
        IceCandidateType.relay,
      ]);
      expect(parsed.candidates.first.isMdns, isTrue);
      expect(() => parsed.candidates.clear(), throwsUnsupportedError);
      expect(() => parsed.fingerprint[0] = 0, throwsUnsupportedError);
      expect(parsed.candidates[1].tcpType, IceTcpType.active);
      expect(
        DataOffer.parse(replaceCandidates([tcp])).candidates.single.toSdp(),
        tcp,
      );
      expect(IceCandidate.parseUdp(tcp), isNull);
    },
  );

  test(
    'Invalid addresses and malformed extensions cannot become ICE targets',
    () {
      IceCandidate local(Map<String, String> extensions) => IceCandidate(
        foundation: '1',
        type: IceCandidateType.host,
        priority: 123,
        address: '192.0.2.1',
        port: 55000,
        extensions: extensions,
      );
      expect(local({'UFrag': 'remote'}).extensions['ufrag'], 'remote');
      expect(
        () => local({'UFrag': 'remote', 'ufrag': 'other'}),
        throwsFormatException,
      );
      expect(
        () => local({for (var i = 0; i < 10; i++) 'ext$i': 'x' * 240}),
        throwsFormatException,
      );
      for (final value in [
        '0.0.0.0',
        '255.255.255.255',
        '224.0.1.1',
        '::',
        '::ffff:c000:102',
        'ff02::1',
        'fe80::1%4',
        'invalid.example',
        'host.local.example',
        '127.1',
        '::ffff:127.0.0.1',
      ]) {
        expect(
          () => IceCandidate.parse(host.replaceFirst('192.168.1.17', value)),
          throwsFormatException,
          reason: value,
        );
      }
      for (final candidate in [
        '$host generation 0 generation 0',
        '$host ufrag bogus',
        '$host network-cost',
        '$host raddr 192.0.2.1 rport 21',
        '$host\r\na=setup:active',
        host.replaceFirst('2130648831', '2147483648'),
        host.replaceFirst('50091', '65536'),
        host.replaceFirst('50091', '0'),
        host.replaceFirst(' 1 udp', ' 0 udp'),
        reflexive.replaceFirst(' rport 50091', ''),
        tcp.replaceFirst('active', 'other'),
      ]) {
        expect(
          () => DataOffer.parse(replaceCandidates([candidate])),
          throwsFormatException,
          reason: candidate,
        );
      }
    },
  );

  test('Media credentials, setup and fingerprint take precedence over session defaults', () {
    final sdp = replaceCandidates([host])
        .replaceFirst(
          't=0 0',
          't=0 0\r\na=ice-lite\r\na=ice-ufrag:session\r\na=ice-pwd:$pwd\r\na=setup:active',
        )
        .replaceFirst(
          'a=mid:0',
          'a=mid:0\r\na=fingerprint:sha-256 $fingerprint\r\na=extmap-allow-mixed',
        )
        .replaceFirst('1073741823', '4000');
    final parsed = DataOffer.parse(sdp);
    expect(parsed.iceLite, isTrue);
    expect(parsed.ufrag, 'fixture1');
    expect(parsed.password, 'publicTestCredential0001');
    expect(parsed.fingerprint, List.filled(32, 171));
    expect(parsed.maxMessageSize, 4000);
    final answer = parsed.answer(
      ufrag: 'answer',
      password: pwd,
      fingerprint: fingerprint,
      candidates: [IceCandidate.parse(host), IceCandidate.parse(reflexive)],
    );
    expect(answer, contains('a=group:BUNDLE 0\r\n'));
    expect(answer, contains('a=setup:passive\r\n'));
    expect(answer, isNot(contains('ice-lite')));
    expect(answer, endsWith('$host\r\n$reflexive\r\na=end-of-candidates\r\n'));
    expect(
      () => parsed.answer(
        ufrag: 'answer',
        password: pwd,
        fingerprint: '$fingerprint\r\na=ice-lite',
        candidates: [IceCandidate.parse(host)],
      ),
      throwsFormatException,
    );
  });

  test('Invalid sessions, ambiguous attributes, stale ICE and incompatible sections are rejected', () {
    for (final invalid in [
      '',
      'v=0\r\n',
      'x' * 32769,
      offer.replaceFirst('s=-', 's=-\ra=ice-lite'),
      '${offer}m=audio 9 UDP/TLS/RTP/SAVPF 111',
      '${offer}a=setup:actpass',
      '${offer}a=ice-mismatch',
      offer.replaceFirst('sha-256', 'sha-1'),
      offer.replaceFirst('BUNDLE 0', 'BUNDLE 1'),
      offer.replaceFirst('1073741823', '-1'),
      offer.replaceFirst('sctp-port:5000', 'sctp-port:5001'),
      offer.replaceFirst('actpass', 'active'),
      offer.replaceFirst('publicTestCredential0001', 'short'),
      offer.replaceFirst('ufrag fixture1', 'ufrag other'),
      offer.replaceFirst('application 9', 'application 0'),
      replaceCandidates(List.filled(65, host)),
      '$offer$host',
    ]) {
      expect(() => DataOffer.parse(invalid), throwsFormatException);
    }
  });
}
