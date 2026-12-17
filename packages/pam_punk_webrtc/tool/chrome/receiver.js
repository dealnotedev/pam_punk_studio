"use strict";

// A single negotiated channel carries the entire transfer, including receipts.
// The controller owns the page lifetime and collects the final test report.
async function runReceiver(signal) {
  const config = await signal({type: "configuration"});
  const pc = new RTCPeerConnection(config);
  const channel = pc.createDataChannel("transfer", {
    negotiated: true, id: 0, ordered: true,
  });
  channel.binaryType = "arraybuffer";
  const state = value => signal({type: "state", state: value}).catch(() => {});
  const chunkSize = 16 * 1024;
  const windowSize = 1024 * 1024;
  let file;
  let bytes = 0;
  let chunks = 0;
  let verifying = false;

  async function receive(data) {
    if (verifying) throw new Error("Extra message after end");
    if (data instanceof ArrayBuffer) {
      if (!file || bytes >= file.length ||
          data.byteLength !== Math.min(chunkSize, file.length - bytes)) {
        throw new Error("Unexpected binary chunk at byte " + bytes);
      }
      file.set(new Uint8Array(data), bytes);
      bytes += data.byteLength;
      chunks++;
      if (bytes % windowSize === 0 || bytes === file.length) {
        channel.send(JSON.stringify({type: "progress", bytes}));
      }
      return;
    }
    if (typeof data !== "string" || data.length > 1024) {
      throw new Error("Invalid DataChannel message");
    }
    const control = JSON.parse(data);
    if (!file) {
      if (control?.type !== "begin" || control.version !== 1 ||
          control.mime !== "video/mp4" || control.chunkSize !== chunkSize ||
          !Number.isSafeInteger(control.bytes) || control.bytes < 1 ||
          control.bytes > 48 * windowSize) {
        throw new Error("Invalid begin message");
      }
      file = new Uint8Array(control.bytes);
      channel.send(JSON.stringify({type: "ready"}));
      return;
    }
    if (control?.type !== "end" || control.bytes !== bytes || bytes !== file.length) {
      throw new Error("Incomplete transfer or invalid end message");
    }
    verifying = true;
    const digest = await crypto.subtle.digest("SHA-256", file);
    const sha256 = Array.from(new Uint8Array(digest),
        b => b.toString(16).padStart(2, "0")).join("");
    if (control.sha256 !== sha256) throw new Error("MP4 SHA-256 mismatch");
    const video = await decodeFirstFrame(file);
    const pair = await selectedPair(pc);
    channel.send(JSON.stringify({type: "received", bytes, sha256}));
    return {bytes, chunks, sha256, ...video, pair};
  }

  // Keep the peer alive until the controller gets the report or error.
  // Closing here can race the final receipt or hide a decoder failure.
  await pc.setLocalDescription(await pc.createOffer());
  if (pc.iceGatheringState !== "complete") {
    await new Promise((resolve, reject) => {
      const timer = setTimeout(() => reject(new Error("ICE gathering timed out")), 10000);
      pc.onicegatheringstatechange = () => {
        if (pc.iceGatheringState !== "complete") return;
        clearTimeout(timer);
        resolve();
      };
    });
  }
  const answer = await signal({type: "offer", sdp: pc.localDescription.sdp});
  return new Promise((resolve, reject) => {
    pc.oniceconnectionstatechange = () => state("ice-" + pc.iceConnectionState);
    pc.onconnectionstatechange = () => {
      state("peer-" + pc.connectionState);
      if (pc.connectionState === "failed") reject(new Error("Peer connection failed"));
    };
    channel.onopen = () => state("channel-open");
    channel.onclose = () => reject(new Error("DataChannel closed early"));
    channel.onerror = event => reject(event.error || new Error("DataChannel failed"));
    channel.onmessage = event => receive(event.data).then(report => {
      if (report) resolve(report);
    }, reject);
    pc.setRemoteDescription(answer).catch(reject);
  });
}

// Decode from the received bytes alone. Loading metadata does not prove that
// the browser can produce a video frame.
async function decodeFirstFrame(file) {
  const video = document.createElement("video");
  const url = URL.createObjectURL(new Blob([file], {type: "video/mp4"}));
  let timer;
  try {
    await new Promise((resolve, reject) => {
      timer = setTimeout(() => reject(new Error("MP4 decode timed out")), 10000);
      video.onloadeddata = resolve;
      video.onerror = () => reject(new Error("MP4 decode failed: " + video.error?.code));
      video.preload = "auto";
      video.src = url;
    });
    const frame = await createImageBitmap(video);
    const {width, height} = frame;
    frame.close();
    const duration = video.duration;
    if (!width || !height || !Number.isFinite(duration) || duration <= 0) {
      throw new Error("Invalid video dimensions or duration");
    }
    return {width, height, duration};
  } finally {
    clearTimeout(timer);
    video.removeAttribute("src");
    video.load();
    URL.revokeObjectURL(url);
  }
}

async function selectedPair(pc) {
  const stats = await pc.getStats();
  const transport = Array.from(stats.values()).find(s =>
    s.type === "transport" && s.selectedCandidatePairId);
  const pair = stats.get(transport?.selectedCandidatePairId);
  const local = stats.get(pair?.localCandidateId);
  const remote = stats.get(pair?.remoteCandidateId);
  const relay = pc.getConfiguration().iceTransportPolicy === "relay";
  // With a masked local address Chrome can learn its peer-reflexive candidate
  // from the mapped address in Dart's authenticated STUN response.
  if (pair?.state !== "succeeded" || transport.dtlsState !== "connected" ||
      !["udp", "tcp"].includes(local?.protocol) ||
      !(relay ? ["relay"] : ["host", "prflx"]).includes(local.candidateType) ||
      remote?.candidateType !== (relay ? "relay" : "host") ||
      !pc.remoteDescription.sdp.split(/\r?\n/).some(line => {
        const fields = line.split(" ");
        return line.startsWith("a=candidate:") && fields[2].toLowerCase() === local.protocol && fields[4] === remote.address &&
            Number(fields[5]) === remote.port && fields[7] === remote.candidateType;
      }) ||
      !(pair.bytesReceived > 0) || !(pair.bytesSent > 0)) {
    throw new Error("Expected a connected ICE pair to the signaled Dart endpoint");
  }
  return {
    protocol: local.protocol, state: pair.state, dtlsState: transport.dtlsState,
    localType: local.candidateType, remoteType: remote.candidateType,
    dtlsCipher: transport.dtlsCipher, tlsVersion: transport.tlsVersion,
    bytesReceived: pair.bytesReceived, bytesSent: pair.bytesSent,
  };
}
