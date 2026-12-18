import 'dart:async';
import 'dart:typed_data';

import 'data_channel/channel.dart';
import 'data_channel/dcep.dart';
import 'data_channel/transport.dart';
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
  WebRtcPeer({
    WebRtcConfiguration? configuration,
    super.sctpSendMtu,
    this.expandUdpRelayWindow = false,
  }) : configuration = configuration ?? WebRtcConfiguration();

  final WebRtcConfiguration configuration;

  /// Allow file transfers to fill a higher-latency UDP relay path. The
  /// congestion and receiver windows still limit the actual bytes in flight.
  final bool expandUdpRelayWindow;

  @override
  SctpSenderOptions get _senderOptions => expandUdpRelayWindow
      ? SctpSenderOptions(
          maxBufferedChunks: 256,
          transportChunkLimit: () =>
              _ice.agent.selectedRelayProtocol == 'udp' ? 256 : 64,
        )
      : super._senderOptions;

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

  /// The transport becomes available before the first DCEP channel opens.
  Future<DataChannelTransport> get dataChannels => _transport.future;

  /// This peer is a DTLS server. An omitted ID selects an available odd
  /// number. Out-of-band channels require an explicit ID of either parity.
  Future<RtcDataChannel> openDataChannel(
    DataChannelConfig config, {
    int? id,
  }) async => (await dataChannels).open(config, id: id);

  Future<RtcDataChannel> acceptDataChannel() async =>
      (await dataChannels).accept();

  /// A malformed peer channel is reset independently of other streams.
  void Function(int id, Object error)? onChannelError;

  @override
  void _channelError(int id, Object error) => onChannelError?.call(id, error);

  /// Drain admitted messages and exchange SCTP shutdown controls before
  /// disposing DTLS and ICE. [close] remains available for local cancellation.
  Future<void> shutdown({Duration timeout = const Duration(seconds: 5)}) async {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    try {
      final association = _sctp;
      if (association != null &&
          association.isEstablished &&
          _closing == null) {
        await association.shutdown(timeout: timeout);
      }
    } finally {
      await close();
    }
  }

  IceCandidatePair? get selectedPair => _ice.agent.selectedPair;

  /// Snapshot of connectivity checks, including attempts before nomination.
  List<IceCandidatePair> get iceChecklist => _ice.agent.checklist;

  /// Includes masked host candidates even while their addresses are pending.
  List<IceCandidate> get iceRemoteCandidates => _ice.agent.remoteCandidates;
  int get unvalidatedDatagrams => _ice.agent.unvalidatedDatagrams;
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
  _BasePeer({int? sctpSendMtu})
    : sctpSendMtu = RangeError.checkValueInInterval(
        sctpSendMtu ?? sctpMtu,
        576,
        sctpMtu,
        'sctpSendMtu',
      ) {
    // The caller can still be signaling the answer when the socket fails.
    _ready.future.ignore();
    _transport.future.ignore();
  }

  /// Outbound SCTP data packet limit in bytes, before DTLS (576–1152).
  /// Smaller values allow path diagnostics with the same message size.
  final int sctpSendMtu;
  // Leave headroom for retransmissions in the 128-frame stream writers.
  SctpSenderOptions get _senderOptions =>
      const SctpSenderOptions(maxBufferedChunks: 64);
  final _ready = Completer<RtcDataChannel>();
  final _transport = Completer<DataChannelTransport>();
  void _channelError(int id, Object error) {}
  PeerIce get _ice;
  Duration get _timeout => const Duration(seconds: 15);
  DtlsServer? _dtls;
  SctpAssociation? _sctp;
  Timer? _deadline;
  bool _used = false;
  Future<void>? _closing;
  Object? _failure;

  @override
  Future<RtcDataChannel> get connected => _ready.future;

  @override
  Future<String> answer(String offer, {int? negotiatedChannelId}) async {
    if (_used || _closing != null) throw StateError('Peer already used');
    if (this is LoopbackDataPeer) negotiatedChannelId ??= 0;
    if (negotiatedChannelId != null &&
        (negotiatedChannelId < 0 ||
            negotiatedChannelId > 65534 ||
            this is LoopbackDataPeer && negotiatedChannelId != 0)) {
      throw ArgumentError.value(negotiatedChannelId, 'negotiatedChannelId');
    }
    _used = true;
    try {
      final identity = DtlsIdentity();
      final sdp = await _ice.answer(offer, fingerprint: identity.fingerprint);
      if (_closing != null) throw StateError('Peer closed during negotiation');
      late final SctpAssociation sctp;
      sctp = _sctp = SctpAssociation(
        config: SctpConfig(
          mtu: sctpMtu,
          dataMtu: sctpSendMtu,
          maxMessageSize: SctpAssociation.maxMessageSize,
          maxReassemblyQueueEntries: 1024,
          enableZeroChecksum: true,
          sender: _senderOptions,
        ),
        transmit: (data) => _dtls!.send(data),
        onConnected: () {
          final primary = negotiatedChannelId;
          final channels = DataChannelTransport(
            sctp,
            isDtlsClient: false,
            maxMessageSize: _ice.maxMessageSize,
            receiveLimit: SctpAssociation.maxMessageSize,
            openTimeout: _timeout,
            onChannelError: _channelError,
            onChannel: (channel) {
              if (!_ready.isCompleted &&
                  (primary == null || primary == channel.id)) {
                _deadline?.cancel();
                _ready.complete(channel);
              }
            },
          );
          if (primary != null) {
            unawaited(
              channels
                  .open(
                    const DataChannelConfig(
                      negotiated: true,
                      label: 'transfer',
                    ),
                    id: primary,
                  )
                  .then<void>((_) {}, onError: _fail),
            );
          }
          _transport.complete(channels);
        },
        onClosed: () => scheduleMicrotask(() {
          if (_closing == null) unawaited(close());
        }),
        onError: _fail,
      );
      _dtls = DtlsServer(
        identity: identity,
        fingerprint: _ice.remoteFingerprint,
        transmit: _ice.send,
        onConnected: sctp.start,
        onData: sctp.receive,
        onError: _fail,
      );
      _deadline = Timer(_timeout, () {
        _fail(
          TimeoutException('WebRTC transport or channel negotiation timed out'),
        );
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
    _failure = error;
    if (!_ready.isCompleted) _ready.completeError(error);
    if (!_transport.isCompleted) _transport.completeError(error);
    unawaited(close());
  }

  @override
  Future<void> close() => _closing ??= _shutdown();

  Future<void> _shutdown() async {
    _deadline?.cancel();
    if (!_ready.isCompleted) _ready.completeError(StateError('Peer closed'));
    if (!_transport.isCompleted) {
      _transport.completeError(StateError('Peer closed'));
    }
    _sctp?.transportClosed(_failure);
    _dtls?.close();
    _dtls = null;
    await _ice.close();
  }
}
