import 'dart:async';
import 'dart:typed_data';

import 'data_channel/message.dart';
import 'dtls/identity.dart';
import 'dtls/server.dart';
import 'ice/agent.dart';
import 'ice/candidate.dart';
import 'ice/configuration.dart';
import 'ice/loopback_ice.dart';
import 'ice/peer_ice.dart';
import 'peer.dart';
import 'sctp/association.dart';
import 'sctp/packet.dart' show sctpMtu;
import 'sctp/send_window.dart' show SctpSenderOptions;

/// Full ICE answerer. The offerer normally controls nomination.
final class WebRtcPeer extends _BasePeer {
  WebRtcPeer({WebRtcConfiguration? configuration})
    : configuration = configuration ?? WebRtcConfiguration();

  final WebRtcConfiguration configuration;
  @override
  late final FullPeerIce _ice = FullPeerIce(
    IceAgent(
      configuration: configuration,
      onDatagram: _receive,
      onError: _fail,
    ),
  );

  IceConnectionState get iceConnectionState => _ice.agent.state;
  Stream<IceConnectionState> get iceConnectionStates => _ice.agent.states;
  SctpStats? get sctpStats => _sctp?.stats;
  SctpMetadata? get sctpMetadata => _sctp?.metadata;

  /// Drain admitted messages and exchange SCTP shutdown controls before
  /// disposing DTLS and ICE. [close] remains available for local cancellation.
  Future<void> shutdown({Duration timeout = const Duration(seconds: 5)}) async {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    try {
      final association = _sctp;
      if (association != null && _ready.isCompleted && _closing == null) {
        await association.shutdown(timeout: timeout);
      }
    } finally {
      await close();
    }
  }

  IceCandidatePair? get selectedPair => _ice.agent.selectedPair;
  IceRole get iceRole => _ice.agent.role;
  Stream<IceCandidatePair> get selectedPairs => _ice.agent.selectedPairs;
  void addRemoteCandidate(IceCandidate candidate) =>
      _ice.agent.addRemoteCandidate(candidate);
  List<String> get gatheringErrors => _ice.agent.gatheringErrors;
  @override
  Duration get _timeout => configuration.connectionTimeout;
}

/// Original ICE-lite peer retained for isolated regression tests.
final class LoopbackDataPeer extends _BasePeer {
  @override
  late final LoopbackIce _ice = LoopbackIce(
    onDatagram: _receive,
    onError: _fail,
  );
}

abstract base class _BasePeer implements DataPeer {
  _BasePeer() {
    // The caller can still be signaling the answer when the socket fails.
    _ready.future.ignore();
  }

  final _ready = Completer<DataChannel>();
  PeerIce get _ice;
  Duration get _timeout => const Duration(seconds: 15);
  DtlsServer? _dtls;
  SctpAssociation? _sctp;
  _Channel? _channel;
  Timer? _deadline;
  bool _used = false;
  Future<void>? _closing;

  @override
  Future<DataChannel> get connected => _ready.future;

  @override
  Future<String> answer(
    String offer, {
    required int negotiatedChannelId,
  }) async {
    if (_used || _closing != null) throw StateError('Peer already used');
    if (negotiatedChannelId != 0) {
      throw ArgumentError.value(negotiatedChannelId, 'negotiatedChannelId');
    }
    _used = true;
    try {
      final identity = DtlsIdentity();
      final sdp = await _ice.answer(offer, fingerprint: identity.fingerprint);
      if (_closing != null) throw StateError('Peer closed during negotiation');
      final sctp = _sctp = SctpAssociation(
        config: SctpConfig(
          mtu: sctpMtu,
          maxMessageSize: SctpAssociation.maxMessageSize,
          inboundStreams: negotiatedChannelId + 1,
          outboundStreams: negotiatedChannelId + 1,
          enableZeroChecksum: true,
          // The TCP and TURN writers have room for 128 framed datagrams.
          // Leave headroom for control traffic and retransmitted packets.
          sender: const SctpSenderOptions(maxBufferedChunks: 64),
        ),
        transmit: (data) => _dtls!.send(data),
        onConnected: () {
          _deadline?.cancel();
          _ready.complete(_channel!);
        },
        onMessage: (payload) => _channel!.receive(payload),
        onClosed: () => scheduleMicrotask(() {
          if (_closing == null) unawaited(close());
        }),
        onError: _fail,
        streamId: negotiatedChannelId,
      );
      _channel = _Channel(sctp, _ice.maxMessageSize);
      _dtls = DtlsServer(
        identity: identity,
        fingerprint: _ice.remoteFingerprint,
        transmit: _ice.send,
        onConnected: sctp.start,
        onData: sctp.receive,
        onError: _fail,
      );
      _deadline = Timer(_timeout, () {
        _fail(TimeoutException('ICE, DTLS or SCTP negotiation timed out'));
      });
      return sdp;
    } catch (error) {
      _fail(error);
      rethrow;
    }
  }

  void _receive(Uint8List data) {
    if (data.isNotEmpty && data.first >= 20 && data.first <= 63) {
      _dtls?.receive(data);
    }
  }

  void _fail(Object error) {
    if (_closing != null) return;
    if (!_ready.isCompleted) {
      _ready.completeError(error);
    } else {
      _channel?._inbox.addError(error);
    }
    unawaited(close());
  }

  @override
  Future<void> close() => _closing ??= _shutdown();

  Future<void> _shutdown() async {
    _deadline?.cancel();
    if (!_ready.isCompleted) _ready.completeError(StateError('Peer closed'));
    _sctp?.close();
    _dtls?.close();
    _dtls = null;
    unawaited(_channel?._inbox.close());
    await _ice.close();
  }
}

final class _Channel implements DataChannel {
  _Channel(this._association, this.maxMessageSize);

  final SctpAssociation _association;
  final _inbox = StreamController<DataChannelMessage>();
  int _buffered = 0;

  @override
  final int maxMessageSize;

  @override
  late final Stream<DataChannelMessage> messages = _inbox.stream.map((message) {
    _buffered--;
    return message;
  });

  void receive(SctpPayload payload) {
    if (++_buffered > 64) throw StateError('DataChannel consumer too slow');
    _inbox.add(DataChannelMessage.fromSctp(payload));
  }

  @override
  Future<void> sendBytes(Uint8List bytes) {
    if (bytes.length > maxMessageSize) {
      return Future.error(
        ArgumentError('Binary message exceeds $maxMessageSize bytes'),
      );
    }
    return _association.send(BinaryMessage(bytes).toSctp());
  }

  @override
  Future<void> sendText(String text) {
    final payload = TextMessage(text).toSctp();
    if (payload.bytes.length > maxMessageSize) {
      return Future.error(
        ArgumentError('Text message exceeds $maxMessageSize bytes'),
      );
    }
    return _association.send(payload);
  }
}
