// Portions ported from pion/dtls, pkg/crypto/ciphersuite and recordlayer.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cipherlib/cipherlib.dart';
import 'package:crypto/crypto.dart';

import 'cipher_suites.dart';

export 'cipher_suites.dart';

part 'key_schedule.dart';
part 'record_protection.dart';

const dtls12 = 0xfefd;
const _headerSize = 13;
const _maxPlaintext = 16384;
const _maxSequence = (1 << 48) - 1;
const _cidType = 25;
// TLSCiphertext bound (RFC 5246 §6.2.3). Each suite also checks its expansion.
const _maxCiphertext = _maxPlaintext + 2048;

Uint8List _header(int type, int epoch, int sequence, int size, List<int> cid) {
  if (sequence < 0 ||
      sequence > _maxSequence ||
      size > (epoch == 0 ? _maxPlaintext : _maxCiphertext)) {
    throw StateError('DTLS record limit exceeded');
  }
  final header =
      (ByteData(_headerSize + cid.length)
            ..setUint8(0, type)
            ..setUint16(1, dtls12)
            ..setUint64(3, epoch << 48 | sequence)
            ..setUint16(11 + cid.length, size))
          .buffer
          .asUint8List();
  if (cid.isNotEmpty) header.setAll(11, cid);
  return header;
}

Uint8List plainRecord(int type, int sequence, Uint8List data) =>
    Uint8List.fromList([
      ..._header(type, 0, sequence, data.length, const []),
      ...data,
    ]);

typedef DtlsRecord = ({int type, int epoch, int sequence, Uint8List body});

/// A UDP datagram can contain several records, including a change of epoch.
/// Discard a malformed tail before authentication. It cannot be trusted
/// to terminate a working connection (RFC 6347 section 4.1.2.7).
Iterable<DtlsRecord> records(
  Uint8List datagram, {
  bool client = false,
  Uint8List? connectionId,
}) sync* {
  final data = ByteData.sublistView(datagram);
  var offset = 0;
  while (offset < datagram.length) {
    if (datagram.length - offset < _headerSize) return;
    final version = data.getUint16(offset + 1);
    final type = data.getUint8(offset);
    final epoch = data.getUint16(offset + 3);
    final sequence = data.getUint64(offset + 3) & _maxSequence;
    // The negotiated CID is implicit in the header length (RFC 9146 §4).
    // A ServerHello can decline the offered CID in this very datagram, so
    // RecordCipher enforces the negotiated format when opening each record.
    final cidLength = type == _cidType ? (connectionId?.length ?? 0) : 0;
    if ((type == _cidType && (epoch == 0 || cidLength == 0)) ||
        cidLength > 255 ||
        datagram.length - offset < _headerSize + cidLength) {
      return;
    }
    for (var i = 0; i < cidLength; i++) {
      if (datagram[offset + 11 + i] != connectionId![i]) return;
    }
    final length = data.getUint16(offset + 11 + cidLength);
    offset += _headerSize + cidLength;
    if (length > (epoch == 0 ? _maxPlaintext : _maxCiphertext) ||
        length > datagram.length - offset) {
      return;
    }
    final body = Uint8List.sublistView(datagram, offset, offset + length);
    // A legacy ClientHello or HelloVerifyRequest can use the 1.0 envelope.
    // The hello itself must still offer 1.2. Never allow this for epoch 1.
    if (version != dtls12 &&
        !(version == 0xfeff &&
            type == 22 &&
            epoch == 0 &&
            length >= 12 &&
            body.first == (client ? 3 : 1) &&
            data.getUint16(offset + 4) == 0 &&
            body[9] == 0 &&
            data.getUint16(offset + 10) == length - 12)) {
      return;
    }
    yield (type: type, epoch: epoch, sequence: sequence, body: body);
    offset += length;
  }
}

/// Bit zero denotes `highest`. A new read epoch starts at -1 with no bits set.
typedef DtlsReplayState = ({int highest, BigInt bitmap});

/// A ring of exact sequence numbers makes large jumps constant work. Store
/// sequence + 1 to reserve zero for an empty slot. Only snapshot on handover.
final class _ReplayWindow {
  _ReplayWindow(int size, DtlsReplayState? state)
    : _seen = Int64List(RangeError.checkValueInInterval(size, 1, 65536)) {
    if (state == null) return;
    final (:highest, :bitmap) = state;
    if (highest < -1 ||
        highest > _maxSequence ||
        bitmap.isNegative ||
        bitmap.bitLength > min(size, highest + 1) ||
        (highest >= 0 && bitmap.isEven)) {
      throw ArgumentError('Invalid DTLS replay state');
    }
    _highest = highest;
    for (var start = 0; start < bitmap.bitLength; start += 32) {
      final word = (bitmap >> start).toUnsigned(32).toInt();
      for (var i = 0; i < word.bitLength; i++) {
        if (word & (1 << i) != 0) accept(highest - start - i);
      }
    }
  }

  final Int64List _seen;
  int _highest = -1;

  bool allows(int sequence) =>
      sequence >= 0 &&
      sequence <= _maxSequence &&
      _highest - sequence < _seen.length &&
      _seen[sequence % _seen.length] != sequence + 1;

  void accept(int sequence) {
    _seen[sequence % _seen.length] = sequence + 1;
    _highest = max(sequence, _highest);
  }

