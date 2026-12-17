import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:pam_punk_webrtc/datachannel.dart';
import 'package:pam_punk_webrtc/sctp.dart';
import 'package:pam_punk_webrtc/src/ice/transport.dart';
import 'package:pam_punk_webrtc/src/sctp/packet.dart';
import 'package:test/test.dart';

final _binary = Platform.environment['PION_INTEROP'];
const _limit = Duration(seconds: 8);

// Roles are named after the upstream endpoint. Dart initiates SCTP for all
// three and independently selects the DataChannel opening direction.
enum _PionRole { accept, dial, negotiated }

const _wireTypes = {
  DataChannelType.reliable: 0x00,
  DataChannelType.reliableUnordered: 0x80,
  DataChannelType.partialReliableRexmit: 0x01,
  DataChannelType.partialReliableRexmitUnordered: 0x81,
  DataChannelType.partialReliableTimed: 0x02,
  DataChannelType.partialReliableTimedUnordered: 0x82,
};

Map<String, Object> _fields(int id, DataChannelConfig config) => {
  'stream': id,
  'channelType': _wireTypes[config.channelType]!,
  'priority': config.priority,
  'reliabilityParameter': config.reliabilityParameter,
  'label': config.label,
  'protocol': config.protocol,
};

/// Check the actual SCTP message headers in each direction independently of
/// the application counters. Only the first fragment carries a PPID in I-DATA.
final class _Trace {
  final _seen = <int>{};
  final messages = <({int ppid, bool unordered})>[];
  final control = <int>[];
  final forwarded = Completer<void>();

  void observe(Uint8List packet) {
    final tag = ByteData.sublistView(packet).getUint32(4);
    for (final c in Chunk.parse(packet, tag)) {
      if (c.type == Chunk.forwardTsn || c.type == Chunk.iForwardTsn) {
        if (!forwarded.isCompleted) forwarded.complete();
      }
      if (c.type != Chunk.data && c.type != Chunk.iData) continue;
      if (c.flags & 2 == 0 || !_seen.add(c.fields.getUint32(0))) continue;
      final header = c.type == Chunk.data ? 12 : 16;
      final ppid = c.fields.getUint32(header - 4);
      messages.add((ppid: ppid, unordered: c.flags & 4 != 0));
      if (ppid == 50) control.add(c.bytes[header]);
    }
  }

  void verify({required int? dcep, required bool unordered}) {
    expect(control, [?dcep]);
    expect(messages, [
      if (dcep != null) (ppid: 50, unordered: false),
      for (final ppid in [51, 53, 56, 57]) (ppid: ppid, unordered: unordered),
    ]);
  }
}

final class _Peer {
  _Peer(this.process)
    : input = StreamIterator(
        process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
      ),
      log = process.stderr.transform(utf8.decoder).join();

  final Process process;
  final StreamIterator<String> input;
  final Future<String> log;
  final sent = _Trace(), received = _Trace();
  final errors = <Object>[];
  late final SctpAssociation association;
  bool dropNextData = false;

  void send(Map<String, Object> data) =>
      process.stdin.writeln(jsonEncode(data));

  Future<Map<String, dynamic>> read(String type) async {
    if (!await input.moveNext().timeout(_limit)) {
      throw StateError('Pion stopped before $type. ${await log}');
    }
    final data = jsonDecode(input.current) as Map<String, dynamic>;
    expect(data['type'], type);
    return data;
  }

