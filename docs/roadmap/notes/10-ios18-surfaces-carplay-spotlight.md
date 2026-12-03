# Slice 10 notes: iOS 18 surfaces, CarPlay, Spotlight, Settings

Temporary. Fold durable rules into `docs/ios/*.md` before merge, then delete.

## Proposed decisions (orchestrator, before decision review)

1. **Silent playback intents run in the app process.** Add `TogglePlaybackIntent: AudioPlaybackIntent`
   compiled into both the app and the widget extension, `openAppWhenRun = false`. iOS runs an
   `AudioPlaybackIntent` that is a member of the app target in the app's process, launching it in
   the background when terminated. `perform()` resumes the loaded book or loads the most recently
   played active book through `AudioPlayerManager`, or pauses. If `perform()` ever finds itself
   outside the app process (bundle is `.appex`), it does nothing rather than queue a flag, because a
   queued play would start audio at a surprise moment later (same rule as `SaveMomentIntent`).
   `PlayLatestBookIntent` gets the same in-process engine and `openAppWhenRun = false`; the
   `intent.playLatestBook` flag path stays only for `unpaged://resume`.
   *Rejected:* keeping `openAppWhenRun = true` (foregrounds the app on every widget tap), and a
   widget-process flag with a Darwin notification (does nothing when the app is terminated).
2. **Controls.** Three iOS 18 `ControlWidget`s in the widget bundle: a Play/Pause
   `ControlWidgetToggle` whose state comes from an `isPlaying` field added to the Continue Listening
   snapshot (both copies of the snapshot type change together; the app calls
   `ControlCenter.shared.reloadAllControls()` on play/pause), a Save Moment button
   (`SaveMomentIntent`, which must then compile into the extension too, with an out-of-process no-op
   like 1), and a Sleep Timer button (`SetSleepTimerIntent`: cancels an active timer, else arms the
   last-used timer from slice 04; does nothing when nothing is playing).
   Continue Listening's medium widget shows Pause while playing and runs `TogglePlaybackIntent`.
   *Rejected:* a parameterised sleep-timer control (no configuration UI is worth it here).
3. **`AudiobookEntity` + `PlayAudiobookIntent`.** Entity over visible library books
   (`LibraryBookVisibility`), id = `Audiobook.id` UUID, display title + author only. App-only.
4. **Terms of Use.** App Store Connect has a **custom EULA** set (`endUserLicenseAgreement` points
   at the EULA Gist `618f7a57…`), so the in-app Apple `stdeula` link is wrong. `LegalURLs.termsOfUse`
   becomes the site's `/terms/` page (`https://andreibalu.github.io/Ebooker/terms/`), which renders
   `EULA.md` and is what every store listing links. *Rejected:* keeping `stdeula` (contradicts the
   app's actual license); linking the Gist (privacy uses a Gist today, but the store listing and
   `support.md` point readers to the site).
5. **Spotlight privacy and lifecycle.** `CSSearchableIndex.default()` (on-device, never synced).
   Index exactly the Library-visible books (`LibraryBookVisibility`) with title, author, narrator,
   series and cover thumbnail; and moments of those books with label, quote, note and book title.
   Never index transcripts, Audiobookshelf server URLs, item ids, tokens, file paths or remote track
   URLs. Unique ids `book.<uuid>` / `moment.<uuid>`, domain ids `books` / `moments.<bookUUID>`.
   Reconcile on launch (and on `scenePhase` active, throttled) by rebuilding from SwiftData
   (delete-all-in-domain then re-index; cheap at library scale), plus targeted updates on add,
   delete, archive, rename and moment save/delete. No in-app toggle: iOS Settings → Unpaged →
   Search already lets the user hide app content. *Rejected:* an in-app "Show in Spotlight" toggle.
6. **Routes.** `unpaged://book/<uuid>` opens that book's `AudiobookDetailView` on the Library tab
   (no autoplay); `unpaged://moment/<uuid>` opens its book's detail with the moments list expanded
   and the moment highlighted, no autoplay. Unknown or hidden ids land on the Library with no error.
   Spotlight taps arrive as `CSSearchableItemActionType` and are mapped to the same routes.
7. **CarPlay search order.** Library-visible books (title/author/series via `LibrarySearch`
   matching) first, then cached Audiobookshelf browse items when a server is connected, then
   LibriVox / free catalog. Duplicates (an ABS or LibriVox result already in the library) collapse
   to the library row. CarPlay moments go through `SaveMomentAction.saveCurrentMoment`.
8. **ABS downloads in the Live Activity.** No change to `DownloadActivityAttributes` (the contract
   stays); `ABSDownloadManager` reports its jobs into the same aggregation as LibriVox, so one
   activity shows the combined progress.
9. **Settings essentials.** Storage row sums the `Application Support/Audiobooks` folder (covers
   every source's downloaded audio) off the main actor. Permissions row shows Microphone and Speech
   status read-only with a link to iOS Settings; it never prompts (onboarding owns prompts). About
   footer shows `CFBundleShortVersionString (CFBundleVersion)` and a Support link to the site's
   `/support/`. Shortcuts row uses `ShortcutsLink`.
