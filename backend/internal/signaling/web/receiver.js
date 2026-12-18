"use strict";

(() => {
  let ticket = location.hash.slice(1);
  history.replaceState(null, "", location.pathname);
  const diagnostics = ticket.endsWith(".stats");
  if (diagnostics) ticket = ticket.slice(0, -6);

  const element = id => document.getElementById(id);
  const receive = element("receive");
  const cancel = element("cancel");
  const share = element("share");
  const download = element("download");
  const help = element("help");
  const preview = element("preview");
  const progress = element("progress");
  const amount = element("amount");
  const status = element("status");
  const detail = element("detail");
  const notice = element("notice");
  const wifiTip = element("wifi-tip");
  const meter = element("meter");
  const MiB = 1024 * 1024;
  const rescan = "In Studio, choose Try again and scan the new QR code.";
  const failures = {
    expired: ["QR code expired", rescan],
    unavailable: ["Scan a new QR code", "This link is missing, expired or already used. " + rescan],
    busy: ["Too many attempts", "Wait a minute, then scan a new QR code from Studio."],
    unsupported: ["Unsupported browser", "Scan a new QR code with Safari on iPhone or Chrome on Android."],
    cancelled: ["Transfer cancelled", rescan],
    disconnected: ["Connection lost", "Keep Studio open and check your connection. " + rescan],
    timeout: ["Transfer timed out", "Check your connection. " + rescan],
    size: ["Clip too large", "Export a smaller clip in Studio. This page accepts up to 48 MiB."],
    integrity: ["Verification failed", "The clip didn’t match the original. " + rescan],
    protocol: ["Transfer failed", "The transfer data was invalid. " + rescan],
    memory: ["Couldn’t open clip", "Try closing other apps or exporting a smaller clip. " + rescan],
  };

  let phase = "idle";
  let signaling;
  let socket, peer, channel, timer;
  let buffer, chunkSize, file;
  let bytes = 0;
  let nextProgress = MiB;
  let lastUpdate = -Infinity;
  let report, stopWifiTip, readySent = false;

  // A shared private IPv4 /24 is a hint. A browser can hide host addresses
  // behind mDNS. Only use the descriptions already exchanged for this clip.
  function networkHints(sdp) {
    const hosts = [];
    const mapped = new Set();
    for (const line of sdp.split(/\r?\n/)) {
      if (!line.startsWith("a=candidate:")) continue;
      const {protocol, type, address} = new RTCIceCandidate({candidate: line.slice(2), sdpMLineIndex: 0});
      if (protocol !== "udp" || !/^\d{1,3}(\.\d{1,3}){3}$/.test(address)) continue;
      if (type === "srflx") mapped.add(address);
      if (type === "host" && /^(10|192\.168|172\.(1[6-9]|2\d|3[01]))\./.test(address)) {
        hosts.push(address);
      }
    }
    return {hosts, mapped};
  }

  function likelySameLan(pc) {
    const phone = networkHints(pc.localDescription.sdp);
    const desktop = networkHints(pc.remoteDescription.sdp);
    // Different routers often hand out addresses from the same private range.
    if (phone.mapped.size && desktop.mapped.size &&
        ![...phone.mapped].some(ip => desktop.mapped.has(ip))) return false;
    return phone.hosts.some(a => desktop.hosts.some(b =>
      a !== b && b.startsWith(a.slice(0, a.lastIndexOf(".") + 1))));
  }

  function watchWifiRoute(pc) {
    if (!/Android/i.test(navigator.userAgent) && navigator.userAgentData?.platform !== "Android") return;
    try {
      const ice = pc.sctp?.transport?.iceTransport;
      if (!ice?.getSelectedCandidatePair || !likelySameLan(pc)) return;
      const update = () => {
        const pair = ice.getSelectedCandidatePair();
        wifiTip.hidden = pair?.local?.type !== "relay" && pair?.remote?.type !== "relay";
      };
      update();
      ice.addEventListener("selectedcandidatepairchange", update);
      return () => ice.removeEventListener("selectedcandidatepairchange", update);
    } catch {
      // Optional network information must never interrupt a transfer.
    }
  }

  // Only a disclosed diagnostic invitation and a matching paired reply can
  // start reporting. Keep raw WebRTC reports and candidate IDs in this page.
  function startDiagnostics(pc, dc, ws) {
    const startTime = performance.now();
    let previousPair, interval, switches = 0, sent = 0, busy = false;
    const code = (state, choices) => choices.indexOf(state) + 1;
    const candidate = type => code(type, ["host", "srflx", "prflx", "relay"]);

    function stop() {
      clearInterval(interval);
      report = null;
    }

    function publish(counters) {
      if (!report || ws.readyState !== WebSocket.OPEN || sent >= 48) return stop();
      if (ws.bufferedAmount > 4096) return;
      const sample = {
        ms: Math.round(performance.now() - startTime),
        phase: code(phase, ["connecting", "waiting", "receiving", "verifying", "done"]),
        ice: code(pc.iceConnectionState, ["new", "checking", "connected", "completed", "disconnected", "failed", "closed"]),
        sctp: code(pc.sctp?.state, ["connecting", "connected", "closed"]),
        channel: code(dc.readyState, ["connecting", "open", "closing", "closed"]),
        ready: Number(readySent),
        clipBytes: bytes,
        buffered: dc.bufferedAmount,
        visibility: Number(!document.hidden),
        ...counters,
      };
      // Missing fields stay absent. In particular, an unsupported counter
      // must not look like evidence that zero packets arrived.
      for (const [key, value] of Object.entries(sample)) {
        if (!Number.isInteger(value) || value < 0 || value > 2147483647) delete sample[key];
      }
      try {
        send(ws, {type: "stats", sample});
        sent++;
      } catch {
        stop();
      }
    }

    async function poll() {
      if (busy || !report) return;
      busy = true;
      try {
        const stats = await pc.getStats();
        const entries = Array.from(stats.values());
        const transport = entries.find(s => s.type === "transport" && s.selectedCandidatePairId)
          ?? entries.find(s => s.type === "transport");
        const dcStats = entries.find(s => s.type === "data-channel" &&
          (s.dataChannelIdentifier == null || s.dataChannelIdentifier === dc.id));
        const nominated = entries.filter(s => s.type === "candidate-pair" && s.nominated && s.state === "succeeded");
        const selected = stats.get(transport?.selectedCandidatePairId);
        const pair = selected ?? (nominated.length === 1 ? nominated[0] : null);
        const local = stats.get(pair?.localCandidateId);
        const remote = stats.get(pair?.remoteCandidateId);
        if (pair) {
          if (previousPair && previousPair !== pair.id) switches++;
          previousPair = pair.id;
        }
        publish({
          available: 1,
          dtls: code(transport?.dtlsState ?? pc.sctp?.transport?.state,
            ["new", "connecting", "connected", "failed", "closed"]),
          selected: selected ? 1 : pair ? 2 : 0,
          switches,
          local: candidate(local?.candidateType),
          remote: candidate(remote?.candidateType),
          protocol: code(local?.protocol, ["udp", "tcp"]),
          pairIn: pair?.bytesReceived, pairOut: pair?.bytesSent,
          packetsIn: pair?.packetsReceived, packetsOut: pair?.packetsSent,
          checksIn: pair?.requestsReceived, checksOut: pair?.requestsSent,
          repliesIn: pair?.responsesReceived, repliesOut: pair?.responsesSent,
          rttMs: Math.round(pair?.currentRoundTripTime * 1000),
          transportIn: transport?.bytesReceived, transportOut: transport?.bytesSent,
          messagesIn: dcStats?.messagesReceived, messagesOut: dcStats?.messagesSent,
          dataIn: dcStats?.bytesReceived, dataOut: dcStats?.bytesSent,
        });
      } catch {
        publish({available: 0});
      } finally {
        busy = false;
      }
    }

    report = {poll, stop, final: () => publish({})};
    ws.addEventListener("close", stop, {once: true});
    interval = setInterval(poll, 1000);
    void poll();
  }

  function show(title, message) {
    status.textContent = title;
    detail.textContent = message;
  }

  function deadline(seconds) {
    clearTimeout(timer);
    timer = setTimeout(() => fail("timeout"), seconds * 1000);
  }

  function send(target, message) {
    target.send(JSON.stringify(message));
  }

  function closePeer() {
    clearTimeout(timer);
    peer?.close();
    peer = channel = null;
  }

  function finish() {
    stopWifiTip?.();
    stopWifiTip = null;
    if (!file) wifiTip.hidden = true;
    report?.final();
    report?.stop();
    phase = "done";
    clearTimeout(timer);
    ticket = "";
    buffer = null;
    socket?.close();
    // Give the channel time to deliver its receipt or final error before
    // disposing the underlying connection. A stalled peer cannot keep it alive.
    if (channel?.readyState === "open") {
      channel.close();
      timer = setTimeout(closePeer, 5000);
    } else {
      closePeer();
    }
    receive.hidden = cancel.hidden = meter.hidden = true;
    status.focus({preventScroll: true});
  }

  function fail(code, notify = true) {
    if (phase === "done") return;
    if (notify) {
      try {
        if (socket?.readyState === WebSocket.OPEN && signaling !== "paired") send(socket, {type: "cancel"});
        if (channel?.readyState === "open") {
          send(channel, {type: code === "cancelled" ? "cancel" : "error", code});
        }
      } catch {
        // Closing transports can reject a final notification.
      }
    }
    show(...(Object.prototype.hasOwnProperty.call(failures, code) ? failures[code] : failures.protocol));
    finish();
  }

  function connectionLost() {
    // All bytes are already local once verification starts.
    if (phase !== "verifying" && phase !== "done") fail("disconnected", false);
  }

  function signalingLost() {
    if (signaling !== "paired" && channel?.readyState !== "open") connectionLost();
  }

  function start() {
    if (phase !== "idle") return;
    phase = "connecting";
    receive.hidden = true;
    cancel.hidden = meter.hidden = false;
    cancel.focus({preventScroll: true});
    show("Connecting to your PC", "Keep this page and Studio open.");
    deadline(30);
    signaling = "preparing";
    const scheme = location.protocol === "https:" ? "wss:" : "ws:";
    try {
      socket = new WebSocket(scheme + "//" + location.host + "/v1/transfers/connect");
    } catch {
      return fail("disconnected");
    }
    socket.onopen = () => send(socket, {type: "prepare", version: 1, ticket});
    socket.onmessage = event => handleSignal(event.data).catch(() => fail("protocol"));
    socket.onclose = signalingLost;
  }

  async function handleSignal(raw) {
    if (phase === "done" || signaling === "paired") return;
    const message = JSON.parse(raw);
    if (message.type === "cancel") return fail("cancelled", false);
    // ICE may finish before the server acknowledges applied. A working
    // channel no longer depends on the signaling socket or its deadline.
    if (message.type === "error" && channel?.readyState === "open") return;
    if (message.type === "error") return fail(message.code, false);
    if (message.type === "prepared" && signaling === "preparing") {
      signaling = "gathering";
      await makeOffer(message.iceServers ?? []);
    } else if (message.type === "answer" && signaling === "joining") {
      signaling = "applying";
      await peer.setRemoteDescription({type: "answer", sdp: message.sdp});
      if (phase === "done") return;
      signaling = "applied";
      if (socket.readyState === WebSocket.OPEN) send(socket, {type: "applied"});
      if (phase === "connecting") deadline(30);
    } else if (message.type === "paired" && signaling === "applied") {
      signaling = "paired";
      if (diagnostics && message.stats === true) startDiagnostics(peer, channel, socket);
      else socket.close();
    } else {
      fail("protocol");
    }
  }

  async function makeOffer(iceServers) {
    peer = new RTCPeerConnection({iceServers});
    peer.onconnectionstatechange = () => {
      if (peer?.connectionState === "failed") connectionLost();
    };
    peer.ondatachannel = event => {
      event.channel.close();
      fail("protocol");
    };
    channel = peer.createDataChannel("transfer", {negotiated: true, id: 0, ordered: true});
    channel.binaryType = "arraybuffer";
    channel.onopen = () => {
      if (phase !== "connecting") return;
      phase = "waiting";
      report?.poll();
      deadline(30);
      show("Connected", "Waiting for your PC to send the clip.");
    };
    channel.onerror = connectionLost;
    channel.onclose = () => phase === "done" ? closePeer() : connectionLost();
    channel.onmessage = event => handleData(event.data).catch(() => fail("protocol"));

    await peer.setLocalDescription(await peer.createOffer());
    if (phase === "done") return;
    function gathered() {
      if (phase === "done" || peer.iceGatheringState !== "complete") return;
      peer.onicegatheringstatechange = null;
      signaling = "joining";
      send(socket, {type: "join", version: 1, ticket, sdp: peer.localDescription.sdp});
      ticket = "";
      deadline(30);
    }
    peer.onicegatheringstatechange = gathered;
    gathered();
  }

  function begin(message) {
    if (message.version !== 1 || message.mime !== "video/mp4" ||
        !Number.isSafeInteger(message.bytes) || message.bytes < 1 ||
        !Number.isSafeInteger(message.chunkSize) || message.chunkSize < 1 ||
        message.chunkSize > Math.min(16384, peer.sctp?.maxMessageSize || 16384)) {
      return fail("protocol");
    }
    if (message.bytes > 48 * MiB) return fail("size");
    // The peer controls this value. Never use a path or a disguised extension.
    const name = message.fileName;
    if (typeof name === "string" && name.length <= 255 && !name.startsWith(".") &&
        /^[^<>:"/\\|?*\x00-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]+\.mp4$/i.test(name)) {
      download.download = name;
    }
    try {
      buffer = new Uint8Array(message.bytes);
    } catch {
      return fail("memory");
    }
    chunkSize = message.chunkSize;
    phase = "receiving";
    progress.max = message.bytes;
    progress.value = 0;
    show("Receiving clip", "Keep this page open until the transfer finishes.");
    deadline(30);
    send(channel, {type: "ready"});
    readySent = true;
    stopWifiTip = watchWifiRoute(peer);
    report?.poll();
  }

  function append(data) {
    if (phase !== "receiving" || bytes >= buffer.length ||
        data.byteLength !== Math.min(chunkSize, buffer.length - bytes)) {
      return fail("protocol");
    }
    buffer.set(new Uint8Array(data), bytes);
    bytes += data.byteLength;
    deadline(30);
    // Protocol acknowledgments are independent of the display refresh rate.
    if (bytes >= nextProgress || bytes === buffer.length) {
      send(channel, {type: "progress", bytes});
      nextProgress += MiB;
    }
    const now = performance.now();
    if (now - lastUpdate >= 100 || bytes === buffer.length) {
      lastUpdate = now;
      progress.value = bytes;
      amount.textContent = Math.floor(100 * bytes / buffer.length) + "% · " +
        sizeLabel(bytes) + " of " + sizeLabel(buffer.length);
    }
  }

  function sizeLabel(size) {
    return size < MiB ? Math.ceil(size / 1024) + " KiB" : (size / MiB).toFixed(1) + " MiB";
  }

  async function handleData(data) {
    if (phase === "done") return;
    if (data instanceof ArrayBuffer) return append(data);
    if (typeof data !== "string" || data.length > 1024 || new TextEncoder().encode(data).length > 1024) {
      return fail("protocol");
    }
    const message = JSON.parse(data);
    if (message.type === "cancel" || message.type === "error") {
      if (message.code !== undefined &&
          (typeof message.code !== "string" || !/^[a-z0-9_-]{1,32}$/.test(message.code))) {
        return fail("protocol");
      }
      return fail(message.type === "cancel" ? "cancelled" : "disconnected", false);
    }
    if (message.type === "begin" && phase === "waiting") return begin(message);
    if (message.type !== "end" || phase !== "receiving" || bytes !== buffer.length ||
        message.bytes !== bytes || typeof message.sha256 !== "string" || !/^[a-f0-9]{64}$/.test(message.sha256)) {
      return fail("protocol");
    }
    phase = "verifying";
    deadline(15);
    show("Verifying clip", "Checking the file against the original on your PC.");
    const hash = await crypto.subtle.digest("SHA-256", buffer);
    if (phase !== "verifying") return;
    const sha256 = Array.from(new Uint8Array(hash), b => b.toString(16).padStart(2, "0")).join("");
    if (sha256 !== message.sha256) return fail("integrity");
    try {
      file = new File([buffer], download.download, {type: "video/mp4"});
      download.href = URL.createObjectURL(file);
    } catch {
      file = null;
      return fail("memory");
    }
    try {
      send(channel, {type: "received", bytes, sha256});
    } catch {
      notice.textContent = "Your PC may not have received confirmation.";
    }
    show("Clip received", "Save your " + sizeLabel(bytes) + " MP4 before closing this page.");
    finish();
    offerFile();
  }

  function offerFile() {
    download.hidden = false;
    try {
      share.hidden = !(navigator.share && navigator.canShare?.({files: [file]}));
    } catch {
      share.hidden = true;
    }
    download.classList.toggle("secondary", !share.hidden);
    help.hidden = false;
    help.open = share.hidden;
    if (!share.hidden && /iPhone|iPad|iPod/.test(navigator.userAgent)) {
      detail.textContent = "To keep this MP4 in Photos, tap Share, then Save Video. Download saves to Files.";
    }
    element("art").hidden = true;
    preview.hidden = false;
    preview.onerror = () => {
      preview.hidden = true;
      element("art").hidden = false;
      detail.textContent = "Preview unavailable. You can still download the verified clip.";
    };
    preview.src = download.href;
  }

  download.onclick = () => {
    detail.textContent = "Look for " + download.download + " in Files or your browser’s downloads.";
    help.open = true;
  };
  share.onclick = async () => {
    share.disabled = true;
    notice.textContent = "";
    try {
      await navigator.share({files: [file]});
    } catch (error) {
      notice.textContent = error.name === "AbortError"
        ? "Sharing dismissed. Your clip is still here."
        : "Couldn’t share this clip. Try Download instead.";
    } finally {
      share.disabled = false;
    }
  };
  receive.onclick = start;
  cancel.onclick = () => fail("cancelled");
  window.addEventListener("pagehide", () => {
    fail("cancelled");
    closePeer();
    if (!file) return;
    URL.revokeObjectURL(download.href);
    preview.removeAttribute("src");
    preview.load();
    download.removeAttribute("href");
    file = null;
  });
  window.addEventListener("pageshow", event => {
    if (event.persisted) location.reload();
  });

  const loopback = location.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(location.hostname);
  if (!/^[\w-]{43}$/.test(ticket)) {
    fail("unavailable", false);
  } else if ((!loopback && location.protocol !== "https:") || !window.WebSocket ||
             !window.RTCPeerConnection || !window.crypto?.subtle) {
    fail("unsupported", false);
  } else {
    if (diagnostics) {
      detail.textContent = "Diagnostic test. Tapping Receive clip shares connection counters with the sending PC for up to one minute. Only connect to a PC you trust.";
    }
    receive.hidden = false;
  }
})();
