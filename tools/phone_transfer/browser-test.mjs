import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { createHash } from 'node:crypto';
import { on, once } from 'node:events';
import { mkdtemp, open, readFile, rmdir, unlink } from 'node:fs/promises';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { createInterface } from 'node:readline';
import { basename, resolve } from 'node:path';
import { setTimeout as delay } from 'node:timers/promises';
import { chromium } from 'playwright-core';

const windowSize = 1024 * 1024;
const exportName = 'Café #3 100% - 1250-6800 (2).mp4';
const safeName = 'Pam-Punk-Clip.mp4';
const digest = bytes => createHash('sha256').update(bytes).digest('hex');
const mobile = { isMobile: true, hasTouch: true, viewport: { width: 375, height: 740 } };
const socketURL = origin => origin.replace(/^http/, 'ws') + '/v1/transfers/connect';
const studioDemo = fileURLToPath(new URL('../../docs/images/studio-demo.mp4', import.meta.url));
let stage = 'command-line arguments';

async function runLocal(binary, test) {
  stage = 'local signaling startup';
  const reservation = createServer().listen(0, '127.0.0.1');
  await once(reservation, 'listening');
  const address = '127.0.0.1:' + reservation.address().port;
  const origin = 'http://' + address;
  reservation.close();
  await once(reservation, 'close');

  // Start an isolated instance without inheriting any deployment secrets or ICE settings.
  const server = spawn(resolve(binary), ['-listen', address, '-origin', origin], {
    windowsHide: true,
    env: { SystemRoot: process.env.SystemRoot },
    stdio: 'ignore',
  });
  await once(server, 'spawn');
  const stop = () => server.kill();
  process.once('exit', stop);
  try {
    for (let attempt = 0; ; attempt++) {
      assert(server.exitCode === null && attempt < 100, 'Signaling did not start');
      const page = await fetch(origin + '/receive/', { signal: AbortSignal.timeout(2000) }).catch(() => null);
      if (page) {
        assert.equal(page.status, 200);
        await page.body.cancel();
        break;
      }
      await delay(50);
    }
    await runBrowser(origin, (browser, url) => test(browser, url, server));
  } finally {
    stop();
    process.off('exit', stop);
  }
}

async function runBrowser(origin, test) {
  stage = 'Chrome launch';
  const executablePath = process.env.CHROME_EXECUTABLE;
  const browser = await chromium.launch(executablePath ? { executablePath } : { channel: 'chrome' });
  let timer;
  try {
    await Promise.race([
      test(browser, origin),
      new Promise((_, reject) => {
        timer = setTimeout(() => reject(new Error('Browser tests timed out')), 120000);
      }),
    ]);
  } finally {
    clearTimeout(timer);
    await browser.close();
  }
}

async function openPage(page, origin, ticket) {
  stage = 'receiver navigation and content policy';
  const url = origin + '/receive/';
  const response = await page.goto(ticket ? url + '#' + ticket : url);
  assert.equal(response.status(), 200);
  assert.equal(response.url(), url);
  assert(!response.request().redirectedFrom());
  const policy = await response.headerValue('content-security-policy');
  const directives = policy.split(';').map(value => value.trim());
  for (const rule of [
    "default-src 'none'", "script-src 'self'", "style-src 'self'", "frame-ancestors 'none'",
    'media-src blob:', 'connect-src ' + socketURL(origin),
  ]) {
    assert(directives.includes(rule));
  }
}

// Runs in the sender's browser context. The phone uses the unmodified embedded page.
async function answer(offer) {
  const pc = new RTCPeerConnection({ iceServers: offer.iceServers });
  const channel = pc.createDataChannel('transfer', { negotiated: true, id: 0 });
  window.sender = { pc, channel, replies: [] };
  channel.onmessage = event => window.sender.replies.push(JSON.parse(event.data));
  await pc.setRemoteDescription({ type: 'offer', sdp: offer.sdp });
  await pc.setLocalDescription(await pc.createAnswer());
  if (pc.iceGatheringState !== 'complete') {
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error('Sender ICE gathering timed out')), 10000);
      pc.onicegatheringstatechange = () => {
        if (pc.iceGatheringState !== 'complete') return;
        clearTimeout(timer);
        resolve();
      };
    });
  }
  return pc.localDescription.sdp;
}

async function screenshot(page, name) {
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth),
    'Horizontal overflow on ' + name);
  if (process.env.PHONE_SHOTS === '1') {
    await page.screenshot({ path: 'screenshots/' + name + '.png', fullPage: true });
  }
}

