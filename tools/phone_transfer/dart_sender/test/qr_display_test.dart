import 'dart:convert';
import 'dart:io';

import 'package:pam_punk_phone_sender/src/qr_display.dart';
import 'package:qr/qr.dart';
import 'package:test/test.dart';

void main() {
  const lifetime = Duration(minutes: 2);
  const invitation = 'https://example.invalid/receive/#private-test-ticket';
  late QrDisplay display;
  late HttpClient client;

  setUp(() async {
    display = await QrDisplay.open();
    client = HttpClient()..findProxy = (_) => 'DIRECT';
  });
  tearDown(() async {
    client.close(force: true);
    await display.close();
  });

  Future<({int status, String body, HttpHeaders headers})> fetch(
    String path, {
    String method = 'GET',
    Map<String, String> headers = const {},
  }) async {
    final request = await client.openUrl(method, display.url.resolve(path));
    headers.forEach(request.headers.set);
    final response = await request.close();
    return (
      status: response.statusCode,
      body: await utf8.decoder.bind(response).join(),
      headers: response.headers,
    );
  }

  Future<void> start() async {
    final result = await fetch(
      '/start',
      method: 'POST',
      headers: {
        'X-Show-QR': '1',
        'Sec-Fetch-Site': 'same-origin',
        'Origin': display.url.origin,
      },
    );
    expect(result.status, 204);
    await display.started.timeout(const Duration(seconds: 2));
  }

  test('only the local button starts the invitation', () async {
    expect(display.url.host, '127.0.0.1');
    expect(display.url.port, greaterThan(0));
    final page = await fetch('/');
    expect(page.status, 200);
    expect(page.body, contains('Show QR code'));
    expect(
      page.headers.value('Content-Security-Policy'),
      contains("frame-ancestors 'none'"),
    );
    expect(page.headers.value('Referrer-Policy'), 'no-referrer');
    expect((await fetch('/code.svg')).status, 404);
    expect((await fetch('/waiting')).status, 202);
    expect((await fetch('/start')).status, 404);
    expect((await fetch('/start', method: 'POST')).status, 403);
    for (final headers in [
      {'Host': 'example.invalid'},
      {'Sec-Fetch-Site': 'cross-site'},
      {'Sec-Fetch-Site': 'same-site'},
      {'Origin': 'https://example.invalid'},
    ]) {
      final result = await fetch(
        '/start',
        method: 'POST',
        headers: {'X-Show-QR': '1', ...headers},
      );
      expect(result.status, 403);
    }
    expect(() => display.show(invitation, lifetime), throwsStateError);
    await start();
    expect((await fetch('/waiting')).status, 202);
    expect(
      () => display.show(invitation, const Duration(seconds: 121)),
      throwsArgumentError,
    );
  });

  test('one invitation per session with a four-module quiet zone', () async {
    await start();
    display.show(invitation, lifetime);
    await start();
    expect(() => display.show(invitation, lifetime), throwsStateError);
    final remaining = await fetch('/waiting');
    expect(remaining.status, 204);
    expect(
      int.parse(remaining.headers.value('X-Seconds-Left')!),
      inInclusiveRange(1, 120),
    );
    for (final path in ['/', '/wait.js', '/code.svg']) {
      final asset = await fetch(path);
      expect(asset.status, 200);
      expect(asset.headers.value('Cache-Control'), 'no-store');
      expect(
        asset.headers.value('Cross-Origin-Resource-Policy'),
        'same-origin',
      );
      expect(asset.body, isNot(contains('private-test-ticket')));
    }
    expect((await fetch('/code.svg?copy')).status, 403);
    final blocked = await fetch(
      '/code.svg',
      headers: {'Sec-Fetch-Site': 'cross-site'},
    );
    expect(blocked.status, 403);
    expect(blocked.body, isEmpty);
    final image = await fetch('/code.svg');
    expect(image.headers.contentType?.mimeType, 'image/svg+xml');
    final matrix = QrImage(
      QrCode.fromData(
        data: invitation,
        errorCorrectLevel: QrErrorCorrectLevel.M,
      ),
    );
    final side = matrix.moduleCount + 8;
    expect(image.body, contains('viewBox="0 0 $side $side"'));
    final marks = RegExp(r'M(\d+) (\d+)h1v1h-1z').allMatches(image.body);
    expect(marks.map((m) => (int.parse(m[1]!), int.parse(m[2]!))), [
      for (var row = 0; row < matrix.moduleCount; row++)
        for (var col = 0; col < matrix.moduleCount; col++)
          if (matrix.isDark(row, col)) (col + 4, row + 4),
    ]);
  });

  test('expiry shuts down the display and cleanup is idempotent', () async {
    await start();
    display.show(invitation, const Duration(milliseconds: 10));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await expectLater(fetch('/code.svg'), throwsA(isA<IOException>()));
    await display.close();
    await display.close();
    expect(() => display.show(invitation, lifetime), throwsStateError);
  });
}
