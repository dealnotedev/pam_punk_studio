import 'dart:io';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:test/test.dart';

void main() {
  final offer = File('test/fixtures/pion/offer.sdp').readAsStringSync();

  test('A pending peer can be stopped repeatedly before nomination', () async {
    final peer = LoopbackDataPeer();
    final answer = await peer.answer(offer, negotiatedChannelId: 0);
    expect(answer, contains('a=setup:passive'));
    expect(answer, contains('a=ice-lite'));
    expect(answer, contains('a=max-message-size:16384'));
    await expectLater(
      peer.answer(offer, negotiatedChannelId: 0),
      throwsStateError,
    );
    await Future.wait([peer.close(), peer.close()]);
    await expectLater(peer.connected, throwsStateError);
    await expectLater(
      peer.answer(offer, negotiatedChannelId: 0),
      throwsStateError,
    );
  });

  test('The channel ID is agreed out of band and must be zero', () async {
    final peer = LoopbackDataPeer();
    addTearDown(peer.close);
    await expectLater(
      peer.answer(offer, negotiatedChannelId: 1),
      throwsArgumentError,
    );
  });

  test('Invalid SDP fails both negotiation and the connected future', () async {
    final peer = LoopbackDataPeer();
    await expectLater(
      peer.answer('invalid', negotiatedChannelId: 0),
      throwsFormatException,
    );
    await expectLater(peer.connected, throwsFormatException);
    await peer.close();
  });
}
