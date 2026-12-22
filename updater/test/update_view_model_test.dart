import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pam_punk_studio_updater/core/app_version.dart';
import 'package:pam_punk_studio_updater/core/release_client.dart';
import 'package:pam_punk_studio_updater/core/update_failure.dart';
import 'package:pam_punk_studio_updater/core/update_package.dart';
import 'package:pam_punk_studio_updater/platform/updater_host.dart';
import 'package:pam_punk_studio_updater/update_view_model.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory root;
  late File executable;
  late FakeHost host;
  late List<int> payload;

  setUp(() {
    root = Directory.systemTemp.createTempSync('pam-punk-update-test-');
    executable = File(p.join(root.path, studioExecutable))
      ..writeAsStringSync('old');
    host = FakeHost();
    payload = ZipEncoder().encode(
      Archive()..addFile(ArchiveFile.string(studioExecutable, 'new')),
    );
  });

  tearDown(() => root.deleteSync(recursive: true));

  Future<UpdateViewModel> start({
    bool hasArchive = true,
    bool badHash = false,
  }) async {
    final digest = badHash ? sha256.convert([0]) : sha256.convert(payload);
    final dio = Dio()
      ..httpClientAdapter = _ResponseAdapter((options) {
        if (options.uri.host == 'github.com') {
          return ResponseBody.fromBytes(payload, 200);
        }
        return ResponseBody.fromString(
          jsonEncode({
            'tag_name': 'v0.2.0',
            'body': 'Studio update',
            'assets': [
              if (hasArchive)
                {
                  'name': 'update.zip',
                  'browser_download_url':
                      'https://github.com/${ReleaseClient.repository}/releases/download/v0.2.0/update.zip',
                  'size': payload.length,
                  'digest': 'sha256:$digest',
                },
            ],
          }),
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
    final model = UpdateViewModel(
      directory: root.path,
      host: host,
      client: ReleaseClient(dio: dio),
    );
    addTearDown(model.dispose);
    final ready = Completer<void>();
    void onChange() {
      if (!model.state.value.busy && !ready.isCompleted) ready.complete();
    }

    model.state.addListener(onChange);
    onChange();
    await ready.future;
    model.state.removeListener(onChange);
    return model;
  }

  test(
    'verifies staged executable before closing Studio, then opens the update',
    () async {
      final model = await start();
      expect(model.state.value.phase, UpdatePhase.available);
      await model.activate();
      expect(model.state.value.phase, UpdatePhase.done);
      expect(model.state.value.installedVersion, host.staged);
      expect(executable.readAsStringSync(), 'new');
      await model.activate();
      expect(host.calls, [
        'initialize',
        'version',
        'staged version',
        'lock',
        'stop',
        'unlock',
        'start',
        'close',
      ]);
    },
  );

  test('a bad checksum leaves the running installation in place', () async {
    final model = await start(badHash: true);
    await model.activate();
    expect(model.state.value.error, UpdateIssue.checksumMismatch);
    expect(executable.readAsStringSync(), 'old');
    expect(host.calls, ['initialize', 'version']);
  });

  test(
    'an unsafe ZIP reports the rejected entry before closing Studio',
    () async {
      payload = ZipEncoder().encode(
        Archive()
          ..addFile(ArchiveFile.string(studioExecutable, 'new'))
          ..addFile(ArchiveFile.string('data/../outside.dll', 'unsafe')),
      );
      final model = await start();
      await model.activate();
      expect(model.state.value.error, UpdateIssue.unsafePath);
      expect(model.state.value.rejectedPath, 'data/../outside.dll');
      expect(host.calls, ['initialize', 'version']);
      expect(executable.readAsStringSync(), 'old');
      await model.activate();
      expect(model.state.value.rejectedPath, isNull);
    },
  );

  test(
    'a staged version mismatch leaves the running installation in place',
    () async {
      host.staged = const AppVersion(0, 3, 0);
      final model = await start();
      await model.activate();
      expect(model.state.value.error, UpdateIssue.versionMismatch);
      expect(executable.readAsStringSync(), 'old');
      expect(host.calls, ['initialize', 'version', 'staged version']);
    },
  );

  test(
    'release without the update archive can still show notes and open Studio',
    () async {
      final model = await start(hasArchive: false);
      expect(model.state.value.phase, UpdatePhase.current);
      expect(model.state.value.release?.notes, 'Studio update');
      await model.activate();
      expect(host.calls, ['initialize', 'version', 'start', 'close']);
    },
  );
}

final class FakeHost implements UpdaterHost {
  final calls = <String>[];
  AppVersion staged = const AppVersion(0, 2, 0, 1);

  @override
  Future<void> initialize(String directory) async => calls.add('initialize');

  @override
  Future<AppVersion> readVersion({bool staged = false}) async {
    calls.add(staged ? 'staged version' : 'version');
    return staged ? this.staged : const AppVersion(0, 1, 0, 1);
  }

  @override
  Future<bool> beginInstall() async {
    calls.add('lock');
    return true;
  }

  @override
  Future<void> endInstall() async => calls.add('unlock');

  @override
  Future<void> stopStudio() async => calls.add('stop');

  @override
  Future<void> startStudio() async => calls.add('start');

  @override
  Future<void> close() async => calls.add('close');
}

final class _ResponseAdapter implements HttpClientAdapter {
  _ResponseAdapter(this.respond);
  final ResponseBody Function(RequestOptions) respond;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async => respond(options);

  @override
  void close({bool force = false}) {}
}
