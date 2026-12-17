import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

const _chunk = 16 * 1024;
const _window = 1024 * 1024;
const _limit = 48 * _window;

typedef Report = ({int bytes, int chunks, String sha256});

void checkTransferSize(int size) {
  RangeError.checkValueInInterval(size, 1, _limit, 'size');
}

/// Send one file using the harness protocol. The caller owns [input] and must
/// open it at the beginning. Null generates the deterministic Pion test pattern.
Future<Report> sendFile(
  DataChannel channel,
  int size,
  RandomAccessFile? input,
) async {
  checkTransferSize(size);
  if (channel.maxMessageSize < _chunk) {
    throw StateError('Remote message size too small');
  }
  if (input != null && await input.length() != size) {
    throw StateError('Input size changed before transfer');
  }
  final controls = StreamIterator(channel.messages);
  Future<void> expectControl(String type, {int? bytes, String? hash}) async {
    if (!await controls.moveNext()) {
      throw StateError('Channel closed before $type');
    }
    final message = controls.current;
    if (message is! TextMessage || message.text.length > 1024) {
      throw FormatException('Expected $type control message');
    }
    final response = jsonDecode(message.text);
    if (response is! Map<String, dynamic> ||
        response['type'] != type ||
        response['bytes'] != bytes ||
        response['sha256'] != hash) {
      throw FormatException('Invalid $type receipt');
    }
  }

  try {
    await channel.sendText(
      jsonEncode({
        'type': 'begin',
        'version': 1,
        'bytes': size,
        'mime': 'video/mp4',
        'chunkSize': _chunk,
      }),
    );
    await expectControl('ready');
    final digest = _DigestSink();
    final hash = sha256.startChunkedConversion(digest);
    final buffer = Uint8List(_chunk);
    if (input == null) {
      for (var i = 0; i < buffer.length; i++) {
        buffer[i] = i & 255;
      }
    }
    var sent = 0;
    var chunks = 0;
    while (sent < size) {
      final n = min(_chunk, size - sent);
      if (input != null) {
        var offset = 0;
        while (offset < n) {
          final count = await input.readInto(buffer, offset, n);
          if (count == 0) {
            throw StateError('Short read at byte ${sent + offset}');
          }
          offset += count;
        }
      }
      final chunk = Uint8List.sublistView(buffer, 0, n);
      hash.add(chunk);
      await channel.sendBytes(chunk);
      chunks++;
      sent += n;
      if (sent % _window == 0 || sent == size) {
        await expectControl('progress', bytes: sent);
      }
    }
    hash.close();
    if (input != null && await input.length() != size) {
      throw StateError('Input size changed during transfer');
    }
    final hex = digest.value.toString();
    await channel.sendText(
      jsonEncode({'type': 'end', 'bytes': sent, 'sha256': hex}),
    );
    await expectControl('received', bytes: sent, hash: hex);
    return (bytes: sent, chunks: chunks, sha256: hex);
  } finally {
    await controls.cancel();
  }
}

final class _DigestSink implements Sink<Digest> {
  late final Digest value;
  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