  DtlsReplayState get snapshot {
    var bits = BigInt.zero;
    final length = min(_seen.length, _highest + 1);
    for (var start = 0; start < length; start += 32) {
      var word = 0;
      for (var i = 0; i < min(32, length - start); i++) {
        if (!allows(_highest - start - i)) word |= 1 << i;
      }
      if (word != 0) bits |= BigInt.from(word) << start;
    }
    return (highest: _highest, bitmap: bits);
  }
}

/// One direction of epoch 1. A fresh key and salt are used per direction.
final class RecordCipher {
  RecordCipher(
    Uint8List key,
    Uint8List iv, {
    this.suite = DtlsCipherSuite.ecdheEcdsaAes128GcmSha256,
    Uint8List? macKey,
    Uint8List? connectionId,
    int replayWindow = 64,
    DtlsReplayState? replayState,
    this._padding,
    int initialSequence = 0,
  }) : _replay = _ReplayWindow(replayWindow, replayState),
       _next = RangeError.checkValueInInterval(
         initialSequence,
         0,
         _maxSequence,
       ),
       _cid = Uint8List.fromList(connectionId ?? const [])
           .asUnmodifiableView() {
    if (_cid.length > 255) throw ArgumentError('DTLS connection ID too long');
    if (key.length != suite.keyLength ||
        iv.length != suite.ivLength ||
        (macKey?.length ?? 0) != suite.macLength) {
      throw ArgumentError('Incorrect DTLS record key material length');
    }
    switch (suite) {
      case final DtlsCipherSuite builtin:
        _protection = _RecordProtection(builtin, key, iv, macKey);
      case final DtlsCustomCipherSuite custom:
        // The PRF block is cleared immediately after key installation. Keep
        // private copies even if the application retains the factory inputs.
        final writeKey = Uint8List.fromList(key);
        final writeIv = Uint8List.fromList(iv);
        final writeMac = Uint8List.fromList(macKey ?? const []);
        _customKeys = [writeKey, writeIv, writeMac];
        try {
          _protection = custom.createProtection(writeKey, writeIv, writeMac);
        } catch (_) {
          _clearKeys();
          rethrow;
        }
    }
  }

  final DtlsSuite suite;
  late final DtlsRecordProtection _protection;
  List<Uint8List> _customKeys = const [];
  bool _disposed = false;
  final Uint8List _cid;
  final int Function(int)? _padding;
  final _ReplayWindow _replay;
  int _next;

  int get nextSequence => _next;
  int get highestSequence => _replay._highest;
  DtlsReplayState get replayState => _replay.snapshot;

  // TLS CBC permits up to 256 padding bytes. We only emit a single block.
  int get _receiveOverhead => switch (suite) {
    DtlsCipherSuite(mode: DtlsRecordMode.cbc, :final macLength) =>
      16 + macLength + 256,
    _ => suite.overhead,
  };

  Uint8List seal(int type, Uint8List data) {
    if (_disposed) throw StateError('DTLS record cipher disposed');
    if (type <= 0 || type > 255 || type == _cidType) {
      throw ArgumentError.value(type, 'type');
    }
    if (data.length > _maxPlaintext) throw StateError('DTLS record too large');
    if (_cid.isNotEmpty) {
      final zeros = _padding?.call(data.length) ?? 0;
      if (zeros < 0 || zeros >= _maxPlaintext - data.length) {
        throw StateError('Invalid DTLS inner plaintext size');
      }
      data = Uint8List(data.length + 1 + zeros)
        ..setAll(0, data)
        ..[data.length] = type;
      type = _cidType;
    }
    if (_next > _maxSequence) throw StateError('DTLS sequence exhausted');
    final sequence = _next++;
    final sealed = _protection.encrypt(
      _RecordContext(type, sequence, _cid),
      data,
    );
    if (sealed.length <= data.length ||
        sealed.length > data.length + suite.overhead) {
      throw StateError('Invalid DTLS record expansion');
    }
    return (BytesBuilder(copy: false)
          ..add(_header(type, 1, sequence, sealed.length, _cid))
          ..add(sealed))
        .takeBytes();
  }

  Uint8List? open(DtlsRecord record) => openRecord(record)?.body;

  /// Discard replays and failed authentication without advancing the window.
  /// With a CID the real content type is only available after decryption.
  DtlsRecord? openRecord(DtlsRecord record) {
    if (_disposed) throw StateError('DTLS record cipher disposed');
    final sequence = record.sequence;
    if (record.epoch != 1 ||
        (record.type == _cidType) != _cid.isNotEmpty ||
        record.body.isEmpty ||
        record.body.length > _maxPlaintext + _receiveOverhead ||
        !_replay.allows(sequence)) {
      return null;
    }
    Uint8List? clear;
    try {
      clear = _protection.decrypt(
        _RecordContext(record.type, sequence, _cid),
        record.body,
      );
    } on AuthenticationException {
      return null;
    }
    if (clear == null ||
        clear.length > _maxPlaintext ||
        record.body.length <= clear.length ||
        record.body.length > clear.length + _receiveOverhead) {
      return null;
    }
    var type = record.type;
    if (type == _cidType) {
      var end = clear.length;
      while (end > 0 && clear[end - 1] == 0) {
        end--;
      }
      if (end == 0 || clear[end - 1] == _cidType) return null;
      type = clear[end - 1];
      clear = Uint8List.sublistView(clear, 0, end - 1);
    }
    _replay.accept(sequence);
    return (type: type, epoch: record.epoch, sequence: sequence, body: clear);
  }

  void _clearKeys() {
    for (final key in _customKeys) {
      key.fillRange(0, key.length, 0);
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    try {
      _protection.dispose();
    } finally {
      _clearKeys();
    }
  }
}
