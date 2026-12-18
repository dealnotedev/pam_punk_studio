// Ported from pion/dtls v3.1.16, pkg/crypto/prf.
// SPDX-FileCopyrightText: 2026 The Pion community <https://pion.ly>
// SPDX-License-Identifier: MIT

part of 'records.dart';

/// TLS 1.2 P_hash (RFC 5246 §5). AES-256-GCM selects SHA-384.
Uint8List prf(
  List<int> secret,
  String label,
  List<int> seed,
  int size, {
  Hash hash = sha256,
}) {
  final mac = Hmac(hash, secret);
  final input = [...ascii.encode(label), ...seed];
  var a = input;
  final output = Uint8List(size);
  var offset = 0;
  while (offset < size) {
    a = mac.convert(a).bytes;
    final block = mac.convert([...a, ...input]).bytes;
    final end = min(size, offset + block.length);
    output.setRange(offset, end, block);
    offset = end;
  }
  return output;
}

/// RFC 4279 §2 and RFC 5489 §2. ECDHE-PSK supplies the shared secret.
Uint8List pskPreMasterSecret(Uint8List psk, {Uint8List? otherSecret}) {
  final n = otherSecret?.length ?? psk.length;
  if (n > 0xffff || psk.length > 0xffff) {
    throw ArgumentError('DTLS PSK input too long');
  }
  final secret = Uint8List(4 + n + psk.length);
  ByteData.sublistView(secret)
    ..setUint16(0, n)
    ..setUint16(n + 2, psk.length);
  if (otherSecret != null) secret.setAll(2, otherSecret);
  secret.setAll(n + 4, psk);
  return secret;
}

/// Expand the key block in wire order, then map write keys to the local role.
/// Sequence and replay state are only for an exclusive connection handover.
({RecordCipher outgoing, RecordCipher incoming}) deriveRecordCiphers(
  DtlsSuite suite,
  Uint8List master,
  Uint8List clientRandom,
  Uint8List serverRandom, {
  required bool client,
  Uint8List? localConnectionId,
  Uint8List? remoteConnectionId,
  int replayWindow = 64,
  DtlsReplayState? replayState,
  int Function(int)? padding,
  int initialSequence = 0,
}) {
  if (master.length != 48 ||
      clientRandom.length != 32 ||
      serverRandom.length != 32) {
    throw ArgumentError('Incorrect DTLS master secret or random length');
  }
  final block = prf(
    master,
    'key expansion',
    [...serverRandom, ...clientRandom],
    2 * (suite.macLength + suite.keyLength + suite.ivLength),
    hash: suite.hash,
  );
  var offset = 0;
  Uint8List take(int size) {
    final start = offset;
    offset += size;
    return Uint8List.sublistView(block, start, offset);
  }

  final clientMac = take(suite.macLength);
  final serverMac = take(suite.macLength);
  final clientKey = take(suite.keyLength);
  final serverKey = take(suite.keyLength);
  final clientIv = take(suite.ivLength);
  final serverIv = take(suite.ivLength);
  RecordCipher? outgoing;
  try {
    outgoing = RecordCipher(
      client ? clientKey : serverKey,
      client ? clientIv : serverIv,
      suite: suite,
      macKey: client ? clientMac : serverMac,
      connectionId: remoteConnectionId,
      padding: padding,
      initialSequence: initialSequence,
    );
    final incoming = RecordCipher(
      client ? serverKey : clientKey,
      client ? serverIv : clientIv,
      suite: suite,
      macKey: client ? serverMac : clientMac,
      connectionId: localConnectionId,
      replayWindow: replayWindow,
      replayState: replayState,
    );
    return (outgoing: outgoing, incoming: incoming);
  } catch (_) {
    outgoing?.dispose();
    rethrow;
  } finally {
    block.fillRange(0, block.length, 0);
  }
}
