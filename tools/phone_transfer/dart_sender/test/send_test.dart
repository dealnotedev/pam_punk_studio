import 'package:test/test.dart';

import '../bin/send.dart' as sender;

void main() {
  sender.TransportOptions parse(List<String> flags) =>
      sender.transportOptions(sender.senderParser().parse(flags));

  test('diagnostics and ICE restrictions are opt-in', () {
    expect(parse([]), (
      relayOnly: false,
      directOnly: false,
      diagnostics: false,
      receiverStats: false,
      sctpSendMtu: null,
    ));
    expect(parse(['--relay-only']).relayOnly, isTrue);
    expect(parse(['--sctp-diagnostics']).receiverStats, isFalse);
    expect(parse(['--receiver-stats']).receiverStats, isTrue);
    expect(parse(['--receiver-stats']).diagnostics, isFalse);
  });

  test('rejects contradictory ICE policies and invalid SCTP limits', () {
    for (final flags in [
      ['--direct-only', '--relay-only'],
      ['--sctp-mtu', '575'],
      ['--sctp-mtu', '1153'],
      ['--sctp-mtu', 'invalid'],
    ]) {
      expect(
        () => parse(flags),
        throwsFormatException,
        reason: flags.join(' '),
      );
    }
  });

  test('accepts both MTU bounds for direct diagnostics', () {
    for (final mtu in ['576', '1152']) {
      final result = parse([
        '--direct-only',
        '--sctp-diagnostics',
        '--sctp-mtu',
        mtu,
      ]);
      expect(result.directOnly, isTrue);
      expect(result.relayOnly, isFalse);
      expect(result.diagnostics, isTrue);
      expect(result.sctpSendMtu, int.parse(mtu));
    }
  });
}
