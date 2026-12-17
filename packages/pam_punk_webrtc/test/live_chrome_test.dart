import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pam_punk_webrtc/ice.dart';
import 'package:test/test.dart';

import '../tool/chrome_interop.dart' show ChromeChannelMode, runChrome;
import '../tool/harness_ice.dart' show withPionTurn;

void main() {
  final chrome = Platform.environment['CHROME_EXECUTABLE'];
  if (chrome == null) {
    test(
      'Live Chrome receiver',
      () {},
      skip: 'Set CHROME_EXECUTABLE to the Chrome executable',
    );
    return;
  }
  final receiver = File('tool/chrome/receiver.js');
  test('Direct ICE TCP delivers the Studio MP4 to Chrome', () async {
    final file = File('../../docs/images/studio-demo.mp4');
    final config = WebRtcConfiguration(
      bindAddresses: [InternetAddress.loopbackIPv4],
      networkTypes: {IceNetworkType.tcp4},
      tcpType: IceTcpType.passive,
    );
    final report = await runChrome(
      chrome: chrome,
      file: file,
      receiver: receiver,
      configuration: config,
    );
    expect((report['pair'] as Map)['protocol'], 'tcp');
    final sctp = report['sctp'] as Map;
    expect(sctp['data'], anyOf('DATA', 'I-DATA'));
    expect(sctp['sacksReceived'], greaterThan(0));
    expect(sctp['packetsReceived'], greaterThan(0));
    expect(report['width'], 720);
    expect(
      report['sha256'],
      (await sha256.bind(file.openRead()).single).toString(),
    );
  }, timeout: const Timeout(Duration(seconds: 75)));

  for (final mode in [
    ChromeChannelMode.dcepDart,
    ChromeChannelMode.dcepRemote,
  ]) {
    final dartOpens = mode == ChromeChannelMode.dcepDart;
    final opener = dartOpens ? 'Dart' : 'Chrome';
    test(
      '$opener opens a DCEP transfer channel alongside an unordered probe',
      () async {
        final file = File('../../docs/images/studio-demo.mp4');
        final report = await runChrome(
          chrome: chrome,
          file: file,
          receiver: receiver,
          mode: mode,
        );
        expect(report['mode'], mode.name);
        expect(report['channels'], {
          'transfer': {
            'label': 'transfer',
            'protocol': 'pam-punk/1',
            'id': dartOpens ? 1 : 0,
            'negotiated': false,
            'ordered': true,
            'maxRetransmits': null,
            'maxPacketLifeTime': null,
          },
          'probe': {
            'label': 'probe',
            'protocol': 'pam-punk/1',
            'id': dartOpens ? 0 : 1,
            'negotiated': false,
            'ordered': false,
            'maxRetransmits': dartOpens ? 3 : null,
            'maxPacketLifeTime': dartOpens ? null : 3000,
            'echoed': 4,
            'closed': true,
          },
        });
        final length = await file.length();
        expect(report['bytes'], length);
        expect(report['chunks'], (length / 16384).ceil());
        expect(
          report['sha256'],
          (await sha256.bind(file.openRead()).single).toString(),
        );
        expect(report['width'], greaterThan(0));
        expect(report['height'], greaterThan(0));
        expect(report['duration'], greaterThan(0));
        expect((report['pair'] as Map)['dtlsState'], 'connected');
      },
      timeout: const Timeout(Duration(seconds: 75)),
    );
  }

  final pion = Platform.environment['PION_INTEROP'];
  if (pion != null) {
    for (final transport in ['udp', 'tcp']) {
      test(
        'Chrome decodes a Studio clip through Pion TURN over $transport',
        () async {
          final file = File('../../docs/images/studio-demo.mp4');
          final report = await withPionTurn(
            pion,
            (config) => runChrome(
              chrome: chrome,
              file: file,
              receiver: receiver,
              configuration: config,
            ),
            transport: transport,
          );
          final pair = report['pair'] as Map<String, dynamic>;
          expect(pair['localType'], 'relay');
          expect(pair['remoteType'], 'relay');
          expect(
            report['sha256'],
            (await sha256.bind(file.openRead()).single).toString(),
          );
          expect(report['width'], greaterThan(0));
        },
        timeout: const Timeout(Duration(seconds: 75)),
      );
    }
  }

  test('Chrome receives and decodes the real Studio MP4 over WebRTC', () async {
    final file = File('../../docs/images/studio-demo.mp4');
    final length = await file.length();
    final digest = await sha256.bind(file.openRead()).single;
    final report = await runChrome(
      chrome: chrome,
      file: file,
      receiver: receiver,
    );

    expect(report['bytes'], length);
    expect(report['chunks'], (length / 16384).ceil());
    expect(report['sha256'], digest.toString());
    expect(report['width'], greaterThan(0));
    expect(report['height'], greaterThan(0));
    expect(report['duration'], greaterThan(0));
    final channels = report['channels'] as Map;
    expect(channels.keys, ['transfer']);
    expect(channels['transfer']['negotiated'], isTrue);
    expect(channels['transfer']['id'], 0);

    final pair = report['pair'] as Map<String, dynamic>;
    expect(pair['state'], 'succeeded');
    expect(pair['protocol'], 'udp');
    expect(pair['localType'], anyOf('host', 'prflx'));
    expect(pair['remoteType'], 'host');
    expect(pair['dtlsState'], 'connected');
    expect(pair['bytesReceived'], greaterThanOrEqualTo(length));
    expect(pair['bytesSent'], greaterThan(0));
  }, timeout: const Timeout(Duration(seconds: 75)));

  test(
    'A matching digest cannot make Chrome accept undecodable video',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'chrome-invalid-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final file = await File('${directory.path}/bad.mp4')
          .writeAsString('Invalid clip');
      await expectLater(
        runChrome(chrome: chrome, file: file, receiver: receiver),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'reason',
            contains('MP4 decode failed'),
          ),
        ),
      );
    },
    timeout: const Timeout(Duration(seconds: 75)),
  );
}