async function pair(origin, sender, phone, repeatScan) {
  // Studio has no browser Origin. Use Node for its signaling socket only.
  stage = 'sender WebSocket connection';
  const socket = new WebSocket(socketURL(origin));
  const signal = AbortSignal.timeout(30000);
  const messages = on(socket, 'message', { close: ['close'], signal });
  async function read(type) {
    const { value } = await messages.next();
    assert(value, 'Signaling closed before ' + type);
    const message = JSON.parse(value[0].data);
    assert.equal(message.type, type, 'Expected ' + type + ', got ' + (message.code || message.type));
    return message;
  }

  try {
    await once(socket, 'open', { signal });
    stage = 'invitation creation';
    socket.send(JSON.stringify({ type: 'create', version: 1 }));
    const { ticket, expiresIn } = await read('created');
    assert.equal(expiresIn, 120);
    const connections = [];
    phone.on('websocket', ws => connections.push(ws.url()));
    await openPage(phone, origin, ticket);
    stage = 'receiver invitation';
    await phone.locator('#receive').waitFor();
    assert(!new URL(phone.url()).hash, 'The ticket stayed in browser history');
    assert.equal(connections.length, 0, 'Pairing started before the tap');
    if (repeatScan) await screenshot(phone, 'ready');
    stage = 'offer signaling';
    await phone.tap('#receive');
    const offer = await read('offer');
    assert.deepEqual(connections, [socketURL(origin)]);
    if (repeatScan) {
      // A second tap during negotiation must not disrupt the original recipient.
      const duplicate = await phone.context().newPage();
      await openPage(duplicate, origin, ticket);
      stage = 'duplicate scan';
      await duplicate.tap('#receive');
      await duplicate.getByRole('heading', { name: 'Scan a new QR code' }).waitFor();
      assert(await duplicate.locator('#download').isHidden());
      await duplicate.close();
    }
    stage = 'answer signaling';
    const sdp = await sender.evaluate(answer, offer);
    socket.send(JSON.stringify({ type: 'answer', sdp }));
    await read('paired');
    stage = 'signaling closure and WebRTC connection';
    assert((await messages.next()).done, 'Signaling must close before the file starts');
    await sender.waitForFunction(() => window.sender.channel.readyState === 'open');
  } finally {
    socket.close();
    await messages.return();
  }
}

async function send(sender, message) {
  await sender.evaluate(frame => {
    window.sender.channel.send(frame.text ?? Uint8Array.from(atob(frame.binary), c => c.charCodeAt(0)));
  }, message);
}

async function reply(sender) {
  await sender.waitForFunction(() => window.sender.replies.length ||
    window.sender.channel.readyState === 'closed');
  const message = await sender.evaluate(() => window.sender.replies.shift());
  assert(message, 'Channel closed before receipt');
  return message;
}

async function checkDownload(phone, expectedDigest, expectedName) {
  stage = 'download verification';
  const help = phone.locator('#help');
  if (await help.evaluate(details => details.open)) await help.locator('summary').tap();
  const [download] = await Promise.all([phone.waitForEvent('download'), phone.tap('#download')]);
  assert.equal(download.suggestedFilename(), expectedName);
  assert(await help.evaluate(details => details.open));
  assert((await phone.locator('#detail').textContent()).includes(expectedName));
  assert.match(await help.innerText(), /Save Video/);
  const hasher = createHash('sha256');
  for await (const block of await download.createReadStream()) hasher.update(block);
  assert.equal(hasher.digest('hex'), expectedDigest);
}

// Exercise the real desktop button only against the isolated local server.
async function testQrPage(browser, executable, args) {
  stage = 'local QR display';
  const desktop = await browser.newPage();
  const sender = spawn(resolve(executable), args,
    { windowsHide: true, stdio: ['ignore', 'ignore', 'pipe'] });
  const lines = createInterface({ input: sender.stderr })[Symbol.asyncIterator]();
  const stop = () => sender.kill();
  process.once('exit', stop);
  try {
    await once(sender, 'spawn');
    const address = /^Open (http:\/\/127\.0\.0\.1:\d+\/) /.exec((await lines.next()).value);
    assert(address);
    await desktop.goto(address[1]);
    assert(await desktop.locator('img').isHidden());
    const button = desktop.getByRole('button', { name: 'Show QR code' });
    await button.click();
    await desktop.waitForFunction(() => document.querySelector('img').naturalWidth > 0);
    assert(await desktop.locator('img').isVisible());
    assert(await button.isHidden());
    assert.match(await desktop.locator('#remaining').innerText(), /Code expires in [012]:[0-5]\d/);
    console.log('Local QR display and countdown verified');
  } finally {
    stop();
    process.off('exit', stop);
    await desktop.close();
  }
}

