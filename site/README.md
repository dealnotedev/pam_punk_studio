# Pam Punk Studio website

Run `node site/build.mjs` from the repository root with Node.js 22. Open `build/site/index.html` locally. No package installation or Flutter build is needed. Run the same command after editing a page.

The build combines the HTML fragments in `site/pages/` with shared navigation and copies the app icon, screenshots, fonts and font license. The generated pages use relative URLs so that both a local preview and the GitHub Pages project path work. The download points to the latest stable `Release.zip` on GitHub. The preview switcher and image dialog are optional enhancements. The images remain accessible as links without JavaScript.

## Publish to GitHub Pages

Run [Publish website](https://github.com/dealnotedev/pam_punk_studio/actions/workflows/pages.yml) manually on `master`. The workflow builds in a clean checkout and publishes only `build/site/`. Check the [live site](https://dealnotedev.github.io/pam_punk_studio/), both policy links and the Windows download after deployment.

## Before TikTok review

1. Confirm the operator's name, a private contact address, effective dates and final wording for the privacy policy and terms. Remove the draft labels and `noindex` in `build.mjs` only after review. Update the policy before enabling TikTok login or publishing, including what the service stores, retention, revocation and deletion.
2. In TikTok for Developers, register the project URL prefix `https://dealnotedev.github.io/pam_punk_studio/` with its trailing slash. Put the public verification file supplied by TikTok in `site/` using its original name. The build copies `tiktok*.txt` files to the output root. Publish again and check the file is served unchanged at the exact requested URL before verifying. [TikTok URL verification](https://developers.tiktok.com/docs/en/getting-started-create-an-app)

Keep OAuth secrets, access tokens and refresh tokens off this static site. See the [Direct Post plan](../docs/tiktok-direct-post.md) for the separate server responsibilities.
