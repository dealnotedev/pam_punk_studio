// Portions ported from pion/dtls, flight4handler.go and flight6handler.go.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'handshake.dart';
import 'identity.dart';
import 'records.dart';

const _changeCipherSpec = 20;
const _alert = 21;
const _handshake = 22;
const _application = 23;

enum _Step {
  hello(1),
  certificate(11),
  keyExchange(16),
  verify(15),
  finished(20),
  connected(null);

  const _Step(this.messageType);
  final int? messageType;
}

/// A single DTLS 1.2 server session on an already nominated loopback pair.
/// No resumption, cookie exchange, renegotiation or client role.
final class DtlsServer {
  DtlsServer({
    required this.identity,
    required this.fingerprint,
    required this.transmit,
    required this.onConnected,
    required this.onData,
  });

  final DtlsIdentity identity;
  final Uint8List fingerprint;
  final void Function(Uint8List) transmit;
  final void Function() onConnected;
  final void Function(Uint8List) onData;

  final _transcript = BytesBuilder(copy: false);
  final _decoder = HandshakeDecoder();
  final _firstFlight = <Uint8List>[];
  late final Uint8List _clientRandom;
  late final Uint8List _serverRandom;
  EphemeralKey? _ephemeral;
  late final Uint8List _peerCertificate;
  late final Uint8List _peerKey;
  late final Uint8List _serverFinished;
  late final Uint8List _clientFinished;
  Uint8List? _master;
  RecordCipher? _outgoing;
  RecordCipher? _incoming;
  int _plainSequence = 0;
  _Step _step = _Step.hello;
  bool _changed = false;
  bool _closed = false;

  void receive(Uint8List datagram) {
    if (_closed) return;
    for (final record in records(datagram)) {
      if (_closed) return;
      final encrypted = record.epoch == 1;
      final Uint8List data;
      if (encrypted) {
        if (!_changed) continue;
        final clear = _incoming!.open(record);
        if (clear == null) continue;
        data = clear;
      } else if (record.epoch == 0 && !_changed) {
        data = record.body;
      } else {
        continue;
      }
      switch (record.type) {
        case _handshake:
          for (final msg in _decoder.messages(data)) {
            _accept(msg.type, msg.sequence, msg.body, encrypted);
          }
        case _changeCipherSpec:
          if (encrypted ||
              _step != _Step.finished ||
              data.length != 1 ||
              data[0] != 1) {
            throw const FormatException('Unexpected ChangeCipherSpec');
          }
          _changed = true;
        case _application:
          if (!encrypted || _step != _Step.connected) {
            throw const FormatException('Premature DTLS application data');
          }
          onData(data);
        case _alert:
          throw StateError('DTLS peer alert ${data.join("/")}');
        default:
          throw const FormatException('Unexpected DTLS record type');
      }
    }
  }

  void _accept(int type, int sequence, Uint8List body, bool encrypted) {
    if (sequence < _step.index) {
      // Retransmit a flight with fresh record sequence numbers. Never add
      // duplicate messages to the handshake transcript.
      if (_step == _Step.certificate && type == 1 && sequence == 0) {
        _sendHello();
      } else if (_step == _Step.connected &&
          sequence == 4 &&
          encrypted &&
          type == 20 &&
          _equal(body, _clientFinished)) {
        _sendFinished();
      }
      return;
    }
    if (sequence != _step.index ||
        type != _step.messageType ||
        encrypted != (type == 20)) {
      throw FormatException(
        'Unexpected DTLS handshake message $type at $_step',
      );
    }
    final raw = handshake(type, sequence, body);
    final r = Reader(body);
    switch (_step) {
      case _Step.hello:
        final hello = ClientHello.parse(body);
        _transcript.add(raw);
        _prepareHello(hello);
        _step = _Step.certificate;
        _sendHello();
      case _Step.certificate:
        final chain = Reader(r.vector24());
        _peerCertificate = chain.vector24();
        chain.finish();
        r.finish();
        _transcript.add(raw);
        _step = _Step.keyExchange;
      case _Step.keyExchange:
        _peerKey = r.vector8();
        r.finish();
        _transcript.add(raw);
        _step = _Step.verify;
      case _Step.verify:
        if (r.short() != ecdsaSha256) {
          throw const FormatException('Unexpected CertificateVerify algorithm');
        }
        final signature = r.vector16();
        r.finish();
        final transcript = _transcript.toBytes();
        DtlsIdentity.verifyPeer(
          certificate: _peerCertificate,
          fingerprint: fingerprint,
          message: transcript,
          signature: signature,
        );
        _deriveKeys(transcript);
        _transcript.add(raw);
        _step = _Step.finished;
      case _Step.finished:
        _clientFinished = _finished('client');
        if (!_equal(body, _clientFinished)) {
          throw const FormatException('Invalid DTLS client Finished');
        }
        _transcript.add(raw);
        _serverFinished = handshake(20, 5, _finished('server'));
        _transcript.clear();
        _eraseMaster();
        _step = _Step.connected;
        _sendFinished();
        onConnected();
      case _Step.connected:
        throw const FormatException('DTLS renegotiation unsupported');
    }
  }

