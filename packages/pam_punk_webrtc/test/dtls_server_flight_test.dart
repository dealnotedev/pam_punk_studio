import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/dtls.dart';
import 'package:pam_punk_webrtc/src/dtls/handshake.dart';
import 'package:pam_punk_webrtc/src/dtls/records.dart';
import 'package:test/test.dart';

Uint8List _fragment(int seq, int offset, List<int> data, {int size = 4}) =>
    Uint8List.fromList([
      11,
      ...u24(size),
      ...u16(seq),
      ...u24(offset),
      ...vector24(data),
    ]);

void main() {
  test('Reordered certificate fragments enter the transcript exactly once', () {
    final identity = DtlsCredentials.selfSigned();
    final pin = DtlsConfig.pinnedSha256(
      sha256.convert(identity.chain.first).bytes,
    );
    final toClient = <Uint8List>[], toServer = <Uint8List>[];
    var verifications = 0;
    final server = DtlsConnection(
      isClient: false,
      config: DtlsConfig(credentials: identity, verifyCookie: false),
      transmit: toClient.add,
    );
    final client = DtlsConnection(
      isClient: true,
      config: DtlsConfig(
        verifyPeer: (name, chain) {
          verifications++;
          return pin(name, chain);
        },
      ),
      transmit: toServer.add,
    );
    addTearDown(server.close);
    addTearDown(client.close);

    client.start();
    server.receive(toServer.removeAt(0));
    final flight = toClient.map((p) => records(p).single).toList();
    toClient.clear();
    expect(flight.map((r) => r.body.first), [2, 11, 12, 14]);

    final certificate = flight[1].body.sublist(12);
    final pivot = certificate.length ~/ 2;
    void fragment(int record, int start, int end) {
      final piece = _fragment(
        1,
        start,
        certificate.sublist(start, end),
        size: certificate.length,
      );
      client.receive(plainRecord(22, record, piece));
    }

    // Deliver the tail, the overlapping head, and ServerKeyExchange before
    // ServerHello. Verification must wait for the negotiated parameters.
    fragment(2, pivot, certificate.length);
    fragment(1, 0, pivot + 8);
    client.receive(plainRecord(22, 3, flight[2].body));
    expect(verifications, 0);
    client.receive(plainRecord(22, 0, flight.first.body));
    expect(verifications, 1);
    client.receive(plainRecord(22, 4, flight[1].body));
    client.receive(plainRecord(22, 5, flight.last.body));

    // Finished authenticates the same canonical transcript on both peers.
    for (final packet in toServer) {
      server.receive(packet);
    }
    for (final packet in toClient) {
      client.receive(packet);
    }
    expect(server.isConnected, isTrue);
    expect(client.isConnected, isTrue);
    expect(verifications, 1);
  });

  test(
    'Conflicting, empty and oversized certificate fragments are rejected',
    () {
      for (final fragment in [
        _fragment(1, 1, [0]),
        _fragment(1, 0, []),
        _fragment(1, 4, [1]),
        _fragment(1, 0, [1], size: 3),
        _fragment(0, 0, [1], size: 262145),
      ]) {
        final client = DtlsConnection(
          isClient: true,
          config: DtlsConfig(
            verifyPeer: (_, _) => fail('Premature verification'),
          ),
          transmit: (_) {},
        );
        addTearDown(client.close);
        client.receive(plainRecord(22, 0, _fragment(1, 0, [1, 2])));
        expect(
          () => client.receive(plainRecord(22, 1, fragment)),
          throwsFormatException,
        );
        expect(client.isClosed, isTrue);
      }
    },
  );
}
