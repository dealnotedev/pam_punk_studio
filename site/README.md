# Pam Punk Studio website

Run `node site/build.mjs` from the repository root with Node.js 22. Open `build/site/index.html` locally. No package installation or Flutter build is needed. Run the same command after editing a page.

The build combines the HTML fragments in `site/pages/` with shared navigation and copies the app icon, screenshots, fonts and font license. The generated pages use relative URLs so that both a local preview and the GitHub Pages project path work. The download points to the latest stable `Release.zip` on GitHub. The preview switcher and image dialog are optional enhancements. The images remain accessible as links without JavaScript.

The header and footer pair the [Windows app icon](../windows/runner/resources/app_icon.svg) with the typography of [StudioWordmark](../packages/pam_punk_ui/lib/src/studio_wordmark.dart). The favicon uses the [small Windows icon](../windows/runner/resources/app_icon_small.svg).

## Publish to GitHub Pages

Run [Publish website](https://github.com/dealnotedev/pam_punk_studio/actions/workflows/pages.yml) manually on `master`. The workflow builds in a clean checkout and publishes only `build/site/`. Check the [live site](https://dealnotedev.github.io/pam_punk_studio/), both policy links and the Windows download after deployment.

## Editor, gallery and theme previews

Use the project's Hunt: Showdown frames for the gameplay examples. The overview opens with the dark editor and the sticker library in `editor-layers.png`. The replay example shows the light editor in `editor-replay.png`. Check both images at full size and on a narrow screen after updating the editor.

The sample gallery on the overview uses three frames from `docs/images/gallery-dark.png`. When replacing that screenshot, check the crops in `.clips` in `site.css`. **Match all** highlights the one clip with both tags and **Match any** highlights all three.

Capture `gallery-light.png` and `gallery-dark.png` together with the same window size, text scale, filters and sample clips. The comparison overlays the two images at 1752 × 1050. Capture `gallery-split.png` for the [project README](../README.md#light-and-dark-themes) from the same view with the light theme on the left and the dark theme on the right, split at 876 pixels. Check that the thumbnails stay aligned when dragging the divider, including in the enlarged preview. Without JavaScript the page shows a split view and links to both screenshots.

## TikTok integration

The [TikTok walkthrough](https://dealnotedev.github.io/pam_punk_studio/tiktok/) covers Direct Post starting with Windows version 1.5.1. Public and private accounts can publish from Windows. Users choose an audience for each post from the [options TikTok returns for their account](https://developers.tiktok.com/docs/en/content-posting-api-reference-query-creator-info). Keep the [24-hour limits](https://developers.tiktok.com/docs/en/content-sharing-guidelines) for active creators and posts per account separate from the limit on pending drafts.

Windows [version 1.6.0](https://github.com/dealnotedev/pam_punk_studio/releases/tag/v1.6.0) added **Send as Draft** for public and private accounts. Users finish editing and publish from a TikTok Inbox notification. Connections made before this update need a new sign-in to grant upload access.

The overview includes a CSS crop preview using the gameplay area of `editor.png`. Check that framing when replacing the editor screenshot. Use a fictional account for the export panel screenshots in `docs/images/`. For the Direct Post example, show a public profile with **Everyone** selected manually.

Before releasing a connected build, check the download version and availability statements on the overview, guide, TikTok and support pages. Keep the [Privacy Policy](https://dealnotedev.github.io/pam_punk_studio/privacy/) and [Terms of Service](https://dealnotedev.github.io/pam_punk_studio/terms/) consistent with account permissions, posting, retention and deletion. Update the effective dates when these policies change.

Preserve the verified project URL prefix `https://dealnotedev.github.io/pam_punk_studio/` and the public TikTok verification file in `site/`. The build copies `tiktok*.txt` files to the output root. If the site moves, verify the new prefix and update the website and policy links in the Developer Portal. [TikTok URL verification](https://developers.tiktok.com/docs/en/getting-started-create-an-app)

Every build runs [the TikTok review checks](check-review.mjs) before GitHub Pages uploads the site. They cover the registered verification file, links from the homepage, walkthrough steps and screenshots, audience choices, posting limits, support and data requests. When TikTok availability changes, update the pages and their checks together. Keep the verification file in place after review.

Keep OAuth secrets, access tokens and refresh tokens off this static site. See the [TikTok integration plan](../docs/tiktok-direct-post.md) for the separate server responsibilities.
