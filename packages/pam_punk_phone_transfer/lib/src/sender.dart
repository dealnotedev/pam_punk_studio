import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

import 'diagnostics.dart';
import 'failure.dart';
import 'signaling.dart';
import 'transfer.dart';

/// Send one file using a fresh invitation, peer and file handle.
///
/// The invitation contains a private bearer ticket. Remove it on [onConnecting]
/// or completion. [onProgress] counts bytes acknowledged by the phone. Only a
/// receipt with the matching byte count and SHA-256 completes this future.
///
/// Complete [stop] to cancel. Its value is never included in a diagnostic.
/// [beforeInvitation] lets the CLI wait for the local QR page after validating
/// the file. The callback must return when [stop] completes.
/// [relayOnly] requires a local TURN allocation for a retry or a route test.
/// [directOnly] rejects a relay on either side before sharing any file data.
/// [sctpSendMtu] and [onDiagnostics] are optional transport probes for the CLI.
/// [onReceiverStats] requests a diagnostic QR with browser WebRTC counters.
Future<({int bytes, int chunks, String sha256})> sendClip({
  required String path,
  required Uri origin,
  required Future<String> stop,
  required void Function(String url, Duration lifetime) onInvitation,
  required void Function() onConnecting,
  required void Function(int total) onSending,
  required void Function(int received, int total) onProgress,
  required void Function() onVerifying,
  Future<void> Function()? beforeInvitation,
  void Function(String protocol, String sender, String receiver)? onRoute,
  bool relayOnly = false,
  bool directOnly = false,
  int? sctpSendMtu,
  void Function(Map<String, Object> snapshot)? onDiagnostics,
  void Function(Map<String, int> sample)? onReceiverStats,
}) async {
  if (directOnly && relayOnly) {
    throw ArgumentError('Choose at most one ICE route policy.');
  }
  var stopped = false;
  unawaited(stop.then((_) => stopped = true));
  Future<T> untilStopped<T>(Future<T> pending) =>
      Future.any([pending, stop.then<T>((_) => throw cancelled)]);

  Clip? clip;
  Signaling? signaling;
  WebRtcPeer? peer;
  SctpTrace? trace;
  var failure = TransferFailure.fileMissing;
  try {
    // Await the handle even on cancellation so cleanup can always release it.
    clip = await Clip.open(path);
    if (stopped) throw cancelled;
    failure = TransferFailure.signaling;
    signaling = Signaling(
      parseOrigin(origin.toString()),
      onReceiverStats: onReceiverStats,
    );
    if (beforeInvitation != null) await beforeInvitation();
    if (stopped) throw cancelled;
    final invitation = await untilStopped(
      signaling.create().timeout(const Duration(seconds: 10)),
    );
    onInvitation(invitation.url, invitation.lifetime);
    final offer = await untilStopped(
      signaling.offer().timeout(
        invitation.lifetime,
        onTimeout: () => throw expired,
      ),
    );
    onConnecting();
    failure = TransferFailure.handshake;
    if (relayOnly && !_hasTurn(offer.servers)) {
      throw const TransferException(
        TransferFailure.relayFailed,
        'Relay-only mode requires TURN from signaling.',
      );
    }
    // The local HTTP harness restricts candidates to IPv4 loopback even
    // when the computer has VPN or virtual network interfaces.
    final local = origin.scheme == 'http';
    peer = WebRtcPeer(
      sctpSendMtu: sctpSendMtu,
      expandUdpRelayWindow: true,
      configuration: WebRtcConfiguration(
        iceServers: offer.servers,
        // Follow the browser's authenticated nomination after validating the
        // new path, even when it has a lower static ICE priority.
        checkNominationPriority: false,
        // The transport policy only filters local candidates. Also reject
        // browser relay nominations that arrive after the channel opens.
        bindingRequestHandler: directOnly
            ? (_, local, remote) => remote.type != IceCandidateType.relay
            : null,
        iceTransportPolicy: switch ((directOnly, relayOnly)) {
          (true, _) => IceTransportPolicy.directOnly,
          (_, true) => IceTransportPolicy.relay,
          _ => IceTransportPolicy.all,
        },
        bindAddresses: local ? [InternetAddress.loopbackIPv4] : const [],
        networkTypes: {IceNetworkType.udp4, if (!local) IceNetworkType.udp6},
      ),
    );
    if (onDiagnostics != null) trace = SctpTrace(peer, onDiagnostics);
    final answer = await untilStopped(
      peer.answer(offer.sdp, negotiatedChannelId: 0),
    );
    trace?.sample('answer');
    failure = TransferFailure.signaling;
    await untilStopped(signaling.answer(answer, channelReady: peer.connected));
    trace?.sample('paired');
    failure = TransferFailure.handshake;
    final RtcDataChannel channel;
    try {
      channel = await untilStopped(peer.connected);
    } on TimeoutException {
      if (peer.selectedPair == null) {
        failure = directOnly
            ? TransferFailure.directBlocked
            : routeFailure(offer.servers, answer);
      }
      rethrow;
    }
    final pair = peer.selectedPair;
    if (directOnly && !_isDirect(pair)) {
      throw const TransferException(
        TransferFailure.directBlocked,
        'No direct path was selected.',
      );
    }
    if (relayOnly && pair?.local.type != IceCandidateType.relay) {
      throw const TransferException(
        TransferFailure.relayFailed,
        'No sender relay was selected.',
      );
    }
    failure = TransferFailure.interrupted;
    onSending(clip.size);
    if (pair != null) {
      onRoute?.call(
        pair.local.isTcp ? 'tcp' : 'udp',
        pair.local.type.name,
        pair.remote.type.name,
      );
    }
    trace?.begin(channel);
    try {
      final receipt = await clip.send(
        channel,
        stop: stop,
        onReady: trace?.ready,
        onProgress: (received, total) {
          trace?.progress(received);
          onProgress(received, total);
        },
        onVerifying: () {
          trace?.sample('verifying');
          onVerifying();
        },
      );
      trace?.sample('received');
      return receipt;
    } on TransferException catch (error) {
      // A nominated direct pair can complete DTLS but stall during data
      // transfer. Offer a fresh, user-initiated retry via the relay.
      if (error.failure == TransferFailure.interrupted &&
          _isDirect(peer.selectedPair) &&
          !directOnly &&
          _hasTurn(offer.servers)) {
        throw TransferException(
          TransferFailure.directInterrupted,
          error.message,
        );
      }
      rethrow;
    }
  } on TransferException catch (error) {
    trace?.sample(error.failure.name);
    rethrow;
  } catch (error) {
    trace?.sample(error is TimeoutException ? 'timeout' : failure.name);
    // Network and filesystem errors can contain paths, credentials and SDP.
    throw TransferException(
      failure,
      error is TimeoutException
          ? 'Connection timed out.'
          : 'Could not connect to the phone.',
    );
  } finally {
    trace?.close();
    // A shutdown error cannot invalidate an authenticated receipt or change
    // the original cause of an unsuccessful attempt.
    try {
      await Future.wait([
        if (signaling != null) signaling.close(cancel: true),
        if (peer != null) peer.close(),
        if (clip != null) clip.close(),
      ]);
    } catch (_) {
      // All resources have been asked to close.
    }
  }
}

bool _isDirect(IceCandidatePair? pair) =>
    pair != null &&
    pair.local.type != IceCandidateType.relay &&
    pair.remote.type != IceCandidateType.relay;

bool _hasTurn(List<IceServer> servers) =>
    servers.any((server) => server.urls.any((url) => url.isTurn));

/// Called only on ICE timeout before a pair was selected. In a complete
/// non-trickle answer, a local relay candidate proves an allocation succeeded.
TransferFailure routeFailure(List<IceServer> servers, String answer) {
  if (!_hasTurn(servers)) return TransferFailure.directBlocked;
  final allocated = const LineSplitter()
      .convert(answer)
      .where((line) => line.startsWith('a=candidate:'))
      .any((line) => IceCandidate.parse(line).type == IceCandidateType.relay);
  return allocated ? TransferFailure.handshake : TransferFailure.relayFailed;
}