async function receiveClip(phone, origin, url, waitForReceipt, receiverStats = false) {
  const ticket = new URL(url).hash.slice(1);
  assert.match(ticket, receiverStats ? /^[a-zA-Z0-9_-]{43}\.stats$/ : /^[a-zA-Z0-9_-]{43}$/);
  assert.equal(url, origin + '/receive/#' + ticket);
  const connections = [];
  let signalingClosed = false;
  phone.on('websocket', ws => {
    connections.push(ws);
    ws.on('close', () => { signalingClosed = true; });
  });
  await openPage(phone, origin, ticket);
  assert.equal(new URL(phone.url()).hash, '');
  assert.equal(connections.length, 0);
  stage = 'receiver diagnostic disclosure';
  assert.equal(/diagnostic/i.test(await phone.locator('#detail').innerText()), receiverStats);
  stage = 'connection and receipt';
  await phone.tap('#receive');
  const { sha256, fileName } = await waitForReceipt();
  assert.deepEqual(connections.map(ws => ws.url()), [socketURL(origin)]);
  if (receiverStats && !signalingClosed) await connections[0].waitForEvent('close', { timeout: 5000 });
  assert(signalingClosed);
  stage = 'receiver preview';
  await phone.locator('#download').waitFor();
  await phone.waitForFunction(() => {
    const video = document.querySelector('#preview');
    return video.hidden || video.readyState >= 1;
  });
  const preview = await phone.locator('#preview').isVisible();
  await checkDownload(phone, sha256, fileName);
  return preview;
}

// The Studio session test owns the sender. Read the invitation over a private
// pipe, then wait for the verified receipt and sender cleanup before downloading.
async function testStudio(browser, origin) {
  assert(!process.stdin.isTTY);
  const input = createInterface({ input: process.stdin });
  const lines = input[Symbol.asyncIterator]();
  const phone = await browser.newPage(mobile);
  try {
    stage = 'Studio invitation';
    const invitation = await lines.next();
    await receiveClip(phone, origin, invitation.value, async () => {
      const receipt = JSON.parse((await lines.next()).value);
      assert.match(receipt.sha256, /^[0-9a-f]{64}$/);
      assert.equal(typeof receipt.fileName, 'string');
      return receipt;
    });
  } finally {
    input.close();
    await phone.close();
  }
}

// Test context only. Capture the selected pair while bytes are arriving, before
// the receiver sends its receipt and releases the peer. Never export raw stats.
function forceReceiverRelay(tcpOnly) {
  window.RTCPeerConnection = class extends RTCPeerConnection {
    constructor(config) {
      if (tcpOnly) {
        // TURN over TLS has a different relayProtocol. Require plain TURN/TCP.
        const iceServers = config.iceServers.flatMap(server => {
          const urls = [server.urls].flat().filter(url => /^turn:[^?]+\?transport=tcp$/i.test(url));
          return urls.length ? [{ ...server, urls }] : [];
        });
        config = { ...config, iceServers };
      }
      super({ ...config, iceTransportPolicy: 'relay' });
    }

    createDataChannel(...args) {
      const channel = super.createDataChannel(...args);
      const inspect = ({ data }) => {
        if (!(data instanceof ArrayBuffer)) return;
        channel.removeEventListener('message', inspect);
        window.transferRoute = this.getStats().then(stats => {
          const transport = [...stats.values()].find(s => s.type === 'transport' && s.selectedCandidatePairId);
          const pair = stats.get(transport?.selectedCandidatePairId);
          const local = stats.get(pair?.localCandidateId);
          if (transport?.dtlsState !== 'connected' || pair?.state !== 'succeeded' ||
              !(pair.bytesReceived > 0) || local?.candidateType !== 'relay') return null;
          return ['udp', 'tcp', 'tls', 'dtls'].includes(local.relayProtocol) ? local.relayProtocol : 'unknown';
        }).catch(() => null);
      };
      channel.addEventListener('message', inspect);
      return channel;
    }
  };
}

