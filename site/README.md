# Pam Punk Studio website

Run `node site/build.mjs` from the repository root with Node.js 22. Open `build/site/index.html` locally. No package installation or Flutter build is needed. Run the same command after editing a page.

The build combines the HTML fragments in `site/pages/` with shared navigation and copies the app icon, screenshots, fonts and font license. The generated pages use relative URLs so that both a local preview and the GitHub Pages project path work. The download points to the latest stable `Release.zip` on GitHub. The preview switcher and image dialog are optional enhancements. The images remain accessible as links without JavaScript.

## Publish to GitHub Pages

Run [Publish website](https://github.com/dealnotedev/pam_punk_studio/actions/workflows/pages.yml) manually on `master`. The workflow builds in a clean checkout and publishes only `build/site/`. Check the [live site](https://dealnotedev.github.io/pam_punk_studio/), both policy links and the Windows download after deployment.

## TikTok integration

The [Direct Post walkthrough](https://dealnotedev.github.io/pam_punk_studio/tiktok/) describes the private test build. The overview includes a CSS crop preview using the gameplay area of `editor.png`. Check that framing when replacing the editor screenshot. Use a fictional account for the export panel screenshots in `docs/images/`.

Before releasing a connected build, check the download version and availability statements on the overview, guide, TikTok and support pages. Keep the [Privacy Policy](https://dealnotedev.github.io/pam_punk_studio/privacy/) and [Terms of Service](https://dealnotedev.github.io/pam_punk_studio/terms/) consistent with account permissions, posting, retention and deletion. Update the effective dates when these policies change.

Preserve the verified project URL prefix `https://dealnotedev.github.io/pam_punk_studio/` and the public TikTok verification file in `site/`. The build copies `tiktok*.txt` files to the output root. If the site moves, verify the new prefix and update the website and policy links in the Developer Portal. [TikTok URL verification](https://developers.tiktok.com/docs/en/getting-started-create-an-app)

Keep OAuth secrets, access tokens and refresh tokens off this static site. See the [Direct Post plan](../docs/tiktok-direct-post.md) for the separate server responsibilities.
