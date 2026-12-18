// Portions ported from pion/sdp v3.0.20 jsep.go and util.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of '../../sdp.dart';

const attrKeyCandidate = 'candidate';
const attrKeyEndOfCandidates = 'end-of-candidates';
const attrKeyIdentity = 'identity';
const attrKeyGroup = 'group';
const attrKeySsrc = 'ssrc';
const attrKeySsrcGroup = 'ssrc-group';
const attrKeyMsid = 'msid';
const attrKeyMsidSemantic = 'msid-semantic';
const attrKeyConnectionSetup = 'setup';
const attrKeyMid = 'mid';
const attrKeyIceLite = 'ice-lite';
const attrKeyIceOptions = 'ice-options';
const attrKeyRtcpMux = 'rtcp-mux';
const attrKeyRtcpRsize = 'rtcp-rsize';
const attrKeyInactive = 'inactive';
const attrKeyRecvOnly = 'recvonly';
const attrKeySendOnly = 'sendonly';
const attrKeySendRecv = 'sendrecv';
const attrKeyExtMap = 'extmap';
const attrKeyExtMapAllowMixed = 'extmap-allow-mixed';
const attrKeyCryptex = 'cryptex';

const semanticTokenLipSynchronization = 'LS';
const semanticTokenFlowIdentification = 'FID';
const semanticTokenForwardErrorCorrection = 'FEC';
const semanticTokenForwardErrorCorrectionFramework = 'FEC-FR';
const semanticTokenWebRtcMediaStreams = 'WMS';

/// Pion uses this ID in the JSEP helper even though its general extmap
/// defaults assign [defExtMapValueTransportCc] to transport-wide feedback.
const extMapValueTransportCc = 3;

/// The endpoint's role in setting up the transport connection.
enum ConnectionRole {
  unknown,
  active,
  passive,
  actpass,
  holdconn;

  @override
  String toString() => this == unknown ? 'Unknown' : name;
}

/// A cryptographically random, non-negative 63-bit JSEP session identifier.
BigInt newSessionId() {
  final random = Random.secure();
  final high = BigInt.from(random.nextInt(0x80000000));
  final low = BigInt.from(random.nextInt(0x100000000));
  return (high << 32) | low;
}

/// These builders mutate the session and return it for chaining.
extension JsepSession on SessionDescription {
  SessionDescription withPropertyAttribute(String key) =>
      withValueAttribute(key, '');

  SessionDescription withValueAttribute(String key, String value) {
    attributes.add(Attribute(key, value));
    return this;
  }

  // Preserve order and repeated options. Only the first matching line changes.
  SessionDescription _addIceOption(String option) {
    final index = attributes.indexWhere((a) => a.key == attrKeyIceOptions);
    if (index == -1) return withValueAttribute(attrKeyIceOptions, option);
    final previous = attributes[index].value;
    attributes[index] = Attribute(
      attrKeyIceOptions,
      previous.isEmpty ? option : '$previous $option',
    );
    return this;
  }

  SessionDescription withIceTrickleAdvertised() => _addIceOption('trickle');
  SessionDescription withIceRenomination() => _addIceOption('renomination');
  SessionDescription withIceSped() => _addIceOption('sped');

  SessionDescription withFingerprint(String algorithm, String value) =>
      withValueAttribute('fingerprint', '$algorithm $value');

  SessionDescription withMedia(MediaDescription media) {
    mediaDescriptions.add(media);
    return this;
  }
}

/// These builders mutate a single media section and return it for chaining.
extension JsepMedia on MediaDescription {
  MediaDescription withPropertyAttribute(String key) =>
      withValueAttribute(key, '');

  MediaDescription withValueAttribute(String key, String value) {
    attributes.add(Attribute(key, value));
    return this;
  }

  MediaDescription withFingerprint(String algorithm, String value) =>
      withValueAttribute('fingerprint', '$algorithm $value');

  MediaDescription withIceCredentials(String username, String password) =>
      withValueAttribute(
        'ice-ufrag',
        username,
      ).withValueAttribute('ice-pwd', password);

  MediaDescription withCodec(
    int payloadType,
    String name,
    int clockRate, [
    int channels = 0,
    String fmtp = '',
  ]) {
    RangeError.checkValueInInterval(payloadType, 0, 0xff, 'payloadType');
    RangeError.checkValueInInterval(clockRate, 0, 0xffffffff, 'clockRate');
    RangeError.checkValueInInterval(channels, 0, 0xffff, 'channels');
    mediaName.formats.add('$payloadType');
    final suffix = channels > 0 ? '/$channels' : '';
    withValueAttribute('rtpmap', '$payloadType $name/$clockRate$suffix');
    if (fmtp.isNotEmpty) withValueAttribute('fmtp', '$payloadType $fmtp');
    return this;
  }

  MediaDescription withMediaSource(
    int ssrc,
    String cname,
    String streamLabel,
    String label,
  ) {
    RangeError.checkValueInInterval(ssrc, 0, 0xffffffff, 'ssrc');
    return withValueAttribute(attrKeySsrc, '$ssrc cname:$cname')
        .withValueAttribute(attrKeySsrc, '$ssrc msid:$streamLabel $label')
        .withValueAttribute(attrKeySsrc, '$ssrc mslabel:$streamLabel')
        .withValueAttribute(attrKeySsrc, '$ssrc label:$label');
  }

  /// [value] is the candidate body without the `a=candidate:` prefix.
  MediaDescription withCandidate(String value) =>
      withValueAttribute(attrKeyCandidate, value);

  /// Pion stores the entire encoded extension as a property key here.
  /// Use [ExtMap.clone] to obtain a separate key and value instead.
  MediaDescription withExtMap(ExtMap extension) =>
      withPropertyAttribute(extension.marshal());

  MediaDescription withTransportCcExtMap() => withExtMap(
    const ExtMap(value: extMapValueTransportCc, uri: transportCcUri),
  );
}
