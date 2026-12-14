import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../media/timeline_thumbnails.dart';

/// The browser gets a single response before the loopback listener closes.
enum LoginPage {
  approved(
    'Sign-in',
    'approved',
    'You can close this tab and return to Pam Punk Studio.',
  ),
  declined(
    'Sign-in',
    'declined',
    'You can close this tab. Return to Pam Punk Studio to try again.',
  ),
  invalid(
    'Invalid',
    'sign-in request',
    'Close this tab and start a new sign-in from Pam Punk Studio.',
  );

  const LoginPage(this._heading, this._emphasis, this._message);

  final String _heading;
  final String _emphasis;
  final String _message;

  static final _styleHash = base64.encode(
    sha256.convert(utf8.encode(_css)).bytes,
  );

  Future<void> reply(HttpRequest request) async {
    final response = request.response;
    response
      ..persistentConnection = false
      ..statusCode = this == invalid ? HttpStatus.badRequest : HttpStatus.ok;
    response.headers
      ..contentType = ContentType.html
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Referrer-Policy', 'no-referrer')
      ..set(
        'Content-Security-Policy',
        "default-src 'none'; style-src 'sha256-$_styleHash'; "
            "base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
      );
    response.write('''<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>$_heading $_emphasis · TikTok · Pam Punk Studio</title>
  <style>$_css</style>
</head>
<body class="$name">
  <main>
    <header><b>Pam Punk</b> Studio <span>TikTok</span></header>
    <div class="timeline" aria-hidden="true">
      <div class="times"><span>00:00</span><span>00:15</span><span>00:30</span></div>
      <div class="track">
        <div class="frames">${'<i></i>' * timelineThumbnailCount}</div>
        <div class="trim"></div>
        <div class="playhead"></div>
      </div>
    </div>
    <h1>$_heading <em>$_emphasis</em></h1>
    <p>$_message</p>
  </main>
</body>
</html>''');
    await response.close();
  }
}

final _frameOffsets = List.generate(
  timelineThumbnailCount,
  (i) => '.frames i:nth-child(${i + 1}) { --n: $i }',
).join('\n');

