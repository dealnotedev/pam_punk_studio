// Portions ported from pion/dtls v3.1.16.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'engine.dart';

/// Immutable snapshot for the final policy check and diagnostics. Private keys
/// and the master secret are excluded. Byte strings are unmodifiable.
final class DtlsConnectionState {
  DtlsConnectionState._(DtlsConnection c)
    : isClient = c.isClient,
      cipherSuite = c._suite,
      namedGroup = c._group,
      resumed = c._resumed,
      extendedMasterSecret = c._ems,
      serverName = c._name,
      sessionId = c._sessionId,
      negotiatedProtocol = c._protocol,
      selectedSrtpProfile = c._profile,
      remoteSrtpMasterKeyIdentifier = c._mki,
      localConnectionId = c._localCid,
      remoteConnectionId = c._remoteCid,
      peerIdentity = c._hint,
      peerCertificates = c._peer,
      remoteRandomBytes = _freeze(
        (c.isClient ? c._serverRandom : c._clientRandom).sublist(4),
      );
  final bool isClient, resumed, extendedMasterSecret;
  final DtlsSuite cipherSuite;
  final int? namedGroup, selectedSrtpProfile;
  final String serverName, negotiatedProtocol;
  final Uint8List sessionId,
      peerIdentity,
      remoteRandomBytes,
      remoteSrtpMasterKeyIdentifier;
  final Uint8List? localConnectionId, remoteConnectionId;
  final List<Uint8List> peerCertificates;
}

/// A single-owner, live epoch transfer. Taking the state closes the old engine
/// without sending close_notify. Consuming it twice would reuse write nonces.
/// Call [dispose] when abandoning the transfer.
@pragma('vm:isolate-unsendable')
final class DtlsHandover {
  DtlsHandover._(DtlsConnection c, {int? nextSequence, DtlsReplayState? replay})
    : state = c.state,
      _config = c.config,
      _clientRandom = Uint8List.fromList(c._clientRandom),
      _serverRandom = Uint8List.fromList(c._serverRandom),
      _secret = Uint8List.fromList(c._master!),
      _pskHash = c._pskHash,
      _localLeaf = c.isClient || c._suite.isPsk
          ? null
          : _freeze(sha256.convert(c._credentials!.chain.first).bytes),
      _nextSequence = nextSequence ?? c._outgoing!.nextSequence,
      _replay = replay ?? c._incoming!.replayState,
      _nextHandshake = c._rx.next,
      _plainSequence = c._sequence,
      _lastFinished = c._lastFinished,
      _flight = List.of(c._flight);
  final DtlsConnectionState state;
  final DtlsConfig _config;
  final Uint8List _clientRandom, _serverRandom;
  final Uint8List? _lastFinished, _pskHash, _localLeaf;
  final int _nextSequence, _nextHandshake, _plainSequence;
  final DtlsReplayState _replay;
  final List<({int type, bool encrypted, Uint8List payload})> _flight;
  Uint8List? _secret;

  /// Consume this handover and protect it with a dedicated 32-byte wrapping
  /// key. Never use the key for another service or security policy.
  Uint8List seal(Uint8List key) => _StateCodec.seal(this, key);

  /// The caller must atomically claim each authenticated transfer ID once
  /// across all processes. A repeated import can cause nonce reuse.
  /// [config] must identify the same peer, policy and cipher implementation.
  static DtlsHandover open(
    Uint8List data, {
    required Uint8List key,
    required DtlsConfig config,
    required bool Function(String transferId) claim,
  }) => _StateCodec.open(data, key, config, claim);

  void dispose() {
    _secret?.fillRange(0, _secret!.length, 0);
    _secret = null;
  }

  DtlsConnection resume({
    required void Function(Uint8List) transmit,
    void Function(Uint8List)? onData,
    void Function(Object)? onError,
    void Function()? onClosed,
  }) {
    final secret = _secret;
    if (secret == null) throw StateError('DTLS handover already consumed');
    _secret = null;
    try {
      final c =
          DtlsConnection(
              isClient: state.isClient,
              config: _config,
              transmit: transmit,
              onData: onData,
              onError: onError,
              onClosed: onClosed,
            )
            .._started = true
            .._changed = true
            .._clientRandom = _clientRandom
            .._serverRandom = _serverRandom
            .._sequence = _plainSequence
            .._lastFinished = _lastFinished
            .._lastSender = _flight.isNotEmpty
            .._master = secret
            .._pskHash = _pskHash
            .._suite = state.cipherSuite
            .._group = state.namedGroup
            .._resumed = state.resumed
            .._ems = state.extendedMasterSecret
            .._name = state.serverName
            .._sessionId = state.sessionId
            .._protocol = state.negotiatedProtocol
            .._profile = state.selectedSrtpProfile
            .._mki = state.remoteSrtpMasterKeyIdentifier
            .._localCid = state.localConnectionId
            .._remoteCid = state.remoteConnectionId
            .._hint = state.peerIdentity
            .._peer = state.peerCertificates;
      c._rx.next = _nextHandshake;
      c._flight.addAll(_flight);
      c._validateHandover(_localLeaf);
      c._installKeys(initialSequence: _nextSequence, replayState: _replay);
      c._phase = _Phase.ready;
      c._connected.complete();
      return c;
    } catch (_) {
      secret.fillRange(0, secret.length, 0);
      rethrow;
    }
  }
}

extension _Policy on DtlsConnection {
  void _validateHandover(Uint8List? localLeaf) {
    if (!isClient) {
      _credentials = config.selectCredentials == null
          ? config.credentials
          : config.selectCredentials!(_name);
      if (config.selectCredentials != null && _credentials == null ||
          !_suite.isPsk &&
              (localLeaf == null ||
                  _credentials == null ||
                  !_equal(
                    localLeaf,
                    sha256.convert(_credentials!.chain.first).bytes,
                  ))) {
        throw const HandshakeException('DTLS handover identity mismatch');
      }
    }
    if (_suite.isPsk) {
      final psk = config.psk!(_hint);
      if (psk.isEmpty || !_equal(_pskHash!, sha256.convert(psk).bytes)) {
        throw const HandshakeException('DTLS handover PSK has changed');
      }
    }
    _checkCertificateSchemes(_peer, config.certificateSignatureSchemes);
    if (isClient && config.serverName != _name ||
        _localCid != null && _localCid!.length != config.connectionIdLength ||
        _group != null && !config.curves.contains(_group) ||
        !_ems &&
            config.extendedMasterSecret == DtlsExtendedMasterSecret.require ||
        _ems &&
            config.extendedMasterSecret == DtlsExtendedMasterSecret.disable ||
        _protocol.isNotEmpty &&
            !config.supportedProtocols.contains(_protocol) ||
        _profile != null && !config.srtpProfiles.contains(_profile) ||
        isClient && config.srtpProfiles.isNotEmpty && _profile == null ||
        isClient &&
            _mki.isNotEmpty &&
            !_equal(_mki, config.srtpMasterKeyIdentifier) ||
        !isClient &&
            config.clientAuth == DtlsClientAuth.require &&
            _peer.isEmpty ||
        _peer.isNotEmpty && config.verifyPeer?.call(_name, _peer) != true ||
        config.verifyConnection?.call(DtlsConnectionState._(this)) == false) {
      throw const HandshakeException('DTLS handover policy mismatch');
    }
  }
}
