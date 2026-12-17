import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:test/test.dart';

import '../tool/transfer.dart';

void main() {
  test('Both test senders accept exactly 1 byte through 48 MiB', () {
    const limit = 48 << 20;
    checkTransferSize(1);
    checkTransferSize(limit);
    expect(() => checkTransferSize(0), throwsRangeError);
    expect(() => checkTransferSize(limit + 1), throwsRangeError);
  });

  test('Incorrect progress stops the sender before the next window', () async {
    final channel = _Channel();
    channel.reply({'type': 'ready'});
    channel.reply({'type': 'progress', 'bytes': 1});
    await expectLater(
      sendFile(channel, (1 << 20) + 1, null),
      throwsFormatException,
    );
    expect(channel.bytes, 1 << 20);
    expect(channel.sentControls, ['begin']);
    expect(channel.inbox.hasListener, isFalse);
  });

  test('A wrong SHA-256 receipt cannot mark the transfer complete', () async {
    final channel = _Channel();
    channel.reply({'type': 'ready'});
    channel.reply({'type': 'progress', 'bytes': 1});
    channel.reply({'type': 'received', 'bytes': 1, 'sha256': '0' * 64});
    await expectLater(sendFile(channel, 1, null), throwsFormatException);
    expect(channel.sentControls, ['begin', 'end']);
    expect(channel.inbox.hasListener, isFalse);
  });

  test('A non-object control fails before sending any payload', () async {
    final channel = _Channel();
    channel.inbox.add(const TextMessage('[]'));
    await expectLater(sendFile(channel, 1, null), throwsFormatException);
    expect(channel.bytes, 0);
    expect(channel.inbox.hasListener, isFalse);
  });
}

final class _Channel implements DataChannel {
  final inbox = StreamController<DataChannelMessage>();
  final sentControls = <String>[];
  int bytes = 0;

  void reply(Map<String, Object> control) =>
      inbox.add(TextMessage(jsonEncode(control)));

  @override
  int get maxMessageSize => 16384;

  @override
  Stream<DataChannelMessage> get messages => inbox.stream;

  @override
  Future<void> sendBytes(Uint8List chunk) async {
    bytes += chunk.length;
  }

  @override
  Future<void> sendText(String text) async {
    sentControls.add(jsonDecode(text)['type'] as String);
  }
}
