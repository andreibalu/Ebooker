# Slice 05 notes (temporary)

Decision review: Opus 5.5 `high`, 2026-11-28. Antigravity Neon review skipped: the owner ran this slice with "no antigravity agents".

## Decisions

1. **Settings.** New default-on key `welcomeBackCards` in a new `PlaybackSettingKey` enum beside `AISettingsKey` (`Models/PlaybackSettings.swift`). Toggle "Welcome-back cards" in Settings → Playback (`SettingsToggleRow`, id `settings.welcomeBackCards`). Off hides the whole card, AI included. `welcomeBackRecaps` stays in AI Features and gates only the AI recap inside the card; its caption becomes "Add an on-device recap to welcome-back cards", and it is disabled while cards are off. An earlier `welcomeBackRecaps = NO` does not hide the universal card. No migration.
2. **Resume.** One "Resume" button (`welcomeBack.resume`) calling `startPlaybackFromSavedProgress`, `dismiss()` first. Smart Rewind already rewinds the full On Resume interval after a 3-day break; no extra fixed 30 s. ABS: reconcile may adopt a newer server position, so the card can show a stale position for a book played on another client; accepted and documented.
3. **Eligibility.** Cards setting on, `!isFinished`, `isInActiveLibrary`, `progressListenedDuration >= 180`, saved progress track/time present, `lastPlayedAt` at least `returnInterval` ago (E2E override kept), not dismissed for this `lastPlayedAt`. Hidden for a streaming-only ABS book while offline. AI enrichment (and the cached recap) also needs the existing gate: iOS 26, `welcomeBackRecaps`, `useLocalAIFeatures`, Plus, model availability, `isDownloaded` (E2E hooks bypass as today).
4. **Content.** "Welcome back"; `welcomeBack.elapsed` "You last listened N day(s) ago" or "You last listened today"; `welcomeBack.headline` = AI headline when an AI recap shows, else "Where you left off"; `welcomeBack.position` = chapter title (from `player.chapters` only when the player has this book loaded, else the saved track's `displayTitle`) + "NN% · Xh Ym left" based on `progressListenedDuration`, remaining time speed-adjusted like library cards; `welcomeBack.moment` = latest moment at or before the saved position (by `createdAt`, ties by position), label + quoteLine or notes, 2 lines, hidden if none; `welcomeBack.text` only when an AI recap exists; `welcomeBack.loading` inline while AI loads. AI failure removes only the loading row. Never requests speech permission. One dismissal hides everything.
5. **AI opt-in.** In `AISettingsView`, false→true of `useLocalAIFeatures` with both `useSmartMomentNaming` and `useSmartSummary` false turns both on. `shortenSummary` stays off. No paywall copy change.
6. **Docs.** Universal card goes in `docs/ios/playback.md`; ai.md keeps the recap layer and fixes "a failed generation hides the card". support.md FAQ rewritten. ABS stale-position note in `audiobookshelf.md`. Privacy unchanged (local data only).
7. **Tests.** E2E-first. Unit test only for the moment-selection rule, written before the code.

## Core/UI

Decisions made while implementing, beyond the list above:

- **Card order.** Title and elapsed, headline, then the AI recap (or its loading row) right under its headline, then position, moment and the buttons.
- **Position text.** Uses `TimeFormatter.bookRemainingSummary` (the player's `player.bookRemaining` format: floored percent capped at 99, `< 1m left`), fed `progressListenedDuration` and `Audiobook.playbackRate`. Library cards show no remaining time, so this is the existing speed-adjusted "NN% · Xh Ym left" formatter. No summary when the book has no duration. An empty chapter title falls back to the track's `displayTitle`.
- **Moment.** An empty label shows "Saved moment". Quote and notes are trimmed; a blank quote falls through to notes. The picker is `WelcomeBackMomentPicker` (`Models/`), the only unit-tested piece.
- **Snapshot.** Position and moment are captured when `prepare` runs (task id: cards setting, AI gate, `lastPlayedAt`, `progressUpdatedAt`), not observed live.
- **Superseded runs.** A generation counter, bumped by every `prepare` and `dismiss`, stops an older AI load from writing text or clearing the newer run's loading row.
- **No Dynamic Type cap.** The card has no fixed geometry and scrolls with the detail view, so it grows with text size; at AX5 the buttons sit below the fold and need a scroll.
- **Settings row.** "Welcome-back cards" is the last row of the Playback card, after Skip Forward.

## E2E & Docs

Decisions and results, 2026-11-28 (`Unpaged e2e`, iPhone 18 Pro, iOS 27.0).

- New DEBUG hook `-e2e-welcome-streaming` seeds `E2E Streaming Book` (free LibriVox, not downloaded, two chapters at unreachable `127.0.0.1:9` URLs, saved 200 s, last played five days ago or `-e2e-welcome-days`). The ABS fixture book stays unused, because its reconcile talks to that port.
- `-e2e-reset-fixture` now also clears `welcomeBackCards` and the three AI Features toggles (`useLocalAIFeatures`, `useSmartMomentNaming`, `useSmartSummary`) through string keys, so a toggle changed in one test never reaches the next.
- The AI opt-in test lives in `purchases.e2e.ts` beside the Plus purchase helpers. It buys the trial through the local StoreKit sheet, opens AI Features from the Plus hub, taps the master toggle once and asserts naming and summary come on, then relaunches and asserts all three persist. It skips, with a stated reason, when the runtime reports no Apple Intelligence or the master toggle stays disabled. On this runtime it ran and passed.
- The fixture library opens on Favorites, so the streaming test taps the Library tab first.
- `docs/ios/playback.md` gained "Welcome-back card"; `ai.md` keeps the recap layer; `audiobookshelf.md` notes the stale position; `support.md` FAQ rewritten. The public support Gist is not updated here.

Rerun:

```sh
export E2E_SIMULATOR_UDID=E6A83627-2FF5-4EB6-B2EC-EDF23F1A3737 E2E_BUILD_DIR=/tmp/unpaged-e2e-build npm_config_cache=<scratch>/npm-cache
npm --prefix e2e run build:install
npm --prefix e2e test -- tests/welcome-back.e2e.ts
npm --prefix e2e test -- tests/purchases.e2e.ts --grep 'local AI features'
npm --prefix e2e test -- tests/accessibility-layout.e2e.ts
```

Results on the core commits `ba3541f` and `d909013`: `welcome-back.e2e.ts` 13 passed, 1 skipped (real-model opt-in); the AI opt-in test passed; `accessibility-layout.e2e.ts` 5 of 6, then the one failure (`iCloud screens`, a `Locate…` button below the fold) passed alone. Screenshots are in `/private/tmp/claude-501/unpaged-slice05-evidence/shots/`.