const phoneCounters = new Set([
  'ms', 'phase', 'available', 'ice', 'dtls', 'sctp', 'channel', 'local', 'remote', 'protocol',
  'switches', 'selected', 'pairIn', 'pairOut', 'packetsIn', 'packetsOut', 'checksIn', 'checksOut',
  'repliesIn', 'repliesOut', 'transportIn', 'transportOut', 'messagesIn', 'messagesOut', 'dataIn',
  'dataOut', 'ready', 'clipBytes', 'buffered', 'rttMs', 'retransmits', 'unacked', 'cwnd', 'rwnd', 'visibility',
]);

function validPhoneSample(sample) {
  return sample && typeof sample === 'object' && !Array.isArray(sample) && Object.keys(sample).length > 0 &&
    Object.entries(sample).every(([key, n]) =>
      phoneCounters.has(key) && Number.isInteger(n) && n >= 0 && n <= 0x7fffffff);
}

// Only the parent reads this pipe. Do not log invitations or browser exceptions.
async function testSender(browser, origin, kind, executable, { clip = studioDemo, localServer, routeMode } = {}) {
  const dart = kind === '--dart';
  const name = dart ? 'Dart' : 'Pion';
  const args = dart
    ? ['--origin', origin, '--send-file', resolve(clip), '--timeout', '75']
    : ['-origin', origin, '-send-file', resolve(clip), '-timeout', '75s'];
  if (origin.startsWith('http://127.0.0.1:')) await testQrPage(browser, executable, args);
  stage = name + ' sender launch';
  const bytes = await readFile(clip);
  assert(bytes.length > 0 && bytes.length <= 48 * windowSize);
  const phone = await browser.newPage(mobile);
  const receiverStats = routeMode === '--receiver-stats';
  const direct = routeMode === '--direct-only' || receiverStats;
  if (direct) {
    args.push('--direct-only', '--sctp-diagnostics');
    if (receiverStats) args.push('--receiver-stats');
  } else if (routeMode) {
    args.push('--relay-only');
    if (routeMode !== '--sender-relay') {
      await phone.addInitScript(forceReceiverRelay, routeMode === '--relay-tcp');
    }
  }
  let serverStopped = false;
  if (receiverStats) {
    // Give getStats time to observe an open channel even on fast loopback transfers.
    await phone.addInitScript(() => {
      const send = RTCDataChannel.prototype.send;
      RTCDataChannel.prototype.send = function (data) {
        if (typeof data === 'string' && JSON.parse(data).type === 'ready') {
          setTimeout(() => send.call(this, data), 1300);
          return;
        }
        return send.call(this, data);
      };
    });
  } else if (dart && localServer) {
    // Hold the receiver's ready response until the isolated signaling process
    // has exited. The file must arrive with no HTTP or WebSocket service left.
    await phone.exposeFunction('stopLocalSignaling', async () => {
      const exited = once(localServer, 'exit');
      assert(localServer.kill());
      await exited;
      serverStopped = true;
    });
    await phone.addInitScript(() => {
      const send = RTCDataChannel.prototype.send;
      RTCDataChannel.prototype.send = function (data) {
        if (typeof data === 'string' && JSON.parse(data).type === 'ready') {
          window.stopLocalSignaling().then(() => send.call(this, data));
          return;
        }
        return send.call(this, data);
      };
    });
  }
  const sender = spawn(resolve(executable), [...args, dart ? '--invitation-json' : '-invitation-json'],
    { windowsHide: true, stdio: ['ignore', 'pipe', dart ? 'pipe' : 'ignore'] });
  let lastStatus = 'starting';
  let senderType;
  let receiverType;
  const transfers = [];
  let samples = 0, invalidStats = false, observedTraffic = false;
  if (dart) {
    // Keep tickets, addresses, paths and raw exceptions out of the test log.
    createInterface({ input: sender.stderr }).on('line', line => {
      if (/^(Signaling closed\. Data channel ready in \d+ ms|Verified receipt in \d+ ms|Peak sender RSS: \d+ bytes)\.$/.test(line)) {
        console.log(line);
      }
      if (line === 'Invitation claimed. Connecting.') lastStatus = 'connecting';
      const route = /^ICE: (?:udp|tcp), sender (host|srflx|prflx|relay), receiver (host|srflx|prflx|relay)\.$/.exec(line);
      if (route) [, senderType, receiverType] = route;
      if (line.startsWith('[PHONE] ')) {
        samples++;
        try {
          const sample = JSON.parse(line.slice('[PHONE] '.length));
          if (!validPhoneSample(sample)) invalidStats = true;
          else if (sample.available === 1 && sample.selected > 0 &&
              (sample.pairIn > 0 || sample.transportIn > 0) &&
              (sample.channel > 0 || sample.messagesIn > 0)) observedTraffic = true;
        } catch {
          invalidStats = true;
        }
      }
      if (direct && line.startsWith('[SCTP] ')) {
        try {
          const { event } = JSON.parse(line.slice('[SCTP] '.length));
          if (['begin', 'ready', 'received'].includes(event)) transfers.push(event);
        } catch {
          transfers.push('invalid');
        }
      }
      if (line.startsWith('Signaling closed.')) lastStatus = 'channel open';
      if (/^Phone acknowledged \d+ of \d+ bytes\.$/.test(line)) lastStatus = line;
      if (['Connection timed out.', 'Signaling connection closed.', 'Could not connect to the phone.',
        'Relay-only mode requires TURN from signaling.', 'No sender relay was selected.',
        'Cancelled.', 'Invitation expired.', 'Pairing timed out.', 'Sender timed out.',
        'The transfer timed out.', 'Connection to the phone lost.', 'The phone rejected the transfer.',
        'Could not confirm receipt. Check the phone before retrying.'].includes(line)) {
        console.log('Dart: ' + line);
      }
    });
  }
  const lines = createInterface({ input: sender.stdout })[Symbol.asyncIterator]();
  const stop = () => sender.kill();
  process.once('exit', stop);
  try {
    await once(sender, 'spawn');
    const exited = once(sender, 'close');
    stage = name + ' invitation';
    const invite = JSON.parse((await lines.next()).value);
    assert.equal(invite.type, 'invitation');
    assert.equal(invite.expiresIn, 120);
    const preview = await receiveClip(phone, origin, invite.url, async () => {
      const next = await lines.next();
      if (next.done) {
        const result = await exited;
        stage = name + ' exited before receipt (' + result[0] + ', ' + lastStatus + ')';
        throw new Error();
      }
      const receipt = JSON.parse(next.value);
      if (dart && localServer) assert.equal(serverStopped, !receiverStats);
      assert.equal(receipt.bytes, bytes.length);
      assert.equal(receipt.chunks, Math.ceil(bytes.length / (16 * 1024)));
      assert.equal(receipt.sha256, digest(bytes));
      assert.equal((await exited)[0], 0);
      return { sha256: receipt.sha256, fileName: basename(clip) };
    }, receiverStats);
    stage = 'receiver getStats samples';
    assert(!invalidStats && samples <= 48);
    assert.equal(samples > 0, receiverStats);
    if (receiverStats) {
      assert(observedTraffic);
      console.log('Chrome getStats verified, samples=' + samples);
    }
    if (direct) {
      stage = 'Dart selected direct ICE pair';
      assert(senderType && receiverType && senderType !== 'relay' && receiverType !== 'relay');
      stage = 'Dart SCTP diagnostics';
      assert.deepEqual(transfers, ['begin', 'ready', 'received']);
      console.log('Dart ICE: sender ' + senderType + ', receiver ' + receiverType + ', SCTP events verified');
    } else if (routeMode) {
      stage = 'Dart selected TURN relay';
      assert(senderType === 'relay' && receiverType);
      if (routeMode === '--sender-relay') {
        console.log('Dart ICE: sender relay, receiver ' + receiverType);
      } else {
        stage = 'Chrome selected TURN relay';
        assert(['relay', 'prflx'].includes(receiverType));
        const protocol = await phone.evaluate(() => window.transferRoute);
        assert(['udp', 'tcp', 'tls', 'dtls', 'unknown'].includes(protocol));
        if (routeMode === '--relay-tcp') {
          stage = 'Chrome selected TURN over TCP';
          assert.equal(protocol, 'tcp');
        }
        console.log('ICE: sender relay, receiver relay, Chrome TURN transport=' + protocol);
      }
    }
    console.log(name + ' receipt and download verified, bytes=' + bytes.length + ', preview=' + preview);
  } finally {
    stop();
    process.off('exit', stop);
    await phone.close();
  }
}

