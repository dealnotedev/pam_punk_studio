import { copyFile, mkdir, readdir, readFile, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';

const root = new URL('../', import.meta.url);
const output = new URL('build/site/', root);
const repo = 'https://github.com/dealnotedev/pam_punk_studio';
const pages = [
  ['overview', 'Overview', 'Trim gameplay highlights on Windows, export clips on your PC and explore TikTok Direct Post in private testing.'],
  ['guide', 'Guide', 'Install Pam Punk Studio, find your recordings and export your first highlight.'],
  ['tiktok', 'TikTok', 'Connect your TikTok account, preview your crop and share a private gameplay clip from Pam Punk Studio.', 'Post to TikTok'],
  ['support', 'Support', 'Troubleshoot your gallery, playback, exports and TikTok posts, or report a problem.'],
  ['privacy', 'Privacy Policy', 'How Pam Punk Studio handles local recordings, TikTok sharing, updates and website visits.'],
  ['terms', 'Terms of Service', 'Terms for using Pam Punk Studio and this website.'],
];

const assets = [
  'site/site.css', 'site/preview.js', 'windows/runner/resources/app_icon.svg',
  'docs/images/editor.png', 'docs/images/gallery.png',
  'docs/images/tiktok-export.png', 'docs/images/tiktok-post.png',
  'assets/fonts/chakra_petch/ChakraPetch-Regular.ttf',
  'assets/fonts/chakra_petch/ChakraPetch-BoldItalic.ttf',
  'assets/fonts/chakra_petch/ChakraPetch-Bold.ttf',
  'assets/fonts/chakra_petch/OFL.txt',
];

await mkdir(new URL('assets/', output), { recursive: true });
for (const path of assets) {
  await copyFile(new URL(path, root), new URL('assets/' + path.split('/').pop(), output));
}

// TikTok checks the signature file at the root of the registered URL prefix.
for (const entry of await readdir(new URL('.', import.meta.url), { withFileTypes: true })) {
  if (entry.isFile() && /^tiktok[\w-]*\.txt$/i.test(entry.name)) {
    await copyFile(new URL(entry.name, import.meta.url), new URL(entry.name, output));
  }
}

for (const [id, label, description, title = label] of pages) {
  const home = id === 'overview';
  const dir = home ? output : new URL(id + '/', output);
  const base = home ? './' : '../';
  const content = await readFile(new URL('pages/' + id + '.html', import.meta.url), 'utf8');
  const link = ([target, label]) => {
    const url = base + (target === 'overview' ? '' : target + '/') + 'index.html';
    const current = target === id ? ' aria-current="page"' : '';
    return `<a href="${url}"${current}>${label}</a>`;
  };
  const brand = `<a class="brand" href="${base}index.html" aria-label="Pam Punk Studio home"><b>PAM PUNK</b><span>STUDIO</span></a>`;
  await mkdir(dir, { recursive: true });
  await writeFile(new URL('index.html', dir), `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="theme-color" content="#0b0b19">
  <meta name="description" content="${description}">
  <title>${home ? 'Pam Punk Studio | Gameplay clip editor for Windows' : title + ' | Pam Punk Studio'}</title>
  <link rel="icon" href="${base}assets/app_icon.svg" type="image/svg+xml">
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
}
console.log('Built ' + fileURLToPath(output));
