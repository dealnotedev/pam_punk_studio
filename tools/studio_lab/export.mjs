// Run from the project root with Node 22 and a full FFmpeg on PATH.
// Synthetic inputs only. Never invoke an installed Studio or its updater.
import { spawn, execFileSync } from 'node:child_process';
import { once } from 'node:events';
import { mkdirSync, statSync, writeFileSync } from 'node:fs';
import { cpus } from 'node:os';
import assert from 'node:assert/strict';

const assets = 'tools/studio_lab/flutter/assets';
const compact = 'build/windows/x64/runner/Release/ffmpeg/bin/ffmpeg.exe';
const test = process.argv.includes('--smoke');
const portable = process.argv.includes('--cpu');
const out = 'build/studio_lab/export' + (test ? '-smoke' : '') + (portable ? '-cpu' : '');
mkdirSync(out, { recursive: true });
const quiet = ['-hide_banner', '-loglevel', 'error', '-y'];
const run = (file, ...args) => execFileSync(file, args, {
  windowsHide: true, maxBuffer: 128 * 1024 * 1024,
});
const ff = (...args) => run('ffmpeg', ...quiet, ...args);
const probe = (file) => JSON.parse(run('ffprobe', '-v', 'error',
  '-select_streams', 'v:0', '-count_frames', '-show_entries',
  'stream=width,height,nb_read_frames,avg_frame_rate', '-of', 'json', file)).streams[0];
const meta = {
  cpu: cpus()[0].model, node: process.version,
  gpu: portable ? null : run('nvidia-smi', '--query-gpu=name,driver_version',
    '--format=csv,noheader').toString().trim(),
  full: run('ffmpeg', '-version').toString().split('\n')[0].trim(),
  compact: run(compact, '-version').toString().split('\n')[0].trim(),
};
const filters = run(compact, '-hide_banner', '-filters').toString();
meta.compactFilters = Object.fromEntries(
  ['overlay', 'overlay_cuda', 'drawtext', 'amix', 'scale_cuda', 'rotate', 'crop']
    .map(k => [k, filters.split(/\s+/).includes(k)]));
console.log(meta);

// All routes use the same pre-shaped alpha sprites. Compare the whole
// clip as well as exact frames around both half-open time ranges.
const caption = assets + '/caption.png';
const sticker = assets + '/sticker.png';
const sprites = [caption, sticker].map((file, i) => ({
  file, width: i ? 260 : 800, height: i ? 260 : 160,
  pixels: ff('-i', file, '-pix_fmt', 'rgba', '-f', 'rawvideo', '-'),
}));
const methods = ['base', 'cpu2', 'cpu8', 'rgb2', 'tile2', 'full2'];
if (!portable) methods.push('cuda0', 'cuda2', 'cuda8');

function buildGraph(method, width, height, count) {
  const gpu = method.startsWith('cuda');
  const rgb = method === 'rgb2';
  const pipe = ['tile2', 'full2'].includes(method);
  const layers = Number(method.at(-1)) || 0;
  const w = method === 'tile2' ? 832 : width;
  const h = method === 'tile2' ? 504 : height;
  const inputs = [];
  const chain = [];
  const start = 6, change = 18, end = count - 6;
  let source = '[0:v]';
  if (gpu) {
    // FFmpeg 7's scale_cuda -> overlay_cuda exposed padded surfaces
    // (1920x1088). Upload the visible planar frame for this comparison.
    chain.push('[0:v]format=yuv420p,hwupload[b]');
    source = '[b]';
  }
  if (pipe) {
    inputs.push('-f', 'rawvideo', '-pixel_format', 'rgba', '-video_size',
      w + 'x' + h, '-framerate', '60', '-i', 'pipe:0');
    chain.push('[1:v]format=yuva420p[alpha]',
      '[0:v][alpha]overlay=alpha=straight:shortest=1[o]');
  } else if (layers) {
    for (let i = 0; i < layers; i++) {
      inputs.push('-i', sprites[Number(i > 0)].file);
      const y = i ? (i < 2 ? '200+2*mod(n,20)' : String(550 + (i%2)*240)) : '24';
      const x = i ? (i < 2 ? 286 : (i-2)*282) : 16;
      // Both overlays use a one-based n here. Offscreen placement works
      // with CUDA too, which lacks generic timeline enable in this build.
      const active = 'between(n,' + ((i ? change : start) + 1) + ',' + end + ')';
      const item = '[s' + i + ']';
      const dest = i === layers-1 && !rgb ? '[o]' : '[v' + i + ']';
      chain.push('[' + (i+1) + ':v]format=' + (rgb ? 'rgba' : 'yuva420p')
        + (gpu ? ',hwupload' : '') + item);
      const filter = gpu ? 'overlay_cuda' : 'overlay=alpha=straight:format=' + (rgb ? 'rgb' : 'yuv420');
      chain.push(source + item + filter + (gpu ? '=' : ':')
        + "x='if(" + active + ',' + x + ",-900)':y='" + y + "'" + dest);
      source = dest;
    }
    if (rgb) chain.push(source + 'format=yuv420p[o]');
  } else if (gpu) {
    chain[0] = chain[0].replace('[b]', '[o]');
  }
  function* frames() {
    // No disk cache of full frames. Reuse the cleared buffer only after
    // the previous write callback. This includes CPU blits and pipe cost.
    const frame = Buffer.alloc(w*h*4);
    function blit({width, height, pixels}, x, y) {
      for (let j = 0; j < height; j++) {
        const row = j*width*4;
        pixels.copy(frame, ((j+y)*w+x)*4, row, row+width*4);
      }
    }
    for (let i = 0; i < count; i++) {
      frame.fill(0);
      if (i >= start && i < end) blit(sprites[0], 16, 24);
      if (i >= change && i < end) blit(sprites[1], 286, 200 + 2*((i+1)%20));
      yield frame;
    }
  }
  return {
    device: gpu ? ['-init_hw_device','cuda=g:0','-filter_hw_device','g'] : [],
    args: chain.length ? [...inputs, '-filter_complex', chain.join(';'), '-map', '[o]']
      : ['-map','0:v:0'],
    frames: pipe ? frames : null,
    rawBytes: pipe ? w*h*4*count : 0,
  };
}

