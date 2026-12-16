# Pam Punk Studio website

Run `node site/build.mjs` from the repository root with Node.js 22. Open `build/site/index.html` locally. No package installation or Flutter build is needed. Run the same command after editing a page.

The build combines the HTML fragments in `site/pages/` with shared navigation and copies the app icon, screenshots, fonts and font license. The generated pages use relative URLs so that both a local preview and the GitHub Pages project path work. The download points to the latest stable `Release.zip` on GitHub. The preview switcher and image dialog are optional enhancements. The images remain accessible as links without JavaScript.

## Publish to GitHub Pages

Run [Publish website](https://github.com/dealnotedev/pam_punk_studio/actions/workflows/pages.yml) manually on `master`. The workflow builds in a clean checkout and publishes only `build/site/`. Check the [live site](https://dealnotedev.github.io/pam_punk_studio/), both policy links and the Windows download after deployment.

## Gallery and theme previews

The sample gallery on the overview uses three frames from `docs/images/gallery-dark.png`. When replacing that screenshot, check the crops in `.clips` in `site.css`. **Match all** highlights the one clip with both tags and **Match any** highlights all three.

Capture `gallery-light.png` and `gallery-dark.png` together with the same window size, text scale, filters and sample clips. The comparison overlays the two images at 1752 × 1050. Check that the thumbnails stay aligned when dragging the divider, including in the enlarged preview. Without JavaScript the page shows a split view and links to both screenshots.

## TikTok integration

The [TikTok walkthrough](https://dealnotedev.github.io/pam_punk_studio/tiktok/) covers Direct Post starting with Windows version 1.5.1. While the Direct Post audit is pending, direct posting requires a private TikTok account and **Only me** visibility. TikTok limits the entire app to five distinct direct posting accounts in any 24-hour period.

Keep draft instructions conditional on the **Draft** selector until the updated service and Windows app are available. Drafts work with a public or private account. The user finishes editing and publishes from a TikTok Inbox notification. Update the screenshots and release version when distributing the first build with drafts.

The overview includes a CSS crop preview using the gameplay area of `editor.png`. Check that framing when replacing the editor screenshot. Use a fictional account for the export panel screenshots in `docs/images/`.

Before releasing a connected build, check the download version and availability statements on the overview, guide, TikTok and support pages. Keep the [Privacy Policy](https://dealnotedev.github.io/pam_punk_studio/privacy/) and [Terms of Service](https://dealnotedev.github.io/pam_punk_studio/terms/) consistent with account permissions, posting, retention and deletion. Update the effective dates when these policies change.

Preserve the verified project URL prefix `https://dealnotedev.github.io/pam_punk_studio/` and the public TikTok verification file in `site/`. The build copies `tiktok*.txt` files to the output root. If the site moves, verify the new prefix and update the website and policy links in the Developer Portal. [TikTok URL verification](https://developers.tiktok.com/docs/en/getting-started-create-an-app)

Every build runs [the TikTok review checks](check-review.mjs) before GitHub Pages uploads the site. They cover the registered verification file, links from the homepage, walkthrough steps and screenshots, posting limits, support and data requests. When the public Windows build changes its TikTok availability, update the notices and their checks together. Keep the verification file in place after review.

Keep OAuth secrets, access tokens and refresh tokens off this static site. See the [TikTok integration plan](../docs/tiktok-direct-post.md) for the separate server responsibilities.
