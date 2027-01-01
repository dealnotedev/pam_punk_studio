import { readFile } from 'node:fs/promises';

// Public signature for https://dealnotedev.github.io/pam_punk_studio/.
const signature = 'aq5AsuRTxFqVKOz2pkuYd1ZIDewpHhRn';

export async function checkTikTokReview(output, built) {
  function required(path) {
    if (!built.has(path)) throw new Error(`TikTok review requires ${path} in this build.`);
    return new URL(path, output);
  }

  const verification = required(`tiktok${signature}.txt`);
  if (await readFile(verification, 'utf8') !== `tiktok-developers-site-verification=${signature}`) {
    throw new Error('The TikTok verification file differs from the registered signature.');
  }

  const sharing = ['Direct Post', 'audience', 'Send as Draft', 'Inbox'];
  const post = ['Who can watch this video?', 'Post to TikTok'];
  const accounts = 'public and private accounts';
  const contact = 'href="mailto:dealnote.dev@gmail.com"';
  const screenshots = ['assets/tiktok-export.png', 'assets/tiktok-draft.png', 'assets/tiktok-post.png'];
  const pages = {
    'index.html': [
      ...sharing, accounts, 'Export → TikTok', 'href="./tiktok/index.html"', 'href="./support/index.html"',
      'href="./privacy/index.html"', 'href="./terms/index.html"', 'href="tiktok/index.html"',
    ],
    'guide/index.html': [...sharing, ...post, 'id="tiktok"'],
    'tiktok/index.html': [
      ...sharing, ...post, accounts, 'Everyone', 'Followers', 'Friends', 'Only me', 'No audience is selected by default',
      'id="connect"', 'id="draft"', 'id="settings"', 'id="publish"', 'Connect TikTok',
      'href="../support/index.html#tiktok"', 'href="../privacy/index.html#tiktok"',
      ...screenshots.map(path => `src="../${path}"`),
    ],
    'support/index.html': [...sharing, accounts, 'pending drafts', 'creators', '24 hours', 'id="tiktok"', contact],
    'privacy/index.html': [...sharing, accounts, 'Post to TikTok', 'id="tiktok"', 'id="requests"', contact],
    'terms/index.html': [...sharing, accounts, 'Post to TikTok', 'id="tiktok"', contact],
  };

  for (const path of screenshots) required(path);
  for (const [path, markers] of Object.entries(pages)) {
    const html = (await readFile(required(path), 'utf8')).replace(/<!--[\s\S]*?-->/g, '');
    const text = html.replace(/<[^>]*>/g, '').replace(/\s+/g, ' ');
    for (const marker of markers) {
      const content = marker.includes('="') ? html : text;
      if (!content.includes(marker)) throw new Error(`TikTok review check failed in ${path}. Missing ${marker}.`);
    }
  }
}
