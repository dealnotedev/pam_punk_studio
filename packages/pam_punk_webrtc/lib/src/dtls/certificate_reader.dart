import 'dart:typed_data';

import 'curve_tools.dart';

/// Bounded, fixed-depth DER reader. Subject names, extensions and issuer
/// signatures are opaque to handshake verification. The trust callback or
/// certificate pin must authenticate the original, unmodified certificate.
final class DtlsDer {
  DtlsDer(this.bytes);

  factory DtlsDer.sequence(Uint8List bytes) {
    final outer = DtlsDer(bytes);
    final contents = outer.read(0x30);
    outer.finish();
    return DtlsDer(contents);
  }

  final Uint8List bytes;
  int _at = 0;

  bool get done => _at == bytes.length;
  bool has(int tag) => !done && bytes[_at] == tag;

  void finish() {
    if (!done) throw const FormatException('Trailing DER data');
  }

  int _byte() {
    if (done) throw const FormatException('Truncated DER header');
    return bytes[_at++];
  }

  Uint8List read(int tag, {bool encoded = false}) {
    final start = _at;
    if (_byte() != tag) throw const FormatException('Unexpected DER tag');
    var length = _byte();
    if (length >= 128) {
      final count = length & 127;
      if (count != 1 && count != 2) {
        throw const FormatException('Unsupported DER length');
      }
      length = count == 1 ? _byte() : (_byte() << 8) | _byte();
      if (length < 128 || (count == 2 && length < 256)) {
        throw const FormatException('Non-minimal DER length');
      }
    }
    final value = _at;
    _at += length;
    if (_at > bytes.length) throw const FormatException('Truncated DER value');
    return Uint8List.sublistView(bytes, encoded ? start : value, _at);
  }

  Uint8List bits() {
    final content = read(3);
    if (content.length < 2 || content.first != 0) {
      throw const FormatException('Expected a byte-aligned DER bit string');
    }
    return Uint8List.sublistView(content, 1);
  }

  BigInt integer(int maxBytes, {bool allowZero = false}) {
    final value = read(2);
    if (value.isEmpty ||
        value.length > maxBytes ||
        value.first >= 128 ||
        (value.first == 0 &&
            (value.length == 1 ? !allowZero : value[1] < 128))) {
      throw const FormatException('Invalid DER integer');
    }
    return dtlsUnsigned(value);
  }
}