  static Future<_Peer> start(
    _PionRole role,
    int id,
    DataChannelConfig config, {
    bool interleaving = true,
    bool dropFirst = false,
  }) async {
    final ip = InternetAddress.loopbackIPv4;
    final socket = await UdpTransport.bind(ip);
    addTearDown(socket.close);
    final process = await Process.start(_binary!, [
      '-datachannel',
      role.name,
      if (interleaving) '-interleaving',
    ]);
    process.stdin.encoding = utf8;
    final peer = _Peer(process);
    addTearDown(() async {
      process.kill();
      await peer.input.cancel();
      final log = await peer.log;
      if (log.isNotEmpty) printOnFailure(log);
    });
    final remote = (await peer.read('ready'))['port'] as int;
    final association = peer.association = SctpAssociation(
      config: SctpConfig(
        enableInterleaving: interleaving,
        ackMode: SctpAckMode.immediate,
        sender: const SctpSenderOptions(
          initialRto: Duration(milliseconds: 300),
          minRto: Duration(milliseconds: 250),
        ),
      ),
      transmit: (packet) {
        peer.sent.observe(packet);
        if (peer.dropNextData &&
            (packet[12] == Chunk.data || packet[12] == Chunk.iData)) {
          peer.dropNextData = false;
          return;
        }
        socket.send(packet, ip, remote);
      },
      onError: peer.errors.add,
    );
    addTearDown(association.close);
    socket.listen((packet, address, port) {
      if (address != ip || port != remote) return;
      peer.received.observe(packet);
      association.receive(packet);
    }, peer.errors.add);
    peer.send({
      'port': socket.port,
      if (role != _PionRole.accept) ..._fields(id, config) else 'stream': id,
      if (dropFirst) 'dropFirst': true,
    });
    association.start();
    await association.connected.timeout(_limit);
    expect((await peer.read('connected'))['interleaving'], interleaving);
    expect(association.metadata!.interleaving, interleaving);
    return peer;
  }

  Future<RtcDataChannel> open(
    _PionRole role,
    int id,
    DataChannelConfig config,
  ) async {
    final channel =
        await (role == _PionRole.dial
                ? RtcDataChannel.accept(association)
                : RtcDataChannel.dial(association, id, config))
            .timeout(_limit);
    var opened = 0;
    channel.onOpen = () => opened++;
    await channel.opened.timeout(_limit);
    final report = await read('channel');
    final expected = _fields(id, config);
    expect(_fields(channel.id, channel.config), expected);
    expect(channel.config.negotiated, role == _PionRole.negotiated);
    for (final e in expected.entries) {
      expect(report[e.key], e.value, reason: e.key);
    }
    expect(report['negotiated'], config.negotiated);
    addTearDown(() => expect(opened, role == _PionRole.accept ? 1 : 0));
    return channel;
  }

