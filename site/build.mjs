import { copyFile, mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { checkTikTokReview } from './check-review.mjs';

const root = new URL('../', import.meta.url);
const output = new URL('build/site/', root);
const repo = 'https://github.com/dealnotedev/pam_punk_studio';
const pages = [
  ['overview', 'Overview', 'Edit gameplay clips on Windows with animated captions, stickers, effects, speed ramps and sound. Fit an MP4 to your Discord upload limit or post directly to TikTok.'],
  ['guide', 'Guide', 'Find a recording by tag, trim and crop it, add a replay and mix sounds. Reopen saved edits and export your highlight for Discord or TikTok.'],
  ['tiktok', 'TikTok', 'Choose who can watch your highlight and post to TikTok from Windows, or send a draft to your TikTok Inbox to finish on your phone.', 'Share to TikTok'],
  ['support', 'Support', 'Recover saved edits, reconnect missing clips and troubleshoot playback, MP4 exports and TikTok uploads.'],
  ['privacy', 'Privacy Policy', 'How Pam Punk Studio handles local recordings, TikTok sharing, updates and website visits.'],
  ['terms', 'Terms of Service', 'Terms for using Pam Punk Studio and this website.'],
];

const assets = [
  'site/site.css', 'site/preview.js',
  'windows/runner/resources/app_icon.svg', 'windows/runner/resources/app_icon_small.svg',
  'docs/images/editor.png', 'docs/images/editor-layers.png', 'docs/images/editor-replay.png',
  'docs/images/gallery-light.png', 'docs/images/gallery-dark.png',
  'docs/images/tiktok-export.png', 'docs/images/tiktok-draft.png', 'docs/images/tiktok-post.png',
  'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-Regular.ttf',
  'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-Medium.ttf',
  'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-BoldItalic.ttf',
  'packages/pam_punk_ui/assets/fonts/chakra_petch/ChakraPetch-Bold.ttf',
  'packages/pam_punk_ui/assets/fonts/chakra_petch/OFL.txt',
];

// Only check files produced by this run, even when an older local build exists.
const built = new Set();
async function copy(source, path) {
  await copyFile(source, new URL(path, output));
  built.add(path);
}

await mkdir(new URL('assets/', output), { recursive: true });
for (const path of assets) {
  await copy(new URL(path, root), 'assets/' + path.split('/').pop());
}

// TikTok checks the signature file at the root of the registered URL prefix.
for (const entry of await readdir(new URL('.', import.meta.url), { withFileTypes: true })) {
  if (entry.isFile() && /^tiktok[\w-]*\.txt$/i.test(entry.name)) {
    await copy(new URL(entry.name, import.meta.url), entry.name);
  }
}

for (const [id, label, description, title = label] of pages) {
  const home = id === 'overview';
  const path = home ? 'index.html' : id + '/index.html';
  const base = home ? './' : '../';
  const content = await readFile(new URL('pages/' + id + '.html', import.meta.url), 'utf8');
  const link = ([target, label]) => {
    const url = base + (target === 'overview' ? '' : target + '/') + 'index.html';
    const current = target === id ? ' aria-current="page"' : '';
    return `<a href="${url}"${current}>${label}</a>`;
  };
  const brand = `<a class="brand" href="${base}index.html" aria-label="Pam Punk Studio home">
        <img src="${base}assets/app_icon.svg" width="40" height="40" alt="">
        <span><b>PAM PUNK</b> STUDIO</span>
      </a>`;
  const destination = new URL(path, output);
  await mkdir(new URL('.', destination), { recursive: true });
  await writeFile(destination, `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="theme-color" content="#0b0b19">
  <meta name="description" content="${description}">
  <title>${home ? 'Pam Punk Studio | Gameplay clip editor for Windows' : title + ' | Pam Punk Studio'}</title>
  <link rel="icon" href="${base}assets/app_icon_small.svg" type="image/svg+xml">
  <link rel="stylesheet" href="${base}assets/site.css">
  ${home ? '<script defer src="assets/preview.js"></script>' : ''}
</head>
<body>
  <a class="skip" href="#main">Skip to content</a>
  <header>
    <div class="wrap top">
      ${brand}
      <nav aria-label="Main">${pages.slice(0, 4).map(link).join('')}</nav>
      <a class="github" href="${repo}">GitHub <svg aria-hidden="true" viewBox="0 0 20 20"><path d="M4 16 16 4M6 4h10v10"/></svg></a>
    </div>
  </header>
  <main id="main">
    ${home ? content : `<article class="wrap ${id}">
      <div class="eyebrow">Pam Punk Studio</div>
      <h1>${title}</h1>
      ${content}
    </article>`}
  </main>
  <footer>
    <div class="wrap foot">
      ${brand}
      <nav aria-label="Resources">${pages.slice(1).map(link).join('')}</nav>
    </div>
  </footer>
</body>
</html>
`);
  built.add(path);
}
await checkTikTokReview(output, built);
console.log('Built ' + fileURLToPath(output));
