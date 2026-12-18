import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_phone_transfer/src/failure.dart';
import 'package:pam_punk_phone_transfer/src/transfer.dart';
import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';
import 'package:test/test.dart';

const _mib = 1024 * 1024;

Matcher _fails(TransferFailure failure) => throwsA(
  isA<TransferException>().having((e) => e.failure, 'failure', failure),
);

void main() {
  late File file;
  setUp(() async {
    final temp = await Directory.systemTemp.createTemp('phone-transfer-');
    addTearDown(() => temp.delete(recursive: true));
    file = File('${temp.path}/private-source.mp4');
  });

  Future<Clip> open(List<int> bytes) async {
    await file.writeAsBytes(bytes);
    final clip = await Clip.open(file.path);
    addTearDown(clip.close);
    return clip;
  }

  test('matches the Pion file protocol fixture and refuses reuse', () async {
    final fixture = File('../pam_punk_webrtc/test/fixtures/pion/transfer.json');
    final frames = jsonDecode(await fixture.readAsString()) as List;
    const name = 'Café #3 100% - 1250-6800 (2).mp4';
    file = File('${file.parent.path}/$name');
    final clip = await open(List.generate(19, (i) => i));
    final phone = _Phone(limit: 16);
    final result = await clip.send(
      phone,
      onReady: expectAsync0(() {
        expect(phone.controls, ['begin']);
        expect(phone.sent, 0);
      }),
    );
    expect(phone.trace, frames);
    expect(result.bytes, 19);
    expect(result.chunks, 2);
    expect(result.sha256, jsonDecode(frames.last['text'])['sha256']);
    expect(phone.inbox.hasListener, isFalse);
    await expectLater(clip.send(_Phone()), _fails(TransferFailure.fileMissing));
  });

  test('validates regular files and size before pairing', () async {
    await expectLater(
      Clip.open(file.parent.path),
      _fails(TransferFailure.fileMissing),
    );
    await expectLater(
      Clip.open(file.path),
      _fails(TransferFailure.fileMissing),
    );
    await file.create();
    await expectLater(
      Clip.open(file.path),
      _fails(TransferFailure.fileMissing),
    );
    for (final extra in [0, 1]) {
      final writer = await file.open(mode: FileMode.write);
      await writer.truncate(48 * _mib + extra);
      await writer.close();
      if (extra == 0) {
        await (await Clip.open(file.path)).close();
      } else {
        await expectLater(
          Clip.open(file.path),
          _fails(TransferFailure.tooLarge),
        );
      }
    }
  });

  test('acknowledges crossings when chunks do not divide a MiB', () async {
    final bytes = Uint8List(2 * _mib + 17043)..last = 42;
    final clip = await open(bytes);
    final progress = <int>[];
    final phone = _Phone(limit: 10000);
    final result = await clip.send(
      phone,
      onProgress: (sent, total) {
        expect(total, bytes.length);
        progress.add(sent);
      },
      onVerifying: expectAsync0(() {
        expect(progress.last, bytes.length);
        expect(phone.controls, ['begin']);
      }),
    );
    expect(result.sha256, sha256.convert(bytes).toString());
    expect(result.chunks, 212);
    expect(progress, [1050000, 2100000, bytes.length]);
    expect(phone.inbox.hasListener, isFalse);
  });

  test('rejects a file changed before the transfer starts', () async {
    final clip = await open([1, 2, 3]);
    await file.setLastModified(DateTime.utc(2020));
    final phone = _Phone();
    await expectLater(clip.send(phone), _fails(TransferFailure.fileChanged));
    expect(phone.sent, 0);
    expect(phone.controls, ['cancel']);
  });

  test('checks the file again before sending the digest', () async {
    final clip = await open([1]);
    final phone = _Phone();
    await expectLater(
      clip.send(
        phone,
        onProgress: (_, _) {
          file.setLastModifiedSync(DateTime.utc(2020));
        },
      ),
      _fails(TransferFailure.fileChanged),
    );
    expect(phone.controls, ['begin', 'cancel']);
  });

  test('rejects malformed controls before sending binary data', () async {
    for (final response in <DataChannelMessage>[
      BinaryMessage(Uint8List(1)),
      const TextMessage('[]'),
      const TextMessage('{'),
      const TextMessage('{"type":"cancel","code":"not a code"}'),
      const TextMessage('{"type":"progress","bytes":1}'),
      TextMessage('{"type":"ready","extra":"${"é" * 600}"}'),
    ]) {
      final clip = await open([1]);
      final phone = _Phone()..onReply = (_) => response;
      await expectLater(
        clip.send(phone, onReady: () => fail('Invalid ready response')),
        _fails(TransferFailure.interrupted),
      );
      expect(phone.sent, 0);
      expect(phone.inbox.hasListener, isFalse);
      await clip.close();
    }
  });

  test('a bad count stops the transfer before the next window', () async {
    final clip = await open(Uint8List(_mib + 1));
    final phone = _Phone()
      ..onReply = (control) {
        if (control['type'] == 'progress') control['bytes'] = 1;
        return TextMessage(jsonEncode(control));
      };
    await expectLater(clip.send(phone), _fails(TransferFailure.interrupted));
    expect(phone.sent, _mib);
    expect(phone.controls, ['begin']);
  });

  test('a cancellation interrupts a blocked send immediately', () async {
    final clip = await open(Uint8List(_mib + 1));
    final phone = _Phone()..cancelDuringWrite = true;
    await expectLater(
      clip.send(phone).timeout(const Duration(seconds: 3)),
      _fails(TransferFailure.cancelled),
    );
    expect(phone.sent, 16384);
    expect(phone.inbox.hasListener, isFalse);
  });

  test('desktop cancellation sends a control and releases the file', () async {
    final clip = await open(Uint8List(_mib + 1));
    final phone = _Phone();
    final stop = Completer<String>();
    await expectLater(
      clip.send(
        phone,
        stop: stop.future,
        onProgress: (_, _) {
          stop.complete('Cancelled.');
        },
      ),
      _fails(TransferFailure.cancelled),
    );
    expect(phone.sent, _mib);
    expect(phone.controls, ['begin', 'cancel']);
    expect(phone.inbox.hasListener, isFalse);
    await clip.close();
    expect(await file.length(), _mib + 1);
  });

  test('maps phone rejection codes without echoing remote data', () async {
    for (final (code, failure) in [
      ('integrity', TransferFailure.integrity),
      ('size', TransferFailure.tooLarge),
      ('private', TransferFailure.interrupted),
    ]) {
      final clip = await open([1]);
      final phone = _Phone()
        ..onReply = (_) =>
            TextMessage(jsonEncode({'type': 'error', 'code': code}));
      await expectLater(
        clip.send(phone),
        throwsA(
          isA<TransferException>()
              .having((e) => e.failure, 'failure', failure)
              .having((e) => e.message, 'message', isNot(contains('private'))),
        ),
      );
      expect(phone.sent, 0);
      await clip.close();
    }
  });

  test('a missing receipt is distinct from a mismatched digest', () async {
    for (final lost in [true, false]) {
      final clip = await open([42]);
      final phone = _Phone()
        ..onReply = (control) {
          if (control['type'] == 'received') {
            if (lost) return null;
            control['sha256'] = '0' * 64;
          }
          return TextMessage(jsonEncode(control));
        };
      await expectLater(
        clip.send(phone),
        _fails(lost ? TransferFailure.unconfirmed : TransferFailure.integrity),
      );
      expect(phone.controls, ['begin', 'end']);
      await clip.close();
    }
  });

  test('a stalled phone gets a separate, shorter receipt deadline', () async {
    for (final phase in ['ready', 'received']) {
      final clip = await open([1]);
      final phone = _Phone()..stallAt = phase;
      Duration? deadline;
      final send = runZoned(
        () => clip.send(phone),
        zoneSpecification: ZoneSpecification(
          createTimer: (self, parent, zone, duration, callback) {
            // Advance only the stalled protocol step, leaving file I/O alone.
            if (phone.stalled && deadline == null) {
              deadline = duration;
              return parent.createTimer(zone, Duration.zero, callback);
            }
            return parent.createTimer(zone, duration, callback);
          },
        ),
      );
      final receipt = phase == 'received';
      await expectLater(
        send,
        _fails(
          receipt ? TransferFailure.unconfirmed : TransferFailure.interrupted,
        ),
      );
      expect(
        deadline!.inMilliseconds,
        receipt ? 15000 : inInclusiveRange(20000, 30000),
      );
      expect(phone.inbox.hasListener, isFalse);
      await clip.close();
    }
  });
}