async function transfer(sender, phone, bytes, fault, lan, fileName) {
  const chunkSize = 16 * 1024;
  const size = fault === 'size' ? 48 * windowSize + 1 : bytes.length;
  const control = message => send(sender, { text: JSON.stringify(message) });
  await control({ type: 'begin', version: 1, mime: 'video/mp4', bytes: size, chunkSize, fileName });
  if (fault === 'size') return;
  assert.deepEqual(await reply(sender), { type: 'ready' });
  if (lan) {
    const tip = phone.getByText('Nearby devices');
    stage = 'Nearby devices tip during transfer';
    assert.equal(await tip.isVisible(), Boolean(lan.show));
    if (lan.show && !lan.switchToDirect && !fault) await screenshot(phone, 'android-lan-receiving');
    if (lan.switchToDirect) {
      stage = 'Nearby devices tip after a switch to direct ICE';
      await phone.evaluate(() => window.useDirectRoute());
      assert(await tip.isHidden());
    }
  }
  if (fault === 'cancelled') {
    await phone.tap('#cancel');
    return;
  }
  for (let offset = 0; offset < size; offset += chunkSize) {
    const end = Math.min(offset + chunkSize, size);
    await send(sender, { binary: bytes.subarray(offset, end).toString('base64') });
    if (end % windowSize === 0 || end === size) {
      assert.deepEqual(await reply(sender), { type: 'progress', bytes: end });
      if (end < size) await screenshot(phone, 'receiving');
    }
  }
  const sha256 = digest(bytes);
  await control({ type: 'end', bytes: size, sha256: fault ? '0'.repeat(64) : sha256 });
  if (!fault) assert.deepEqual(await reply(sender), { type: 'received', bytes: size, sha256 });
}

