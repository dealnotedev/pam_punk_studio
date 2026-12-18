// The test sender owns all file access. The Go receiver only learns about
// the content through the negotiated DataChannel.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_webrtc/pam_punk_webrtc.dart';

import 'harness_ice.dart';
import 'harness_sctp.dart';
import 'transfer.dart';

enum PionChannelMode { negotiated, dcepDart, dcepRemote }

Future<void> main(List<String> arguments) async {
  try {
    final args = arguments.toList();
    final tcp = args.isNotEmpty && args.last == '--tcp';
    if (tcp) args.removeLast();
    final transport = harnessRelay(args, allowTls: true);
    final relay = transport != null;
    if (tcp && relay) throw ArgumentError('Select a single transport');
    final address = await harnessAddress(args);
    final mode = args.remove('--dcep-dart')
        ? PionChannelMode.dcepDart
        : args.remove('--dcep-remote')
        ? PionChannelMode.dcepRemote
        : PionChannelMode.negotiated;
    if (relay && !address.isLoopback) {
      throw ArgumentError('The test TURN server uses loopback');
    }
    if (args.length != 1 &&
        (args.length != 3 || !['--size', '--file'].contains(args[1]))) {
      throw const FormatException(
        'Usage: pion_interop <pion-executable> [--size bytes | --file path] [--dcep-dart | --dcep-remote] [--interface IPv4|auto] [--tcp | --relay | --relay-tcp | --relay-tls | --relay-dtls]',
      );
    }
    final file = args.length == 3 && args[1] == '--file'
        ? File(args.last)
        : null;
    final size = args.length == 1
        ? 1 << 20
        : file != null
        ? await file.length()
        : int.parse(args.last);
    final timer = Stopwatch()..start();
    late Map<String, Object> ice, sctp;
    Future<Report> run(WebRtcConfiguration config) => runInterop(
      pion: args.first,
      mode: mode,
      file: file,
      size: size,
      configuration: config,
      onSelected: (value) => ice = value,
      onSctp: (value) => sctp = value,
    );
    final result = relay
        ? await withPionTurn(args.first, run, transport: transport)
        : await run(
            WebRtcConfiguration(
              bindAddresses: [address],
              networkTypes: tcp ? {IceNetworkType.tcp4} : {IceNetworkType.udp4},
              tcpType: tcp ? IceTcpType.active : null,
            ),
          );
    timer.stop();
    stdout.writeln(
      jsonEncode({
        'sender': 'dart',
        'receiver': 'pion',
        'mode': mode.name,
        'ice': ice,
        'sctp': sctp,
        'bytes': result.bytes,
        'chunks': result.chunks,
        'sha256': result.sha256,
        'elapsedMs': timer.elapsedMilliseconds,
      }),
    );
  } catch (error) {
    stderr.writeln('Dart to Pion: $error');
    exitCode = 1;
  }
}

Future<Report> runInterop({
  required String pion,
  required int size,
  PionChannelMode mode = PionChannelMode.negotiated,
  File? file,
  WebRtcConfiguration? configuration,
  void Function(Map<String, Object>)? onSelected,
  void Function(Map<String, Object>)? onSctp,
  String Function(String)? transformOffer,
}) async {
  checkTransferSize(size);
  final config =
      configuration ??
      WebRtcConfiguration(bindAddresses: [InternetAddress.loopbackIPv4]);
  final address = config.bindAddresses.single;
  final tcp =
      config.networkTypes.length == 1 &&
      config.networkTypes.contains(IceNetworkType.tcp4);
  final dcep = switch (mode) {
    PionChannelMode.negotiated => null,
    PionChannelMode.dcepDart => 'dart',
    PionChannelMode.dcepRemote => 'remote',
  };
  final receiver = await Process.start(File(pion).absolute.path, [
    '-receiver',
    if (dcep != null) ...['-receiver-dcep', dcep],
    if (tcp) '-tcp',
    '-interface',
    address.address,
    '-timeout',
    '60s',
  ]);
  final log = receiver.stderr.listen(stderr.add);
  final lines = StreamIterator(
    receiver.stdout.transform(utf8.decoder).transform(const LineSplitter()),
  );
  final peer = WebRtcPeer(configuration: config);
  receiver.stdin.done.ignore();

  Future<Map<String, dynamic>> readSignal() async {
    if (!await lines.moveNext()) {
      throw StateError('Pion exited before signaling completed');
    }
    return jsonDecode(lines.current) as Map<String, dynamic>;
  }

  Future<Report> run() async {
    final offer = await readSignal();
    if (offer['type'] != 'offer') {
      throw const FormatException('Expected Pion offer');
    }
    final sdp = offer['sdp'] as String;
    final answer = await peer.answer(
      transformOffer?.call(sdp) ?? sdp,
      negotiatedChannelId: dcep == null ? 0 : null,
    );
    receiver.stdin.writeln(jsonEncode({'type': 'answer', 'sdp': answer}));
    await receiver.stdin.flush();
    final channel = await switch (mode) {
      PionChannelMode.negotiated => peer.connected,
      PionChannelMode.dcepDart => peer.openDataChannel(
        const DataChannelConfig(label: 'transfer', protocol: 'pam-punk/1'),
      ),
      PionChannelMode.dcepRemote => peer.acceptDataChannel(),
    };
    if (channel.id != (mode == PionChannelMode.dcepDart ? 1 : 0) ||
        channel.config.label != 'transfer' ||
        channel.config.negotiated != (dcep == null) ||
        channel.config.channelType != DataChannelType.reliable ||
        dcep != null && channel.config.protocol != 'pam-punk/1') {
      throw StateError('Unexpected Pion transfer channel');
    }
    onSelected?.call(describeIce(peer));
    final input = await file?.open();
    final Report local;
    try {
      local = await sendFile(channel, size, input);
    } finally {
      await input?.close();
    }
    onSctp?.call(describeSctp(peer));
    final pair = peer.selectedPair!;
    final role = peer.iceRole.name;
    await peer.shutdown();
    receiver.stdin.writeln(jsonEncode({'type': 'done'}));
    await receiver.stdin.close();
    final remote = await readSignal();
    final ice = remote['ice'] as Map<String, dynamic>;
    if (remote['dcep'] != dcep ||
        ice['loopback'] != address.isLoopback ||
        ice['protocol'] != (tcp ? 'tcp' : 'udp') ||
        pair.local.isTcp != tcp ||
        ice['role'] == role ||
        pair.responsesReceived < 1 ||
        remote['sha256'] != local.sha256 ||
        remote['chunks'] != local.chunks ||
        remote['bytes'] != local.bytes ||
        await receiver.exitCode != 0) {
      throw StateError('Unexpected Pion transfer report');
    }
    return local;
  }

  try {
    return await run().timeout(const Duration(seconds: 65));
  } finally {
    await peer.close();
    receiver.kill();
    await receiver.exitCode;
    await lines.cancel();
    await log.cancel();
  }
}
