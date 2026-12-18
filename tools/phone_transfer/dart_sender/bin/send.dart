import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:pam_punk_phone_sender/src/qr_display.dart';
import 'package:pam_punk_phone_transfer/pam_punk_phone_transfer.dart';

ArgParser senderParser() => ArgParser()
  ..addOption('send-file', help: 'Path to a test MP4, up to 48 MiB.')
  ..addOption(
    'origin',
    defaultsTo: defaultOrigin,
    help: 'Trusted receiver origin.',
  )
  ..addOption(
    'timeout',
    defaultsTo: '300',
    help: 'Overall timeout in seconds, including the QR page.',
  )
  ..addFlag(
    'invitation-json',
    negatable: false,
    help: 'Write a private invitation to an automation pipe.',
  )
  ..addFlag(
    'relay-only',
    negatable: false,
    help: 'Require a TURN relay on this sender for a connectivity test.',
  )
  ..addFlag(
    'direct-only',
    negatable: false,
    help: 'Require a direct connection for a connectivity test.',
  )
  ..addFlag(
    'sctp-diagnostics',
    negatable: false,
    help: 'Write SCTP counters and transfer events to stderr.',
  )
  ..addFlag(
    'receiver-stats',
    negatable: false,
    help:
        'Request a diagnostic QR and write browser WebRTC counters to stderr.',
  )
  ..addOption(
    'sctp-mtu',
    help: 'Limit outbound SCTP packets to 576–1152 bytes for testing.',
  )
  ..addFlag('help', abbr: 'h', negatable: false);

typedef TransportOptions = ({
  bool relayOnly,
  bool directOnly,
  bool diagnostics,
  bool receiverStats,
  int? sctpSendMtu,
});

TransportOptions transportOptions(ArgResults args) {
  final relayOnly = args.flag('relay-only');
  final directOnly = args.flag('direct-only');
  final mtu = args.option('sctp-mtu');
  final limit = mtu == null ? null : int.parse(mtu, radix: 10);
  if ((directOnly && relayOnly) ||
      (limit != null && (limit < 576 || limit > 1152))) {
    throw const FormatException();
  }
  return (
    relayOnly: relayOnly,
    directOnly: directOnly,
    diagnostics: args.flag('sctp-diagnostics'),
    receiverStats: args.flag('receiver-stats'),
    sctpSendMtu: limit,
  );
}

Future<void> main(List<String> arguments) async {
  final parser = senderParser();
  late final String path;
  late final Uri origin;
  late final bool automation;
  late final TransportOptions transport;
  late final Duration timeout;
  try {
    final args = parser.parse(arguments);
    if (args.flag('help')) {
      stdout.writeln(parser.usage);
      return;
    }
    path = args.option('send-file') ?? '';
    origin = parseOrigin(args.option('origin')!);
    automation = args.flag('invitation-json');
    transport = transportOptions(args);
    final seconds = int.tryParse(args.option('timeout')!);
    if (args.rest.isNotEmpty ||
        path.isEmpty ||
        seconds == null ||
        seconds < 1 ||
        seconds > 3600 ||
        (automation && stdout.hasTerminal)) {
      throw const FormatException();
    }
    timeout = Duration(seconds: seconds);
  } on FormatException {
    stderr.writeln(
      'Use --send-file with a trusted HTTPS origin or local loopback. '
      'Use --invitation-json only through a private pipe. '
      'Choose at most one route and an SCTP MTU of 576–1152. See --help.',
    );
    exitCode = 2;
    return;
  }

  final stop = Completer<String>();
  void abort(String reason) {
    if (!stop.isCompleted) stop.complete(reason);
  }

  final timer = Timer(timeout, () => abort('Sender timed out.'));
  final interrupt = ProcessSignal.sigint.watch().listen(
    (_) => abort('Cancelled.'),
  );
  QrDisplay? display;
  final clock = Stopwatch();
  Future<void> openDisplay() async {
    final page = display = await QrDisplay.open();
    stderr.writeln(
      'Open ${page.url} on this PC and click Show QR code. Press Ctrl+C to cancel.',
    );
    await Future.any([page.started, stop.future]);
  }

  try {
    final result = await sendClip(
      path: path,
      origin: origin,
      stop: stop.future,
      relayOnly: transport.relayOnly,
      directOnly: transport.directOnly,
      sctpSendMtu: transport.sctpSendMtu,
      onDiagnostics: transport.diagnostics
          ? (snapshot) => stderr.writeln('[SCTP] ${jsonEncode(snapshot)}')
          : null,
      onReceiverStats: transport.receiverStats
          ? (sample) => stderr.writeln('[PHONE] ${jsonEncode(sample)}')
          : null,
      beforeInvitation: automation ? null : openDisplay,
      onInvitation: (url, lifetime) {
        if (automation) {
          stdout.writeln(
            jsonEncode({
              'type': 'invitation',
              'url': url,
              'expiresIn': lifetime.inSeconds,
            }),
          );
        } else {
          display!.show(url, lifetime);
        }
      },
      onConnecting: () {
        clock.start();
        unawaited(display?.close());
        stderr.writeln('Invitation claimed. Connecting.');
      },
      onSending: (_) {
        final prefix = transport.receiverStats ? '' : 'Signaling closed. ';
        stderr.writeln(
          '${prefix}Data channel ready in ${clock.elapsedMilliseconds} ms.',
        );
        clock.reset();
      },
      onRoute: (protocol, sender, receiver) {
        stderr.writeln('ICE: $protocol, sender $sender, receiver $receiver.');
      },
      onProgress: (bytes, total) {
        stderr.writeln('Phone acknowledged $bytes of $total bytes.');
      },
      onVerifying: () {},
    );
    stderr.writeln('Verified receipt in ${clock.elapsedMilliseconds} ms.');
    stderr.writeln('Peak sender RSS: ${ProcessInfo.maxRss} bytes.');
    stdout.writeln(
      jsonEncode({
        'bytes': result.bytes,
        'chunks': result.chunks,
        'sha256': result.sha256,
      }),
    );
  } catch (error) {
    // Neither browser messages, credentials, peer addresses nor paths belong in logs.
    stderr.writeln(switch (error) {
      TransferException(failure: TransferFailure.cancelled)
          when stop.isCompleted =>
        await stop.future,
      TransferException(:final message) => message,
      _ => 'Could not connect to the phone.',
    });
    exitCode = 1;
  } finally {
    timer.cancel();
    await interrupt.cancel();
    await display?.close();
  }
}