async function encode(command, frames) {
  const start = performance.now();
  const proc = spawn('ffmpeg', command, {windowsHide: true, stdio:['pipe','ignore','pipe']});
  let log = '';
  proc.stderr.on('data', b => log += b);
  proc.stdin.on('error', e => log += e.message);
  const done = once(proc, 'close');
  if (frames) {
    for (const frame of frames()) {
      const error = await new Promise(resolve => proc.stdin.write(frame, resolve));
      if (error) break;
    }
  }
  proc.stdin.end();
  const [code] = await done;
  if (code !== 0) throw Error(log + '\n' + JSON.stringify(command));
  return Math.round(performance.now() - start);
}

const rows = [];
const samples = [];
const quick = test ? 36 : 360;
const cases = [[1920,1080,quick, portable ? 'cpu' : 'nvenc',methods]];
if (!test && !portable) {
  cases.push([3840,2160,180,'nvenc',['base','cpu2','cuda0','cuda2','tile2','full2']]);
  cases.push([1080,1920,120,'x265',['base','cpu2','tile2']]);
}
for (const [w,h,n,codec,variants] of cases) {
  const id = w + 'x' + h + '-' + codec;
  const input = out + '/' + id + '-source.mp4';
  ff('-f','lavfi','-i','testsrc2=size=' + w + 'x' + h + ':rate=60',
    '-frames:v',String(n),'-c:v','libx264','-preset','ultrafast','-crf','17',input);
  const encoder = codec === 'nvenc' ? ['-c:v','hevc_nvenc','-preset','p7','-tune','hq',
    '-multipass','fullres','-rc','vbr','-b:v','12M','-maxrate','16M','-bufsize','24M',
    '-rc-lookahead','32','-spatial-aq','1','-temporal-aq','1','-b_ref_mode','middle',
    '-bf','4','-g','250'] : ['-c:v','libx265','-preset',test?'ultrafast':'slow',
    '-crf','18','-x265-params','log-level=error:pools=12'];
  for (let i = test ? 1 : 0; i <= (test ? 1 : 3); i++) {
    const order = i === 2 ? [...variants].reverse() :
      i === 3 ? [...variants.slice(2), ...variants.slice(0,2)] : variants;
    for (const method of order) {
      const b = buildGraph(method,w,h,n);
      const file = out + '/' + id + '-' + method + '.mp4';
      const command = [...quiet,...b.device,'-i',input,...b.args,'-an','-frames:v',
        String(n),...encoder,'-tag:v','hvc1','-movflags','+faststart',file];
      const ms = await encode(command,b.frames);
      const info = probe(file);
      assert.deepEqual([info.width,info.height,+info.nb_read_frames,info.avg_frame_rate],
        [w,h,n,'60/1']);
      if (!i) continue;
      rows.push([id, method, i, n, ms, (n*1000/ms).toFixed(2), statSync(file).size, b.rawBytes]);
      console.log(rows.at(-1).join(','));
      if (i === 1 && w === 1920) {
        // Compare luma inside each object region with the encoded base.
        // composite_test.dart separately compares with a Canvas reference.
        const picks = [5,6,17,18,n-7,n-6];
        const data = ff('-i',file,'-vf',"select='" + picks.map(i=>'eq(n,'+i+')').join('+')
          + "',crop=832:504:0:0,extractplanes=y",'-fps_mode','passthrough','-f','rawvideo','-');
        assert.equal(data.length, picks.length*832*504);
        samples.push({method, data, picks});
      }
      writeFileSync(out+'/timings.csv','case,method,run,frames,wall_ms,fps,mp4_bytes,pipe_bytes\n'
        +rows.map(r=>r.join(',')).join('\n')+'\n');
    }
  }
}
const base = samples.find(s=>s.method==='base').data;
const checks = [];
for (const {method,data,picks} of samples) {
  if (['base','cuda0'].includes(method)) continue;
  for (let j = 0; j < picks.length; j++) {
    function delta(x,y,w,h) {
      let sum = 0;
      for (let k = 0; k < h; k++) for (let a = 0; a < w; a++) {
        const p = ((j*504+y+k)*832+x+a);
        sum += Math.abs(data[p]-base[p]);
      }
      return +(sum/(w*h)).toFixed(2);
    }
    const title = delta(16,24,800,160), sticker = delta(286,200,260,300);
    checks.push([method,picks[j],title,sticker]);
    assert.equal(title>15, j>=1 && j<=4, JSON.stringify(checks.at(-1)));
    assert.equal(sticker>8, j>=3 && j<=4, JSON.stringify(checks.at(-1)));
  }
}
writeFileSync(out+'/visibility.csv','method,frame,caption_luma_mae,sticker_luma_mae\n'
  + checks.map(c=>c.join(',')).join('\n')+'\n');
writeFileSync(out+'/environment.json',JSON.stringify(meta,null,2)+'\n');
console.log('Verified ' + checks.length + ' decoded frames.');
