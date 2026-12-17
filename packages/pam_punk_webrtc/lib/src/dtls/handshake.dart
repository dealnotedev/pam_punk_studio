// Portions ported from pion/dtls, flights 1 and 4.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:typed_data';

import 'records.dart';

List<int> u16(int value) => [value >> 8, value & 255];
List<int> u24(int value) => [value >> 16, ...u16(value & 65535)];
List<int> vector16(List<int> data) => [...u16(data.length), ...data];
List<int> vector24(List<int> data) => [...u24(data.length), ...data];

final class Reader {
  Reader(this.data);
  final Uint8List data;
  int _offset = 0;
  bool get done => _offset == data.length;

  Uint8List take(int size) {
    final start = _offset;
    if (size > data.length - start) {
      throw const FormatException('Truncated DTLS handshake');
    }
    _offset += size;
    return Uint8List.sublistView(data, start, _offset);
  }

  int byte() => take(1).first;
  int short() => byte() << 8 | byte();
  int uint24() => byte() << 16 | short();
  Uint8List vector8() => take(byte());
  Uint8List vector16() => take(short());
  Uint8List vector24() => take(uint24());

  void finish() {
    if (!done) throw const FormatException('Unexpected DTLS handshake data');
  }
}

Uint8List handshake(int type, int sequence, List<int> body) =>
    Uint8List.fromList([
      type,
      ...u24(body.length),
      ...u16(sequence),
      0,
      0,
      0,
      ...vector24(body),
    ]);

/// Chrome can split its initial ClientHello across several UDP packets.
/// Accept overlapping retransmissions only if the overlapping bytes agree.
/// Feed the transcript a single canonical handshake (RFC 6347 section 4.2.6).
final class HandshakeDecoder {
  Uint8List? _hello;
  Uint8List? _seen;
  int _received = 0;

  Iterable<({int type, int sequence, Uint8List body})> messages(
    Uint8List data,
  ) sync* {
    final r = Reader(data);
    while (!r.done) {
      final type = r.byte();
      final size = r.uint24();
      final sequence = r.short();
      final offset = r.uint24();
      final fragment = r.vector24();
      if (offset > size || fragment.length > size - offset || size > 16384) {
        throw const FormatException('Invalid DTLS handshake fragment');
      }
      final initialHello = type == 1 && sequence == 0;
      // A late duplicate fragment must not block the next complete message.
      if (fragment.length == size && (!initialHello || _hello == null)) {
        yield (type: type, sequence: sequence, body: fragment);
        continue;
      }
      if (!initialHello || fragment.isEmpty) {
        throw const FormatException('Expected a ClientHello fragment');
      }
      final hello = _hello ??= Uint8List(size);
      final seen = _seen ??= Uint8List(size);
      if (hello.length != size) {
        throw const FormatException('Inconsistent ClientHello length');
      }
      for (var i = 0; i < fragment.length; i++) {
        final at = offset + i;
        if (seen[at] == 0) {
          hello[at] = fragment[i];
          seen[at] = 1;
          _received++;
        } else if (hello[at] != fragment[i]) {
          throw const FormatException('Conflicting ClientHello fragments');
        }
      }
      if (_received == size) {
        _hello = _seen = null;
        _received = 0;
        yield (type: type, sequence: sequence, body: hello);
      }
    }
  }
}

/// Reassemble the plaintext server flight before updating the transcript.
/// At most five in-flight messages (including HelloVerifyRequest) can precede
/// ChangeCipherSpec in this profile. Duplicate fragments never change a byte.
final class ServerFlightDecoder {
  final _parts = <int, _FragmentedMessage>{};
  int _next = 0;

  Iterable<({int type, Uint8List body})> messages(Uint8List data) sync* {
    final r = Reader(data);
    while (!r.done) {
      final type = r.byte();
      final size = r.uint24();
      final seq = r.short();
      final offset = r.uint24();
      final fragment = r.vector24();
      if (seq < _next) continue;
      if (seq > 4 ||
          size > (type == 11 ? 65536 : 16384) ||
          offset > size ||
          fragment.length > size - offset ||
          (size > 0 && fragment.isEmpty)) {
        throw const FormatException('Invalid DTLS server fragment');
      }
      final part = _parts[seq] ??= _FragmentedMessage(type, size);
      if (part.type != type || part.body.length != size) {
        throw const FormatException('Inconsistent DTLS server fragment');
      }
      for (var i = 0; i < fragment.length; i++) {
        final at = offset + i;
        if (part.seen[at] == 0) {
          part.seen[at] = 1;
          part.body[at] = fragment[i];
          part.remaining--;
        } else if (part.body[at] != fragment[i]) {
          throw const FormatException('Conflicting DTLS server fragments');
        }
      }
      while (_parts[_next]?.remaining == 0) {
        final ready = _parts.remove(_next++)!;
        yield (type: ready.type, body: ready.body);
      }
    }
  }
}

final class _FragmentedMessage {
  _FragmentedMessage(this.type, this.remaining)
    : body = Uint8List(remaining),
      seen = Uint8List(remaining);
  final int type;
  final Uint8List body, seen;
  int remaining;
}

List<int> _values(Uint8List bytes) {
  final r = Reader(bytes);
  return [for (; !r.done;) r.short()];
}

const suite = 0xc02b; // TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256
const p256 = 23;
const ecdsaSha256 = 0x0403;

final class ClientHello {
  ClientHello._(this.random, this.extensions);
  final Uint8List random;
  final List<int> extensions;

  static ClientHello parse(Uint8List body) {
    final r = Reader(body);
    if (r.short() != dtls12) throw const FormatException('Expected DTLS 1.2');
    final random = r.take(32);
    if (r.vector8().isNotEmpty ||
        r.vector8().isNotEmpty ||
        !_values(r.vector16()).contains(suite) ||
        !r.vector8().contains(0)) {
      throw const FormatException('Unsupported DTLS ClientHello');
    }
    final options = Reader(r.vector16());
    r.finish();
    final seen = <int>{};
    final extensions = <int>[];
    while (!options.done) {
      final id = options.short();
      final value = Reader(options.vector16());
      if (!seen.add(id)) {
        throw const FormatException('Duplicate DTLS extension');
      }
      switch (id) {
        case 10: // supported_groups
          if (!_values(value.vector16()).contains(p256)) {
            throw const FormatException('Expected P-256');
          }
        case 11: // ec_point_formats
          if (!value.vector8().contains(0)) {
            throw const FormatException('Expected uncompressed EC points');
          }
          extensions.addAll([0, 11, 0, 2, 1, 0]);
        case 13: // signature_algorithms
          if (!_values(value.vector16()).contains(ecdsaSha256)) {
            throw const FormatException('Expected SHA-256 ECDSA');
          }
        case 14: // Pion requires use_srtp even on a data-only session.
          if (!_values(value.vector16()).contains(7) ||
              value.vector8().isNotEmpty) {
            throw const FormatException('Unsupported use_srtp offer');
          }
          extensions.addAll([0, 14, 0, 5, 0, 2, 0, 7, 0]);
        case 23: // extended_master_secret
          extensions.addAll([0, 23, 0, 0]);
        case 0xff01: // renegotiation_info
          if (value.vector8().isNotEmpty) {
            throw const FormatException('Renegotiation unsupported');
          }
          extensions.addAll([255, 1, 0, 1, 0]);
        default:
          continue;
      }
      value.finish();
    }
    if (!seen.containsAll([10, 13, 23])) {
      throw const FormatException(
        'Missing groups, signatures or extended master secret',
      );
    }
    return ClientHello._(random, extensions);
  }
}
