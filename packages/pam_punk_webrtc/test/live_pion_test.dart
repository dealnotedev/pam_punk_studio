import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/ice.dart';
import 'package:test/test.dart';

import '../tool/harness_ice.dart' show withPionTurn;
import '../tool/pion_interop.dart' show runInterop, PionChannelMode;

void main() {
  final pion = Platform.environment['PION_INTEROP'];
  if (pion == null) {
    test(
      'Live Pion receiver',
      () {},
      skip: 'Set PION_INTEROP to the receiver executable',
    );
    return;
  }

  for (final mode in [PionChannelMode.dcepDart, PionChannelMode.dcepRemote]) {
    test(
      'Studio MP4 with a dynamic Pion channel opened by ${mode.name}',
      () async {
        final file = File('../../docs/images/studio-demo.mp4');
        final report = await runInterop(
          pion: pion,
          size: await file.length(),
          file: file,
          mode: mode,
        );
        expect(report.bytes, await file.length());
        expect(report.chunks, 38);
        expect(
          report.sha256,
          (await sha256.bind(file.openRead()).single).toString(),
        );
      },
      timeout: const Timeout(Duration(seconds: 75)),
    );
  }

  test('Direct ICE TCP delivers the Studio MP4 to Pion', () async {
    final file = File('../../docs/images/studio-demo.mp4');
    final config = WebRtcConfiguration(
      bindAddresses: [InternetAddress.loopbackIPv4],
      networkTypes: {IceNetworkType.tcp4},
      tcpType: IceTcpType.active,
    );
    late Map<String, Object> selected, sctp;
    final report = await runInterop(
      pion: pion,
      file: file,
      size: await file.length(),
      configuration: config,
      onSelected: (p) => selected = p,
      onSctp: (profile) => sctp = profile,
    );
    expect(selected['protocol'], 'tcp');
    expect(sctp['data'], 'I-DATA');
    expect(sctp['partialReliability'], 'iForwardTsn');
    expect(sctp['streamReset'], isTrue);
    expect(sctp['sacksReceived'], greaterThan(0));
    expect(
      report.sha256,
      (await sha256.bind(file.openRead()).single).toString(),
    );
  }, timeout: const Timeout(Duration(seconds: 75)));

  for (final transport in ['udp', 'tcp', 'tls', 'dtls']) {
    test(
      'Dart sends the Studio MP4 to Pion through TURN over $transport',
      () async {
        final file = File('../../docs/images/studio-demo.mp4');
        final length = await file.length();
        late Map<String, Object> selected;
        final report = await withPionTurn(
          pion,
          (config) => runInterop(
            pion: pion,
            size: length,
            file: file,
            configuration: config,
            onSelected: (pair) => selected = pair,
          ),
          transport: transport,
        );
        expect(selected['localType'], 'relay');
        expect(selected['turnTransport'], transport);
        expect(report.bytes, length);
        expect(
          report.sha256,
          (await sha256.bind(file.openRead()).single).toString(),
        );
      },
    );
  }

  test(
    'Dart sends one byte and verifies the Pion DataChannel receipt',
    () async {
      expect(await runInterop(pion: pion, size: 1), (
        bytes: 1,
        chunks: 1,
        sha256: sha256.convert([0]).toString(),
      ));
    },
  );

  test(
    'A file with distinct chunks crosses the 1 MiB progress boundary',
    () async {
      final directory = await Directory.systemTemp.createTemp('pion-live-');
      addTearDown(() => directory.delete(recursive: true));
      final payload = Uint8List((1 << 20) + 3);
      for (var i = 0; i < payload.length; i++) {
        payload[i] = (i + (i >> 14)) & 255;
      }
      final file = await File('${directory.path}/sample.bin')
          .writeAsBytes(payload);
      final result = await runInterop(
        pion: pion,
        size: payload.length,
        file: file,
      );
      expect(result.bytes, payload.length);
      expect(result.chunks, 65);
      expect(result.sha256, sha256.convert(payload).toString());
    },
  );

  test('Dart rejects a live Pion certificate with a changed SDP pin', () async {
    await expectLater(
      runInterop(
        pion: pion,
        size: 1,
        transformOffer: (offer) => offer.replaceFirstMapped(
          RegExp(r'a=fingerprint:sha-256 ([0-9a-fA-F])'),
          (m) => 'a=fingerprint:sha-256 ${m[1] == '0' ? '1' : '0'}',
        ),
      ),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'cause',
          contains('fingerprint mismatch'),
        ),
      ),
    );
  });
}
