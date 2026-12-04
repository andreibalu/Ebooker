# Unpaged App Store screenshot generator

Reproducible Bun/Next.js release tooling for composing Unpaged marketing slides
and exporting App Store screenshots. Generator source lives in
`src/app/page.tsx`.

## Setup

From this directory:

```bash
bun install --frozen-lockfile
bun run check
```

`check` runs TypeScript validation and a production build. Run the local preview
with:

```bash
bun run dev
```

Open <http://localhost:3000>.

## Export

1. Choose an iPhone size in the toolbar.
2. Use `Export` on one reviewed slide. Use `Export All` only after every referenced
   capture has an approved, non-private input.
3. Keep downloaded PNGs outside the repository; browser exports are release
   outputs and are not source inputs.

Supported App Store screenshot sizes:

- 1320 × 2868 (6.9-inch)
- 1284 × 2778 (6.5-inch)
- 1206 × 2622 (6.3-inch)
- 1125 × 2436 (6.1-inch)

## Reviewed inputs

Reusable inputs belong under `public/`: the app icon, the iPhone mockup, and the English
captures under `public/screenshots/en/`. The page uses the `180-*` set (1.8.0). Do not add raw
device captures of a personal library, personal data, unclear-license assets, `.next`,
`node_modules`, or exported PNGs without review.

Before adding an asset, inspect its visual content, confirm its license/ownership,
and verify it contains no personal information. Keep source/config/lockfile
changes versioned; keep generated and private material ignored.

## Capturing the app screens

The `180-*` captures come from a Debug build on an iPhone 18 Pro Max simulator (iOS 27, 1320 ×
2868), named `Unpaged e2e shots`, with region `en_US` and the status bar fixed at 9:41. The
`-e2e-marketing` launch hook (`Pageless/App/E2EMarketingLibrary.swift`) seeds a public-domain
demo library: classics with chapters, moments with real quotes, a series and two weeks of
listening.

```sh
xcrun simctl status_bar <udid> override --time 9:41 --batteryState discharging --batteryLevel 100 --cellularBars 4 --wifiBars 3
xcrun simctl launch <udid> andreibaludev.Pageless -e2e-fixture -e2e-reset-fixture -e2e-marketing \
  -onboardingComplete YES -startOnFreeBooks NO -shelvesSource librivox
```

- Shelves needs the fake LibriVox feed, or it shows the offline banner: start
  `startFakeLibriVox({ port: 47299 })` from `e2e/support/fake-librivox.ts` (any port the E2E
  suite isn't using) and add `-e2e-online -e2e-librivox-feed http://127.0.0.1:47299/api/feed`.
- The Audiobookshelf screen signs in to `abs-demo/` (below).
- Export with `Export All` at 6.9", then flatten to RGB (`sips -s format jpeg`) before uploading.

## Audiobookshelf custom product page

`abs-demo/` holds a local demo Audiobookshelf server with a public-domain library and
generated covers, and `compose.mjs`, which frames raw captures into the custom product
page slides with headless Chrome. It needs only Node and Google Chrome, not this Next.js
app. `store-listing/CUSTOM-PRODUCT-PAGE.md` has the capture steps.

## Validation

```bash
bun install --frozen-lockfile
bun run typecheck
bun run check
bun run build
git diff -- screenshots/bun.lock
git status --short --ignored screenshots
```

`bun.lock` must remain unchanged during frozen validation. Use only approved
inputs when exporting release screenshots.