/// A synchronous reply can arrive before the local write Future completes.
final class _Phone implements DataChannel {
  _Phone({int limit = 65536}) : maxMessageSize = limit;
  final inbox = StreamController<DataChannelMessage>(sync: true);
  final trace = <Map<String, String>>[];
  final controls = <String>[];
  int size = 0, sent = 0, next = _mib;
  bool cancelDuringWrite = false;
  String? stallAt;
  bool stalled = false;
  DataChannelMessage? Function(Map<String, Object>) onReply = (control) =>
      TextMessage(jsonEncode(control));

  @override
  final int maxMessageSize;
  @override
  Stream<DataChannelMessage> get messages => inbox.stream;

  void _reply(Map<String, Object> control) {
    if (control['type'] == stallAt) {
      stalled = true;
      return;
    }
    final frame = onReply(control);
    if (frame == null) {
      unawaited(inbox.close());
      return;
    }
    if (frame is TextMessage) {
      trace.add({'from': 'receiver', 'text': frame.text});
    }
    inbox.add(frame);
  }

  @override
  Future<void> sendText(String text) async {
    trace.add({'from': 'sender', 'text': text});
    final control = jsonDecode(text) as Map<String, dynamic>;
    controls.add(control['type'] as String);
    if (control['type'] == 'begin') {
      size = control['bytes'] as int;
      _reply({'type': 'ready'});
    } else if (control['type'] == 'end') {
      _reply({'type': 'received', 'bytes': sent, 'sha256': control['sha256']});
    }
  }

  @override
  Future<void> sendBytes(Uint8List chunk) async {
    sent += chunk.length;
    if (size < 100) {
      trace.add({'from': 'sender', 'binary': base64Encode(chunk)});
    }
    if (cancelDuringWrite) {
      _reply({'type': 'cancel', 'code': 'cancelled'});
      return Completer<void>().future;
    }
    if (sent >= next || sent == size) {
      _reply({'type': 'progress', 'bytes': sent});
      next += _mib;
    }
  }
}