// Local tests exercise dismissal without invoking the operating system's share sheet.
function stubShareSheet() {
  window.shareAttempts = [];
  Object.defineProperties(navigator, {
    canShare: { value: data => data.files?.length === 1 && data.files[0] instanceof File },
    share: { value: async data => {
      const [file] = data.files;
      const active = navigator.userActivation.isActive;
      const hash = await crypto.subtle.digest('SHA-256', await file.arrayBuffer());
      const sha256 = Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, '0')).join('');
      window.shareAttempts.push({
        active, keys: Object.keys(data), count: data.files.length, name: file.name, mime: file.type, sha256,
      });
      if (window.shareAttempts.length === 1) throw new DOMException('Dismissed', 'AbortError');
    } },
  });
}

async function checkShareRetry(phone, bytes, expectedName) {
  stage = 'share dismissal and retry after download';
  const sockets = [];
  phone.on('websocket', ws => sockets.push(ws.url()));
  const share = phone.getByRole('button', { name: 'Share', exact: true });
  await share.tap();
  await phone.getByText('Sharing dismissed. Your clip is still here.', { exact: true }).waitFor();
  await share.tap();
  await phone.waitForFunction(() => window.shareAttempts.length === 2 && !document.querySelector('#share').disabled);
  const expected = {
    active: true, keys: ['files'], count: 1, name: expectedName, mime: 'video/mp4', sha256: digest(bytes),
  };
  assert.deepEqual(await phone.evaluate(() => window.shareAttempts), [expected, expected]);
  assert.equal(await phone.locator('#notice').textContent(), '');
  assert.equal(sockets.length, 0);
}

// Keep the real signaling exchange and data channel. Supply test addresses
// only when reading descriptions on the receiver after applying the answer.
function simulateLan({ host = '192.168.4.7', external = '203.0.113.8', realPair, switchToDirect }) {
  const description = (address, mapped) => ({
    sdp: 'a=candidate:1 1 UDP 2122260223 ' + address + ' 50000 typ host\r\n' +
      'a=candidate:2 1 udp 1677734911 ' + mapped + ' 50001 typ srflx raddr ' + address + ' rport 50000\r\n',
  });
  window.RTCPeerConnection = class extends RTCPeerConnection {
    get localDescription() {
      return super.remoteDescription ? description(host, external) : super.localDescription;
    }
    get remoteDescription() {
      return super.remoteDescription ? description('192.168.4.20', '203.0.113.8') : null;
    }
  };
  // Local signaling has no TURN service. Emulate a relay only for those cases.
  if (!realPair) {
    const original = RTCIceTransport.prototype.getSelectedCandidatePair;
    RTCIceTransport.prototype.getSelectedCandidatePair = function () {
      if (switchToDirect) {
        window.useDirectRoute = () => {
          RTCIceTransport.prototype.getSelectedCandidatePair = original;
          this.dispatchEvent(new Event('selectedcandidatepairchange'));
        };
      }
      return { local: { type: 'relay' }, remote: { type: 'relay' } };
    };
  }
}

