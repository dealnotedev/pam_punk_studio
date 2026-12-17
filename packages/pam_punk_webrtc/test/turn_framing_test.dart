import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/src/ice/turn_stream.dart';
import 'package:pam_punk_webrtc/stun.dart';
import 'package:test/test.dart';

void main() {
  test('STUN and padded ChannelData frames survive every TCP split point', () {
    final binding = StunMessage.bindingRequest().bytes;
    final frames = [
      binding,
      Uint8List.fromList([0x40, 1, 0, 1, 17, 0, 0, 0]),
      Uint8List.fromList([0x40, 2, 0, 0]),
      Uint8List.fromList([0x4f, 255, 0, 4, 9, 2, 6, 3]),
      binding,
    ];
    final bytes = Uint8List.fromList(frames.expand((f) => f).toList());
    for (var i = 0; i <= bytes.length; i++) {
      final decoded = <Uint8List>[];
      final parser = TurnStreamFrames();
      parser.add(Uint8List.sublistView(bytes, 0, i), decoded.add);
      parser.add(Uint8List.sublistView(bytes, i), decoded.add);
      expect(decoded, frames, reason: 'split at $i');
    }
  });

  test('a maximum-length data frame is delivered exactly once', () {
    final parser = TurnStreamFrames();
    final decoded = <Uint8List>[];
    final frame = Uint8List(65540)..setAll(0, [0x40, 1, 255, 255]);
    parser.add(Uint8List.sublistView(frame, 0, 65539), decoded.add);
    expect(decoded, isEmpty);
    parser.add(Uint8List(1), decoded.add);
    expect(decoded.single, frame);
  });

  test('reject unaligned STUN lengths and reserved channel numbers', () {
    for (final header in [
      [0, 1, 0, 1],
      [0x50, 0, 0, 0],
      [255, 255, 0, 1],
    ]) {
      expect(
        () => TurnStreamFrames().add(Uint8List.fromList(header), (_) {}),
        throwsFormatException,
      );
    }
  });

  test('cancellation interrupts a stalled TLS handshake', () async {
    final ip = InternetAddress.loopbackIPv4;
    final listener = await ServerSocket.bind(ip, 0);
    addTearDown(listener.close);
    final hello = Completer<void>();
    final eof = Completer<void>();
    listener.listen((socket) {
      addTearDown(socket.destroy);
      socket.listen((_) {
        if (!hello.isCompleted) hello.complete();
      }, onDone: eof.complete);
    });
    final stop = Completer<void>();
    const limit = Duration(seconds: 3);
    final result = TurnStreamTransport.connect(
      bindAddress: ip,
      server: ip,
      serverPort: listener.port,
      host: ip.address,
      tls: true,
      timeout: const Duration(seconds: 30),
      cancelled: stop.future,
    );
    final cancelled = expectLater(
      result.timeout(limit),
      throwsA(isA<SocketException>()),
    );
    await hello.future.timeout(limit);
    stop.complete();
    await cancelled;
    await eof.future.timeout(limit);
  });
}
