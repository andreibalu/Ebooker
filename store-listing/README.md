# Localized App Store listing drafts

Drafts for the **next** App Store version go here, one file per locale. The current drafts follow 1.6.0 (live) for 1.6.1 and were started from App Store Connect text on 2026-10-18: `en-US.md`, `de-DE.md`, `es-ES.md`, `fr-FR.md`, `it.md` and `pt-BR.md`. `NOTES.md` explains the positioning and keyword choices behind them. App Store Connect holds the text of every submitted version.

Each locale needs a name and subtitle (app info localization) plus promotional text, keywords, What's New, and description (version localization). The app UI is English-only, so localized copy must not quote translated UI labels and should say the app is in English. App Store Connect remains the source of truth for availability and localized prices.

Limits: name and subtitle 30 characters, keywords 100, promotional text 170, description and What's New 4,000. Keywords are comma-separated with no spaces and repeat no word from the name or subtitle.

`node scripts/store-listing.mjs check` tests the drafts against these rules offline, `diff` compares them with App Store Connect, and `push <version>` uploads them (`docs/ios/release.md`). The support, marketing and privacy URLs come from `siteUrl` in `site/site.config.json`, not from the drafts.

Once a version ships, delete or refresh any draft here that it used, so this folder never describes a submitted version.

## Other marketing records

These describe things that live outside the binary and outlast a version. Keep them current rather than deleting them on release.

- `CUSTOM-PRODUCT-PAGE.md`: the Audiobookshelf custom product page, its id, URL, keywords and screenshots.
- `CAMPAIGN-LINKS.md`: App Store campaign links per channel.
