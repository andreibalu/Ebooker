# Slice 11: Settings — Storage Breakdown, Shortcuts Explainer & Calmer Colors

## Goal
Answer the owner's Settings feedback (2026-12-04): calm the System card's colors, show which books make up "Downloaded audio", replace "Open Shortcuts" (which opened the Shortcuts app on nothing Unpaged-related) with an explanation of what the shortcuts are, and drop system blue from Settings, starting with the Buy me a coffee button. It should look and feel like a first-party Apple app in light and dark mode, at accessibility text sizes, with Button Shapes and at 320pt Display Zoom.

## Decisions (decision review: Opus 5.5 high of record, Gemini Neon high beside)
- **D1. Neutral permission status.** `SettingsDesign.systemGreen` is gone. Allowed = primary text behind a small secondary `checkmark` (hidden from VoiceOver); Off / Not asked = secondary text. No amber. The status line's accessibility label and value are unchanged.
- **D2. No system blue.** `SettingsPrimaryButton` (Buy me a coffee) is an amber fill with `SettingsDesign.onAmber` ink (~7:1), a dark spinner, reduced opacity when disabled, and press feedback from `SettingsPressButtonStyle` on `AppMotion.press`. `SettingsTextLinkButton`, `SettingsLegalLinks`, the Plus card's Manage Subscription link and the iCloud error row's Dismiss use primary ink (semibold, or underlined for the legal links), never amber text. The Plus card's amber buttons switch from white to `onAmber` ink. `systemBlue` is deleted.
- **D3. Downloaded audio breakdown.** The row pushes a read-only **Downloaded audio** page (large detent): the total, then one row per book with files on this iPhone (cover, title, author, source, size), largest first, then **Other files**. `DownloadedAudioStorage.scan` and `DownloadedAudioBreakdown.attribute` (`Utilities/SettingsEssentials.swift`) share the total's roots and size keys, so rows add up to the header. `ABSDownloads/<jobID>` staging and `<bookID>.json` manifests belong to the downloading book, marked "Downloading". `settings.storage` keeps its byte value.
- **D4. Shortcuts explainer.** No `ShortcutsLink` (it shows `CFBundleName`, "Pageless") and no `shortcuts://` button. The row lists Save Moment, Play Latest Book and Play a Book with their symbols and a Siri phrase each, plus one line on the Action Button.

## Decisions made while building
- **Source labels follow the Library filter.** The breakdown's source reads My Files / LibriVox / Audiobookshelf (`LibrarySourceFilter.source(of:)`), the words the Library's Source filter already uses, rather than introducing "Imported / Free".
- **iCloud audio.** A download from iCloud is copied into `Audiobooks/<folderName>` (`CloudAudioStore.finishDownload`), so it counts under its book with no extra root. The iCloud Drive container's own copies are left out: iOS keeps or evicts them. Recorded in `docs/ios/system-surfaces.md`.
- **Other files sits last** even when it is the largest, as iPhone Storage keeps system rows below the apps. Empty folders add no row.
- **Coffee screen.** Both cards fill the width (the intro card used to shrink to its text), and its fixed point sizes became text styles so the page follows Dynamic Type.

## Verification
- Unit: `PagelessTests/ServiceTests/DownloadedAudioBreakdownTests.swift` (folder match, ABS staging + manifest, merged book, unclaimed and orphan staging → Other, empty folders, a real-folder scan that sums to `totalBytes(in:)`).
- E2E: `e2e/tests/settings.e2e.ts` (explainer, neutral status, breakdown page and Other files row), `e2e/tests/accessibility-layout.e2e.ts` (System card and breakdown page at accessibility sizes).
- Hand-driven screenshots, light and dark: System card, Downloaded audio page, coffee screen, Plus card, one accessibility size.
