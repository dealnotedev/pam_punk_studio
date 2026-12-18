import 'dart:typed_data';

import 'agent.dart';
import 'description.dart';

abstract interface class PeerIce {
  Uint8List get remoteFingerprint;
  int get maxMessageSize;
  Future<String> answer(String offer, {required String fingerprint});
  void send(Uint8List data);
  Future<void> close();
}

final class FullPeerIce implements PeerIce {
  FullPeerIce(this.agent);
  final IceAgent agent;
  late final DataOffer _offer;

  @override
  Uint8List get remoteFingerprint => _offer.fingerprint;

  @override
  int get maxMessageSize => _offer.maxMessageSize;

  @override
  Future<String> answer(String offer, {required String fingerprint}) async {
    _offer = DataOffer.parse(offer);
    final candidates = await agent.gather();
    final answer = _offer.answer(
      ufrag: agent.ufrag,
      password: agent.password,
      candidates: candidates,
      fingerprint: fingerprint,
      lite: agent.configuration.lite,
      renomination: agent.configuration.renomination && _offer.renomination,
    );
    agent.start(
      remoteUfrag: _offer.ufrag,
      remoteLite: _offer.iceLite,
      remotePassword: _offer.password,
      candidates: _offer.candidates,
      role: _offer.iceLite ? IceRole.controlling : IceRole.controlled,
    );
    return answer;
  }

  @override
  void send(Uint8List data) => agent.send(data);
  @override
  Future<void> close() => agent.close();
}