async function runCase(browser, origin, {
  name, bytes, trace, fault, shareRetry, lan, fileName = exportName, expectedName = fileName,
}) {
  const sender = await browser.newPage();
  const phoneContext = await browser.newContext(lan
    ? { ...mobile, userAgent: lan.userAgent ?? 'Android Chrome/158' } : mobile);
  const phone = await phoneContext.newPage();
  if (lan?.forceRelay) await phone.addInitScript(forceReceiverRelay, false);
  if (lan) await phone.addInitScript(simulateLan, lan);
  if (shareRetry) await phone.addInitScript(stubShareSheet);
  const errors = [];
  phone.on('pageerror', error => errors.push(error.name));
  await pair(origin, sender, phone, Boolean(trace));
  if (lan) assert(await phone.getByText('Nearby devices').isHidden());
  stage = 'file transfer';
  if (trace) {
    for (const frame of trace) {
      if (frame.from === 'sender') await send(sender, frame);
      else assert.deepEqual(await reply(sender), JSON.parse(frame.text));
    }
  } else {
    await transfer(sender, phone, bytes, fault, lan, fileName);
  }
  if (fault) {
    const type = fault === 'cancelled' ? 'cancel' : 'error';
    assert.deepEqual(await reply(sender), { type, code: fault });
    assert(await phone.locator('#download').isHidden());
    assert(await phone.locator('#share').isHidden());
    assert(await phone.getByText('Nearby devices').isHidden());
  } else {
    // The browser must keep the file available after the sender has gone away.
    stage = 'preview and download availability';
    await sender.close();
    await phone.locator('#download').waitFor();
    if (lan) {
      stage = 'Nearby devices tip after ' + name;
      assert.equal(await phone.getByText('Nearby devices').isVisible(), Boolean(lan.show && !lan.switchToDirect));
      if (lan.forceRelay) {
        stage = 'Confirmed TURN route for the Android tip';
        const protocol = await phone.evaluate(() => window.transferRoute);
        assert(protocol);
        console.log('Confirmed Chrome TURN transport=' + protocol);
      }
      if (lan.show && !lan.switchToDirect) await screenshot(phone, name + '-received');
    }
    await phone.waitForFunction(() => {
      const preview = document.querySelector('#preview');
      return preview.hidden || preview.readyState >= 1;
    });
    if (trace) assert(await phone.locator('#preview').isHidden());
    const preview = await phone.locator('#preview').isVisible();
    console.log(preview ? 'Preview available' : 'Download without preview');
    await checkDownload(phone, digest(bytes), expectedName);
    if (shareRetry) await checkShareRetry(phone, bytes, expectedName);
  }
  stage = 'receiver layout and page errors';
  await screenshot(phone, name);
  assert.deepEqual(errors, []);
  if (!sender.isClosed()) await sender.close();
  await phoneContext.close();
  console.log('Passed ' + name);
}

async function runCases(browser, origin) {
  const missing = await browser.newPage(mobile);
  let connected = false;
  missing.on('websocket', () => connected = true);
  await openPage(missing, origin);
  stage = 'missing ticket';
  assert.equal(connected, false);
  assert(await missing.locator('#receive').isHidden());
  await screenshot(missing, 'missing-ticket');
  await missing.close();

  stage = 'test fixture loading';
  const path = new URL('../../packages/pam_punk_webrtc/test/fixtures/pion/transfer.json', import.meta.url);
  const trace = JSON.parse(await readFile(path, 'utf8'));
  const bytes = Buffer.concat(trace.filter(frame => frame.binary).map(frame => Buffer.from(frame.binary, 'base64')));
  const demo = await readFile(studioDemo);
  const synthetic = Buffer.alloc(windowSize + 37);
  for (let i = 0; i < synthetic.length; i++) synthetic[i] = i % 251;
  for (const scenario of [
    { name: 'pion-fixture', bytes, trace },
    { name: 'studio-demo', bytes: demo, shareRetry: origin.startsWith('http://127.0.0.1:') },
    { name: 'multi-window', bytes: synthetic, fileName: '../private.mp4', expectedName: safeName },
    { name: 'oversized', fault: 'size', bytes },
    { name: 'bad-hash', fault: 'integrity', bytes },
    { name: 'cancelled', fault: 'cancelled', bytes },
  ]) {
    console.log('Running ' + scenario.name);
    await runCase(browser, origin, scenario);
  }
  if (origin.startsWith('http://127.0.0.1:')) {
    for (const fileName of ['C:\\private\\clip.mp4', 'clip.mp4.exe', 'clip\u202Etxt.mp4', 123]) {
      await runCase(browser, origin, { name: 'invalid-filename', bytes, fileName, expectedName: safeName });
    }
    for (const [name, lan] of Object.entries({
      'android-lan-relay': { show: true },
      'android-lan-direct': { realPair: true },
      'iphone-lan-relay': { userAgent: 'iPhone Safari' },
      'android-hidden-host': { host: 'phone.local' },
      'android-different-subnet': { host: '192.168.41.7' },
      'android-different-public-address': { external: '203.0.113.9' },
      'android-switch-to-direct': { show: true, switchToDirect: true },
      'android-cancel-relay': { show: true, fault: 'cancelled' },
    })) {
      await runCase(browser, origin, { name, lan, bytes: demo, fault: lan.fault });
    }
  }
}

