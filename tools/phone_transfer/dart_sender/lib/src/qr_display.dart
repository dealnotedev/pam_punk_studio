import 'dart:async';
import 'dart:io';

import 'package:qr/qr.dart';

/// Renders a single invitation in memory. The desktop browser requests only
/// loopback URLs without the ticket.
final class QrDisplay {
  QrDisplay._(this._server)
    : url = Uri.parse('http://127.0.0.1:${_server.port}/') {
    _server.idleTimeout = const Duration(seconds: 5);
    _server.listen(_handle);
  }

  static Future<QrDisplay> open() async =>
      QrDisplay._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));

  final Uri url;
  final HttpServer _server;
  final _start = Completer<void>();
  final _age = Stopwatch();
  Duration _lifetime = Duration.zero;
  String? _svg;
  Timer? _expiry;
  Future<void>? _closing;

  /// The CLI waits here before requesting a ticket from signaling.
  Future<void> get started => _start.future;

  void show(String invitation, Duration lifetime) {
    if (!_start.isCompleted || _closing != null || _svg != null) {
      throw StateError('The QR display is not awaiting an invitation.');
    }
    if (lifetime <= Duration.zero || lifetime > const Duration(minutes: 2)) {
      throw ArgumentError('Invalid invitation lifetime.');
    }
    _lifetime = lifetime;
    _age.start();
    _expiry = Timer(lifetime, close);
    _svg = _render(invitation);
  }

  Future<void> close() => _closing ??= _stop();

  Future<void> _stop() async {
    _expiry?.cancel();
    _svg = null;
    await _server.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      response.headers
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('Cross-Origin-Resource-Policy', 'same-origin')
        ..set(
          'Content-Security-Policy',
          "default-src 'none'; frame-ancestors 'none'; base-uri 'none'; "
              "script-src 'self'; img-src 'self'; connect-src 'self'; style-src 'unsafe-inline'",
        );
      _serve(request, response);
      await response.close();
    } on IOException {
      // The tab or the sender can close while the countdown is polling.
    }
  }

  void _serve(HttpRequest request, HttpResponse response) {
    String? header(String key) => request.headers[key]?.join(',');
    final site = header('Sec-Fetch-Site');
    final origin = header('Origin');
    if (header('Host') != url.authority ||
        (site != null && site != 'none' && site != 'same-origin') ||
        (origin != null &&
            origin != url.origin &&
            !(origin == 'null' && site == 'same-origin')) ||
        request.uri.hasQuery) {
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    final path = request.uri.path;
    if (request.method == 'POST' &&
        path == '/start' &&
        header('X-Show-QR') == '1') {
      if (!_start.isCompleted) _start.complete();
      response.statusCode = HttpStatus.noContent;
      return;
    }
    if (request.method != 'GET') {
      response.statusCode = HttpStatus.forbidden;
      return;
    }
    final timeLeft = _lifetime - _age.elapsed;
    switch (path) {
      case '/':
        response.headers.contentType = ContentType.html;
        response.write(_page);
      case '/wait.js':
        response.headers.contentType = ContentType(
          'text',
          'javascript',
          charset: 'utf-8',
        );
        response.write(_script);
      case '/waiting':
        if (_svg == null) {
          response.statusCode = HttpStatus.accepted;
          return;
        }
        final seconds =
            (timeLeft.inMicroseconds / Duration.microsecondsPerSecond).ceil();
        response.headers.set('X-Seconds-Left', seconds.clamp(0, 120));
        response.statusCode = HttpStatus.noContent;
      case '/code.svg':
        if (_svg == null || timeLeft <= Duration.zero) {
          response.statusCode = HttpStatus.notFound;
          return;
        }
        response.headers.contentType = ContentType('image', 'svg+xml');
        response.write(_svg);
      default:
        response.statusCode = HttpStatus.notFound;
    }
  }
}

// Use an opaque white background and four clear modules around every edge.
String _render(String invitation) {
  final matrix = QrImage(
    QrCode.fromData(data: invitation, errorCorrectLevel: QrErrorCorrectLevel.M),
  );
  const border = 4;
  final side = matrix.moduleCount + 2 * border;
  final path = StringBuffer();
  for (var row = 0; row < matrix.moduleCount; row++) {
    for (var col = 0; col < matrix.moduleCount; col++) {
      if (matrix.isDark(row, col)) {
        path.write('M${col + border} ${row + border}h1v1h-1z');
      }
    }
  }
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 $side $side" '
      'width="${side * 8}" height="${side * 8}" shape-rendering="crispEdges">'
      '<rect width="100%" height="100%" fill="white"/><path d="$path"/></svg>';
}

const _page = '''<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<title>Send to Phone | Pam Punk Studio</title>
<style>
body { background: #121027; color: #fff; font: 18px system-ui; margin: 4vh auto; padding: 0 1rem; max-width: 28rem; text-align: center }
h1 { color: #dcfc54; margin: 0 } img { max-width: 100%; max-height: 54vh }
button { cursor: pointer; background: #dcfc54; color: #121027; padding: 14px 32px; font: inherit; font-weight: 700; border: none; clip-path: polygon(0 0, calc(100% - 12px) 0, 100% 12px, 100% 100%, 12px 100%, 0 calc(100% - 12px)) }
button:focus-visible { box-shadow: inset 0 0 0 4px #ab8bff }
#remaining { color: #56e6ff; font-variant-numeric: tabular-nums; font-weight: bold }
small { color: #bcbdd7 }
</style></head><body>
<h1>Send to Phone</h1>
<p id="hint">Get your phone ready. You’ll have two minutes to scan the code.</p>
<button id="start">Show QR code</button>
<img hidden alt="Private QR code to receive one clip">
<p id="remaining"></p>
<small>Keep this code private. Anyone who scans it first can receive your clip.</small>
<script src="/wait.js"></script></body></html>''';

const _script = '''
const start = document.querySelector('#start');
const image = document.querySelector('img');
const hint = document.querySelector('#hint');
start.onclick = async () => {
  start.disabled = true;
  try {
    const response = await fetch('/start', {method: 'POST', headers: {'X-Show-QR': '1'}});
    if (response.status !== 204) throw Error();
    start.hidden = true;
    hint.textContent = 'Creating your private code…';
    check();
  } catch {
    document.body.textContent = 'Sender unavailable. Start the sender again on this PC.';
  }
};
async function check() {
  try {
    const response = await fetch('/waiting', {signal: AbortSignal.timeout(2000)});
    if (response.status === 202) return setTimeout(check, 250);
    const left = Number(response.headers.get('X-Seconds-Left'));
    if (response.status === 204 && left > 0) {
      if (image.hidden) {
        image.src = '/code.svg';
        image.hidden = false;
        hint.textContent = 'Scan with your phone’s camera, then tap Receive clip.';
      }
      const clock = Math.floor(left / 60) + ':' + String(left % 60).padStart(2, '0');
      document.querySelector('#remaining').textContent = 'Code expires in ' + clock;
      return setTimeout(check, 500);
    }
  } catch {}
  document.body.textContent = 'Invitation closed. Check the sender for the transfer result.';
}
window.addEventListener('pagehide', () => image.removeAttribute('src'));
window.addEventListener('pageshow', event => { if (event.persisted) location.reload(); });
''';