final _css =
    '''
:root { color-scheme: dark; --violet: #a58aff; --cyan: #56e6ff }
body {
  --accent: #ffb69f;
  margin: 0;
  min-height: 100vh;
  display: grid;
  place-items: center;
  text-align: center;
  font-family: "Segoe UI", system-ui, sans-serif;
  color: #f7f4ff;
  background: radial-gradient(ellipse 65% 55% at 50% 45%, #251c50, transparent),
              #0b0b19;
}
.approved { --accent: #d6fa58 }
main { width: 100%; padding: 2.5rem 0 }
header {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: .65em;
  color: #bcbdd7;
  font: bold clamp(.62rem, 3vw, .8rem) Arial, sans-serif;
  text-transform: uppercase;
  letter-spacing: .14em;
}
header b {
  position: relative;
  border-inline: 2px solid var(--violet);
  padding: 0 .26em .08em;
  color: #f7f4ff;
  font: italic 900 1.7em/1 Arial, sans-serif;
  letter-spacing: -.04em;
}
header b::before {
  content: "";
  position: absolute;
  inset: 0;
  background: linear-gradient(90deg, var(--violet) 4px, transparent 4px calc(100% - 4px), var(--violet) 0);
  mask: linear-gradient(black 2px, transparent 2px calc(100% - 2px), black 0);
}
header b::after {
  content: "";
  position: absolute;
  inset: 100% 3px auto;
  height: 5px;
  background: var(--cyan);
  clip-path: polygon(0 0, 100% 0, 100% 20%, 54% 20%, 50% 100%, 46% 20%, 0 20%);
}
header span {
  margin-left: .5em;
  padding-left: 1em;
  border-left: 1px solid #565275;
  color: #f7f4ff;
  font: 800 1.55em/1 system-ui, sans-serif;
  text-transform: none;
  letter-spacing: -.04em;
}
/* Match the editor's ClipTimeline without loading any clip data. */
.timeline {
  box-sizing: border-box;
  width: min(92%, 844px);
  margin: clamp(3rem, 8vh, 6rem) auto clamp(2.5rem, 6vh, 4rem);
  padding: 16px clamp(12px, 3vw, 21px) 20px;
  background: #181a35;
  border: 1px solid #353759;
  border-radius: 8px;
  box-shadow: 0 8px 20px #0004;
}
.times {
  display: flex;
  justify-content: space-between;
  color: #b2b4d4;
  font-size: 12px;
  font-variant-numeric: tabular-nums;
}
.track { position: relative; height: 51px; margin-top: 14px; --cut: 23% }
.track::before {
  content: "";
  position: absolute;
  inset: -8px 0 auto;
  height: 7px;
  color: #b2b4d48c;
  background: linear-gradient(90deg, currentColor 1px, transparent 1px) left bottom / 80px 7px repeat-x,
              linear-gradient(90deg, currentColor 1px, transparent 1px) left bottom / 20px 4px repeat-x;
}
.frames {
  display: flex;
  height: 100%;
  overflow: hidden;
  border-radius: 6px;
}
.frames i {
  position: relative;
  flex: 1;
  overflow: hidden;
  border-right: 1px solid #0004;
  background:
    radial-gradient(circle at calc(72% - var(--n) * 6%) calc(52% - var(--n) * 4%),
      #fff5cd 7%, #ffb68799 8%, transparent 34%),
    linear-gradient(#4742ae, #bb82e3 35%, #ffa77e 65%);
}
$_frameOffsets
.frames i::before, .frames i::after {
  content: "";
  position: absolute;
  inset: 0 -150% 0 0;
  transform: translateX(calc(var(--n) * -5%));
  background: linear-gradient(#392880, #a364a6);
  clip-path: polygon(0 34%, 12% 63%, 19% 49%, 26% 68%, 43% 38%, 53% 60%,
    62% 52%, 69% 63%, 83% 34%, 94% 58%, 100% 50%, 100% 100%, 0 100%);
}
.frames i::after {
  transform: translateX(calc(var(--n) * -8%));
  background: linear-gradient(#392880, #161638);
  clip-path: polygon(0 62%, 6% 72%, 15% 45%, 23% 62%, 34% 77%, 47% 55%,
    56% 74%, 64% 83%, 72% 65%, 79% 70%, 88% 53%, 100% 79%, 100% 100%, 0 100%);
}
.frames::after {
  content: "";
  position: absolute;
  inset: 0;
  border: 1px solid #353759;
  border-radius: inherit;
  background: linear-gradient(90deg, #0009 var(--cut), transparent var(--cut) calc(100% - var(--cut)), #0009 0);
}
.trim {
  position: absolute;
  inset: 0 var(--cut);
  border-block: 3px solid var(--cyan);
}
.trim::before, .trim::after {
  content: "";
  position: absolute;
  inset-block: -3px;
  width: 14px;
  border-radius: 4px;
  box-shadow: inset 0 0 0 1px #0004;
  background: linear-gradient(90deg, #101126 1px, transparent 1px 3px, #101126 3px)
              center / 4px 15px no-repeat var(--cyan);
}
.trim::before { left: -7px }
.trim::after { right: -7px }
.playhead {
  position: absolute;
  inset: -7px auto 0 55%;
  width: 1px;
  background: #f5f4ff;
  box-shadow: 0 0 0 1px #0009;
}
.playhead::before {
  content: "";
  position: absolute;
  top: -5px;
  left: -4px;
  width: 7px;
  height: 5px;
  background: #f7f4ff;
  border: 1px solid #12132c;
  border-radius: 2px;
}
@media (prefers-reduced-motion: no-preference) {
  .playhead { animation: seek .65s ease-out }
  @keyframes seek { from { left: var(--cut) } }
}
h1 {
  margin: 0 1rem;
  font-size: clamp(2.25rem, 7.6vw, 4.75rem);
  line-height: 1.08;
  letter-spacing: -.04em;
  text-wrap: balance;
}
em { display: inline-block; color: var(--accent) }
p {
  margin: 1.25rem auto 0;
  width: min(88%, 46ch);
  color: #bcbdd7;
  font-size: clamp(1rem, 2vw, 1.2rem);
  line-height: 1.6;
  text-wrap: balance;
}
''';