  Future<Map<String, dynamic>> stats(int id, {int opens = 0}) async {
    // Pion invokes OnOpen from a separate goroutine after processing ACK.
    final watch = Stopwatch()..start();
    while (true) {
      send({'type': 'stats', 'stream': id});
      final stats = await read('stats');
      expect(stats['stream'], id);
      if (stats['opens'] != 0 || opens == 0 || watch.elapsed >= _limit) {
        expect(stats['opens'], opens);
        return stats;
      }
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> push(int id, Uint8List data, {bool drop = false}) async {
    send({
      'type': 'send',
      'stream': id,
      'text': true,
      'data': base64.encode(data),
      'dropFirst': drop,
    });
    expect((await read('send'))['stream'], id);
  }

  Future<Map<String, dynamic>> finish() async {
    await association.shutdown(timeout: _limit);
    final report = await read('closed');
    expect(report['shutdown'], isTrue);
    expect(report['aborted'], isFalse);
    expect(await process.exitCode.timeout(_limit), 0);
    expect(errors, isEmpty);
    return report;
  }
}

Future<void> _echo(RtcDataChannel channel, Uint8List bytes, bool text) async {
  final n = await channel.writeDataChannel(bytes, text).timeout(_limit);
  expect(n, bytes.length);
  final reply = await channel.readDataChannel().timeout(_limit);
  expect(reply?.isString, text);
  expect(reply?.bytes, bytes);
}

void main() {
  group('Dart DataChannel with upstream Pion', () {
    for (final role in _PionRole.values) {
      for (final MapEntry(key: type, value: wire) in _wireTypes.entries) {
        test(
          '${role.name} ${type.name} exchanges four application PPIDs',
          () async {
            final id = 17 + wire;
            final unordered = wire & 0x80 != 0;
            final config = DataChannelConfig(
              channelType: type,
              negotiated: role == _PionRole.negotiated,
              priority: unordered ? 65535 : 512,
              reliabilityParameter: switch (wire & 0x7f) {
                1 => 3,
                2 => 5000,
                _ => 0,
              },
              label: 'clip \u{1f39e} \u96ea \u0000 $wire',
              protocol: 'studio.v1',
            );
            final peer = await _Peer.start(
              role,
              id,
              config,
              interleaving: role == _PionRole.dial ? wire.isOdd : wire.isEven,
            );
            final channel = await peer.open(role, id, config);
            final opens = role == _PionRole.dial ? 1 : 0;
            expect((await peer.stats(id, opens: opens))['messagesReceived'], 0);
            expect(channel.messagesSent, 0);
            expect(channel.messagesReceived, 0);

            final text = utf8.encode('\ufeffclip \u0000 \u03bb \u{1f3a5}');
            final binary = Uint8List.fromList(List.generate(16384, (i) => i));
            await _echo(channel, text, true);
            await _echo(channel, binary, false);
            await _echo(channel, Uint8List(0), true);
            await _echo(channel, Uint8List(0), false);

            final n = text.length + binary.length;
            expect(channel.messagesSent, 4);
            expect(channel.messagesReceived, 4);
            expect(channel.bytesSent, n);
            expect(channel.bytesReceived, n);
            final stats = await peer.stats(id, opens: opens);
            expect(stats['messagesReceived'], 4);
            expect(stats['messagesSent'], 4);
            expect(stats['bytesReceived'], n);
            expect(stats['bytesSent'], n);
            final (sent, received) = switch (role) {
              _PionRole.accept => (3, 2),
              _PionRole.dial => (2, 3),
              _PionRole.negotiated => (null, null),
            };
            peer.sent.verify(dcep: sent, unordered: unordered);
            peer.received.verify(dcep: received, unordered: unordered);
            await peer.finish();
          },
        );
      }
    }

    for (final role in [_PionRole.dial, _PionRole.accept]) {
      test(
        '${role.name} reassembles an OPEN at the Pion 8192-byte limit',
        () async {
          // Header 12 + UTF-8 BOM 3 + label 8175 + protocol 2.
          final config = DataChannelConfig(
            label: '\ufeff${'x' * 8175}',
            protocol: 'v1',
            channelType: DataChannelType.partialReliableRexmit,
            reliabilityParameter: 0xffffffff,
          );
          const id = 0;
          final peer = await _Peer.start(role, id, config);
          final channel = await peer.open(role, id, config);
          await _echo(channel, Uint8List.fromList([1]), false);
          await peer.finish();
        },
      );

      test(
        'Reliable DCEP survives a lost Pion ${role == _PionRole.dial ? "OPEN" : "ACK"}',
        () async {
          const config = DataChannelConfig(
            label: 'drop',
            channelType: DataChannelType.partialReliableRexmitUnordered,
            reliabilityParameter: 0,
          );
          const id = 21;
          final peer = await _Peer.start(role, id, config, dropFirst: true);
          final channel = await peer.open(role, id, config);
          if (role == _PionRole.dial) await peer.stats(id, opens: 1);
          await _echo(channel, Uint8List.fromList([8]), false);
          expect(channel.messagesReceived, 1);
          expect((await peer.finish())['dropped'], 1);
        },
      );
    }

    for (final role in [_PionRole.negotiated, _PionRole.accept]) {
      test(
        '${role.name} commits zero retransmissions before the first data write',
        () async {
          final config = DataChannelConfig(
            negotiated: role == _PionRole.negotiated,
            channelType: DataChannelType.partialReliableRexmitUnordered,
            reliabilityParameter: 0,
          );
          const id = 43;
          final peer = await _Peer.start(role, id, config);
          final channel = await peer.open(role, id, config);
          peer.dropNextData = true;
          await channel.writeDataChannel(Uint8List.fromList([1]), false);
          await peer.sent.forwarded.future.timeout(_limit);
          // Isolate the intentionally lost message. A second PR message
          // may itself expire before Pion sends its delayed SACK.
          expect(peer.dropNextData, isFalse);
          expect(peer.association.stats.sender!.abandonedMessages, 1);
          await _echo(channel, Uint8List.fromList([2]), false);
          expect(channel.messagesSent, 2);
          expect(channel.messagesReceived, 1);
          expect((await peer.stats(id))['messagesReceived'], 1);
          await peer.finish();
        },
      );
    }

    test(
      'A lost timed message from Pion does not block its successor',
      () async {
        const role = _PionRole.dial;
        const config = DataChannelConfig(
          channelType: DataChannelType.partialReliableTimed,
          reliabilityParameter: 0,
        );
        const id = 16;
        final peer = await _Peer.start(role, id, config);
        final channel = await peer.open(role, id, config);
        await peer.stats(id, opens: 1);
        await peer.push(id, utf8.encode('expire'), drop: true);
        await peer.received.forwarded.future.timeout(_limit);
        final next = utf8.encode('deliver');
        await peer.push(id, next);
        final received = await channel.readDataChannel().timeout(_limit);
        expect(received?.bytes, next);
        expect(channel.messagesReceived, 1);
        final report = await peer.finish();
        expect(report['dropped'], 1);
        expect(report['iForwardTsnSent'], greaterThan(0));
      },
    );

    test('Pion can write first after a Dart read deadline expires', () async {
      const role = _PionRole.accept;
      const config = DataChannelConfig(priority: 0, reliabilityParameter: 123);
      const id = 65534;
      final peer = await _Peer.start(role, id, config);
      final channel = await peer.open(role, id, config);
      channel.setReadDeadline(
        DateTime.now().add(const Duration(milliseconds: 25)),
      );
      await expectLater(
        channel.readDataChannel(),
        throwsA(isA<TimeoutException>()),
      );
      channel.setReadDeadline(null);
      final first = utf8.encode('Pion speaks first');
      await peer.push(id, first);
      final reply = await channel.readDataChannel().timeout(_limit);
      expect(reply?.bytes, first);
      expect(reply?.isString, isTrue);
      expect(channel.messagesReceived, 1);
      expect(channel.messagesSent, 0);
      final stats = await peer.stats(id);
      expect(stats['bytesSent'], first.length);
      expect(stats['bytesReceived'], 0);
      // Pion treats the text flag and raw bytes separately. The raw
      // reader preserves non-UTF-8 payloads for applications to decode.
      await _echo(channel, Uint8List.fromList([0xff, 0]), true);
      await peer.finish();
    });

    test('An upstream ABORT reaches a pending DataChannel read', () async {
      const role = _PionRole.accept;
      const config = DataChannelConfig(label: 'interrupt');
      final peer = await _Peer.start(role, 3, config);
      final channel = await peer.open(role, 3, config);
      final cause = isA<SctpError>().having((e) => e.code, 'cause', 12);
      final pending = expectLater(channel.readDataChannel(), throwsA(cause));
      peer.send({'type': 'abort', 'reason': 'interop abort'});
      await pending.timeout(_limit);
      await expectLater(peer.association.done, throwsA(cause));
      final report = await peer.read('closed');
      expect(report['aborted'], isTrue);
      expect(report['shutdown'], isFalse);
      expect(await peer.process.exitCode.timeout(_limit), 0);
    });

    test(
      'Reset and reuse a stream while a second channel stays open',
      () async {
        const clip = DataChannelConfig(label: 'clip');
        const second = DataChannelConfig(label: 'status', protocol: 'json');
        final peer = await _Peer.start(_PionRole.accept, 7, clip);
        final first = await peer.open(_PionRole.accept, 7, clip);
        peer.send({'type': 'dial', ..._fields(8, second)});
        final status = await peer.open(_PionRole.dial, 8, second);
        await _echo(first, Uint8List.fromList([1, 2, 3]), false);
        await first.close().timeout(_limit);
        await first.done.timeout(_limit);
        await _echo(status, utf8.encode('ready'), true);

        final next = await peer.open(
          _PionRole.accept,
          7,
          const DataChannelConfig(label: 'next'),
        );
        expect(next, isNot(same(first)));
        final drained = Completer<void>();
        next.bufferedAmountLowThreshold = 0;
        next.onBufferedAmountLow = () {
          if (!drained.isCompleted) drained.complete();
        };
        await _echo(next, Uint8List(32768), false);
        await drained.future.timeout(_limit);
        expect(next.bufferedAmount, 0);
        peer.send({'type': 'reset', 'stream': 7});
        await peer.read('reset');
        await next.done.timeout(_limit);
        expect(await next.readDataChannel(), isNull);
        await _echo(status, utf8.encode('complete'), true);
        expect((await peer.finish())['resets'], greaterThanOrEqualTo(2));
      },
    );
  }, skip: _binary == null ? 'Set PION_INTEROP to the Pion binary' : false);
}
