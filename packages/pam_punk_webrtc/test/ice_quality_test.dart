import 'package:pam_punk_webrtc/ice.dart';
import 'package:test/test.dart';

void main() {
  const host = IceCandidateType.host;
  const relay = IceCandidateType.relay;
  const srflx = IceCandidateType.srflx;
  const prflx = IceCandidateType.prflx;

  // Pion v4.4.10 agent.go evaluates successful pairs using whole milliseconds.
  // These expected scores are fixed independently of the Dart implementation.
  test('Path scores account for both endpoints, recent responses and RTT', () {
    for (final (local, remote, micros, recent, expected) in [
      (host, host, null, false, 70.0),
      (host, host, 0, true, 90.0),
      (host, relay, 1, true, 75.0),
      (relay, host, 1999, false, 55.0),
      (host, host, 10000, false, 90.0),
      (relay, relay, 10000, false, 0.0),
      (relay, relay, 100000, false, -10.0),
      (prflx, srflx, 100000, true, 40.0),
      (host, relay, 20999, true, 61.98970004336019),
    ]) {
      final path = IceRouteQuality(
        local: local,
        remote: remote,
        rtt: micros == null ? null : Duration(microseconds: micros),
        recentResponse: recent,
      );
      expect(
        path.score,
        closeTo(expected, 1e-10),
        reason: '$local to $remote with RTT $micros µs',
      );
    }
  });

  test('Pion requires an RTT improvement strictly above 10 ms', () {
    IceRouteQuality direct(int micros) => IceRouteQuality(
      local: host,
      remote: host,
      rtt: Duration(microseconds: micros),
    );
    // TestAutomaticRenominationRTTImprovement uses 100, 95 and 50 ms.
    final current = direct(100000);
    expect(current.shouldRenominate(direct(95000)), isFalse);
    expect(current.shouldRenominate(direct(90000)), isFalse);
    expect(current.shouldRenominate(direct(89999)), isTrue);
    expect(current.shouldRenominate(direct(50000)), isTrue);
  });

  test(
    'A host pair replaces either relay direction even with a lower score',
    () {
      const direct = IceRouteQuality(local: host, remote: host);
      for (final (local, remote) in [(relay, host), (host, relay)]) {
        final current = IceRouteQuality(
          local: local,
          remote: remote,
          rtt: const Duration(milliseconds: 1),
          recentResponse: true,
        );
        expect(direct.score, lessThan(current.score));
        expect(current.shouldRenominate(direct), isTrue);
      }
    },
  );

  test('A score improvement below 15 percent does not switch paths', () {
    const rtt = Duration(milliseconds: 1);
    const current = IceRouteQuality(local: host, remote: srflx, rtt: rtt);
    const minor = IceRouteQuality(
      local: host,
      remote: prflx,
      rtt: rtt,
      recentResponse: true,
    );
    const better = IceRouteQuality(local: host, remote: host, rtt: rtt);
    expect([current.score, minor.score, better.score], [75, 85, 100]);
    expect(current.shouldRenominate(minor), isFalse);
    expect(current.shouldRenominate(better), isTrue);
  });
}