  void _prepareHello(ClientHello hello) {
    _clientRandom = hello.random;
    final random = Random.secure();
    _serverRandom = Uint8List.fromList(
      List.generate(32, (_) => random.nextInt(256)),
    );
    ByteData.sublistView(_serverRandom)
        .setUint32(0, DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final ephemeral = _ephemeral = EphemeralKey();
    final parameters = [3, ...u16(p256), 65, ...ephemeral.publicKey];
    final signature = identity.sign(
      Uint8List.fromList([..._clientRandom, ..._serverRandom, ...parameters]),
    );
    _firstFlight.addAll([
      handshake(2, 0, [
        ...u16(dtls12),
        ..._serverRandom,
        0,
        ...u16(suite),
        0,
        ...vector16(hello.extensions),
      ]),
      handshake(11, 1, vector24(vector24(identity.certificate))),
      handshake(12, 2, [
        ...parameters,
        ...u16(ecdsaSha256),
        ...vector16(signature),
      ]),
      // CertificateRequest: ecdsa_sign, SHA256/ECDSA, no CA constraints.
      handshake(13, 3, [1, 64, 0, 2, ...u16(ecdsaSha256), 0, 0]),
      handshake(14, 4, []),
    ]);
    _firstFlight.forEach(_transcript.add);
  }

  void _sendHello() {
    for (final message in _firstFlight) {
      transmit(plainRecord(_handshake, _plainSequence++, message));
    }
  }

  // RFC 7627 includes ClientKeyExchange but excludes CertificateVerify.
  void _deriveKeys(Uint8List transcript) {
    final shared = _ephemeral!.sharedSecret(_peerKey);
    _ephemeral = null;
    final master = prf(
      shared,
      'extended master secret',
      sha256.convert(transcript).bytes,
      48,
    );
    shared.fillRange(0, shared.length, 0);
    _master = master;
    final block = prf(master, 'key expansion', [
      ..._serverRandom,
      ..._clientRandom,
    ], 40);
    _incoming = RecordCipher(block.sublist(0, 16), block.sublist(32, 36));
    _outgoing = RecordCipher(block.sublist(16, 32), block.sublist(36));
    block.fillRange(0, block.length, 0);
  }

  Uint8List _finished(String role) => prf(
    _master!,
    '$role finished',
    sha256.convert(_transcript.toBytes()).bytes,
    12,
  );

  void _sendFinished() {
    transmit(
      plainRecord(_changeCipherSpec, _plainSequence++, Uint8List.fromList([1])),
    );
    transmit(_outgoing!.seal(_handshake, _serverFinished));
  }

  void send(Uint8List packet) {
    if (_closed || _step != _Step.connected) {
      throw StateError('DTLS is not connected');
    }
    transmit(_outgoing!.seal(_application, packet));
  }

  void _eraseMaster() {
    final key = _master;
    key?.fillRange(0, key.length, 0);
    _master = null;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _ephemeral = null;
    _eraseMaster();
    _incoming?.dispose();
    _outgoing?.dispose();
  }
}

bool _equal(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}