// A top-level free box preserves the demo's playable tracks at each exact size.
// Reserve a fresh directory so cleanup only touches the generated test input.
async function runSizes(binary, executable) {
  const demo = await readFile(studioDemo);
  const dir = await mkdtemp(resolve(tmpdir(), 'studio-phone-'));
  const path = resolve(dir, 'test.mp4');
  try {
    for (const mib of [1, 20, 48]) {
      const size = mib * windowSize;
      const box = Buffer.alloc(8);
      box.writeUInt32BE(size - demo.length);
      box.write('free', 4);
      const file = await open(path, 'wx');
      try {
        await file.writeFile(Buffer.concat([demo, box]));
        await file.truncate(size);
      } finally {
        await file.close();
      }
      try {
        console.log('Testing ' + mib + ' MiB locally');
        await runLocal(binary, (browser, origin, server) =>
          testSender(browser, origin, '--dart', executable, { clip: path, localServer: server }));
      } finally {
        await unlink(path);
      }
    }
  } finally {
    await rmdir(dir);
  }
}

try {
  const args = process.argv.slice(2);
  let test = runCases;
  let sizeProbe;
  const routeModes = args.filter(arg => ['--direct-only', '--relay-only', '--relay-tcp', '--sender-relay', '--receiver-stats'].includes(arg));
  assert(routeModes.length <= 1);
  const [routeMode] = routeModes;
  if (routeMode) {
    args.splice(args.indexOf(routeMode), 1);
    assert(args[0] === '--origin' ? args[2] === '--dart' : routeMode === '--receiver-stats' && args[1] === '--dart');
  }
  const index = args.findIndex(arg => arg === '--pion' || arg === '--dart');
  if (args.length === 3 && args[0] === '--origin' && args[2] === '--android-turn') {
    args.pop();
    test = async (browser, origin) => runCase(browser, origin, {
      name: 'android-turn', bytes: await readFile(studioDemo),
      lan: { show: true, realPair: true, forceRelay: true },
    });
  } else if (args.length === 3 && args[0] === '--origin' && args[2] === '--studio') {
    args.pop();
    test = testStudio;
  } else if (index !== -1) {
    const [kind, sender, clip, ...extra] = args.splice(index);
    assert(sender && extra.length === 0);
    if (clip === '--sizes') {
      assert(!routeMode && kind === '--dart' && args.length === 1 && !args[0].startsWith('-'));
      sizeProbe = sender;
    } else {
      test = (browser, origin, localServer) =>
        testSender(browser, origin, kind, sender, { clip, localServer, routeMode });
    }
  }
  stage = 'TLS and debug settings';
  assert(process.env.NODE_TLS_REJECT_UNAUTHORIZED !== '0');
  assert(!process.env.DEBUG && !process.env.PWDEBUG && !process.env.NODE_DEBUG);
  stage = 'command-line arguments';
  if (sizeProbe) {
    await runSizes(args[0], sizeProbe);
  } else if (args.length === 2 && args[0] === '--origin') {
    const url = new URL(args[1]);
    assert(url.protocol === 'https:' && [url.origin, url.origin + '/'].includes(args[1]));
    await runBrowser(url.origin, test);
  } else {
    assert(args.length === 1 && !args[0].startsWith('-'));
    await runLocal(args[0], test);
  }
} catch {
  // Playwright exceptions, assertion payloads and call logs may contain credentials.
  console.error('Browser test failed at ' + stage);
  if (stage === 'command-line arguments') {
    console.error('Usage: node browser-test.mjs (<pam-signaling> | --origin https://host) [--pion|--dart <sender> [clip.mp4]]');
    console.error('Route: node browser-test.mjs --origin https://host --dart <sender> (--direct-only | --relay-only | --relay-tcp | --sender-relay) [clip.mp4]');
    console.error('Stats: node browser-test.mjs (<pam-signaling> | --origin https://host) --dart <sender> --receiver-stats [clip.mp4]');
    console.error('Android tip: node browser-test.mjs --origin https://host --android-turn');
  }
  process.exitCode = 1;
}
