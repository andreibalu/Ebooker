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

## Decision review

Opus 5.5 `high` (review of record) ran. The Antigravity Neon `high` review was skipped: the run
failed with "No capacity available for model gemini-4-neon-high" (503), so the Opus review stands
alone for this gate.

## Decisions taken (supersede the proposals above where they differ)

1. **Intent bridge.** A shared `@MainActor enum IntentBridge` (compiled into app + extension) holds
   optional async closures (`togglePlayback(target: Bool?)`, `saveMoment()`, `toggleSleepTimer()`),
   set in `AppDelegate.init` beside `AppDelegate.shared = self`. In the extension they stay nil and
   the intents do nothing (never queue a flag). Detection is by the bridge, not the bundle suffix.
   The play-latest logic moves out of `PagelessApp.handlePendingIntent` into one app-side engine
   that the flag path, `unpaged://resume` and the intents all call, choosing books with
   `LibraryBookVisibility`, not `isInActiveLibrary`. Before touching SwiftData, `perform()` checks
   `UIApplication.shared.isProtectedDataAvailable`; failures (locked device, book not downloaded,
   ABS offline, nothing to play) throw an error with a short message rather than silently no-op.
   `PlayLatestBookIntent` and the new `TogglePlaybackIntent` use `openAppWhenRun = false`.
2. **Controls.** `TogglePlaybackIntent: SetValueIntent, AudioPlaybackIntent` backs a
   `ControlWidgetToggle`; `value` is the target state. A thin `SaveMomentControlIntent:
   AudioPlaybackIntent` (shared file, calls the bridge) backs the Save Moment control;
   `SaveMomentIntent.swift` stays app-only. `SetSleepTimerIntent: AudioPlaybackIntent` (shared)
   cancels an active timer or arms `lastSleepTimerSeconds` (-1 = end of chapter); no-op error when
   nothing plays. The snapshot gains `isPlaying`, written unthrottled on every play/pause
   (including remote commands and interruptions) and written `false` at launch; the app calls
   `ControlCenter.shared.reloadAllControls()` and reloads the widget timeline then. Continue
   Listening's medium widget shows Pause while playing and runs `TogglePlaybackIntent`.
   Physical-iPhone check owed: log `Bundle.main.bundlePath` in each `perform()` and confirm app
   process from Control Center / Lock Screen with the app terminated, suspended and playing.
3. **`AudiobookEntity` + `PlayAudiobookIntent`** as proposed, plus `EntityStringQuery`; app-only.
   If an App Shortcut phrase takes the entity, call `updateAppShortcutParameters()` on library change.
4. **Terms of Use** → `https://andreibalu.github.io/Ebooker/terms/` (accepted). Privacy link
   unchanged in this slice.
5. **Spotlight.** On-device `CSSearchableIndex`. Reconcile, don't rebuild: index the current set
   (same unique id replaces), delete ids no longer present; skip unchanged items via an attribute
   hash kept in a local (non-synced) file or `UserDefaults`; `beginBatch`/`endBatch`. Thumbnails
   downscaled to ~180px. Reconcile on launch, on `scenePhase` active (throttled), on
   `ModelContext.didSave` / the existing CloudKit import observer (`AppDelegate`), debounced.
   Archiving a book deletes `moments.<bookUUID>`. No `contentURL`, no transcripts, no ABS server,
   username, item id, remote URL or file path in any attribute. A unit test of the attribute
   builder fails if any value contains `http`, `token` or a path.
6. **Routes.** `UnpagedRoute.book(UUID)` / `.moment(UUID)` (`unpaged://book/<uuid>`,
   `unpaged://moment/<uuid>`), resolved through `LibraryBookVisibility` with `existingModel`-safe
   lookups. Book → its `AudiobookDetailView`, no autoplay. Moment of a visible book → book detail
   with the moment highlighted; moment of an archived/hidden book → Library search sheet, Moments
   scope, filtered to it. Unknown ids → Library. Spotlight taps (`CSSearchableItemActionType`) map
   to the same routes through `router.pendingRoute`, so cold launches keep them.
7. **CarPlay.** Search: visible library via `LibrarySearch`, then the cached ABS browse items when
   connected, then LibriVox / free catalog; results already in the library collapse to the library
   row. Moments go through `SaveMomentAction.saveCurrentMoment`, keeping the `currentAudiobook`
   guard. Root tabs honor `startOnFreeBooks`; library rows get thumbnails (cover or
   `GeneratedCoverView.renderImage`).
8. **Download Live Activity hub.** One `@MainActor` owner of the activity, keyed by source;
   `DownloadActivityAggregation.aggregate` generalised over a small entry protocol; LibriVox and
   ABS managers report into the hub, and the activity ends only when every source is empty. ABS
   jobs map `completed.count / tracks.count`, failed on `error`, complete on finalize. No URL in
   `failureMessage`. Attributes contract unchanged. Unit test: LibriVox finishes while ABS runs →
   activity stays.
9. **Settings** as proposed; the Storage row is labelled "Downloaded audio" and also counts
   `Application Support/ABSDownloads` staging. Plus spec items: semantic Dynamic Type with caps for
   chrome, `.isSelected` on `HomeTabRow`, onboarding sync art iPhone-to-iPhone,
   `togglePlayPauseCommand` in `NowPlayingUpdater`.

## Layer 1 (system surfaces)

Decisions filling gaps:

- **Files.** Shared into the widget extension (explicit pbxproj Sources entries): `IntentBridge.swift`
  (bridge closures, `PlaybackIntentError`, `logProcess`), `ControlIntents.swift` (`TogglePlaybackIntent`,
  `SaveMomentControlIntent`, `SetSleepTimerIntent`) and the existing `PlayLatestBookIntent.swift`. App-only:
  `PlayLatestBookEngine`, `PlayAudiobookIntent` + `AudiobookEntity`. Controls live in
  `PagelessDownloadActivity/PlaybackControls.swift`, registered in `DownloadActivityWidgetBundle`.
- **Engine.** `AppDelegate.playLatestBook()` is the one entry (flag path, `unpaged://resume`, intents).
  Playing while already playing does nothing (the old flag path reloaded the book); a loaded paused
  latest book resumes with `play()`, any other loads via `startPlaybackFromSavedProgress`. Streaming
  books reuse `BookPlayAvailability.streamingReason` (offline, ABS disconnected) as the thrown message.
  The flag path swallows errors; intents surface them. Errors: locked, nothing to play, nothing playing.
- **Toggle semantics.** `TogglePlaybackIntent.value` is the requested state, so a stale control is a
  no-op, never an inversion. The medium widget passes `!isPlaying` from its entry for the same reason.
- **Sleep Timer control.** Cancels an active timer (minute or end of chapter). Otherwise arms
  `lastSleepTimerSeconds`, falling back to 15 minutes when unset, and throws "nothing playing" unless
  audio is playing (a timer on a paused book would start counting at the next Play). The control shows
  no on/off state: the snapshot carries only `isPlaying`.
- **Snapshot `isPlaying`.** `Bool?` in both copies (older files lack it). Written from
  `AudioPlayerManager.isPlaying`'s `didSet`, so interruptions, route loss and remote commands all
  count, with a 250 ms trailing coalesce so buffering flaps don't spend reload budget. `AppDelegate.init`
  publishes `false`. Each change rewrites the existing JSON in place and calls
  `WidgetCenter.reloadTimelines` + `ControlCenter.reloadAllControls()`.
- **Siri phrase.** `"Play \(\.$book) in \(.applicationName)"` and "Listen to …". `refresh(context:)` (called
  on every library mutation) calls `updateAppShortcutParameters()`. A phrase with only `.applicationName`
  keeps working beside it.
- **Wired from Layer 2:** `SpotlightIndexingService.shared.start(container:)` in `AppDelegate.init`;
  `.onContinueUserActivity(CSSearchableItemActionType)` on `PagelessRootView` calls
  `router.open(userActivity:)` (the router lives there, not in `PagelessApp`).
- **Tests.** `PlayLatestBookEngineTests`: book choice through `LibraryBookVisibility` (orphan and
  archived free book skipped, streaming allowed) and the toggle target table. No test for the
  controls, bridge or snapshot: they only run on device.

Physical-iPhone checks owed (none run; Simulator can't host Control Center / Lock Screen controls or a
background `AudioPlaybackIntent`):

1. Filter Console for subsystem `andreibaludev.Pageless`, category `intents`. Tap each control and the
   medium widget's Play with the app terminated, suspended and playing. `bundlePath` must end in
   `.app` and `hasBridge=true`; `.appex` means iOS ran it in the extension and nothing happened.
2. Terminated app: Play from the control starts audio without the app coming forward; the control
   flips to Pause and the widget shows Pause within a second or two.
3. Locked device before first unlock: Play shows "Unlock your iPhone to use Unpaged." and no crash.
4. Pause from AirPods/Lock Screen, a phone call and the sleep timer expiring all flip the control back.
5. Save Moment control saves at the playing position (with `momentBacktrackSeconds`) and a moment
   appears in the book; Sleep Timer control arms, then cancels on second tap.
6. Siri: "Play <book title> in Unpaged"; Shortcuts lists "Play Audiobook" with the book picker.
7. AirPods stem click / car play-pause key toggles playback (`togglePlayPauseCommand`).

## Layer 3 (CarPlay & downloads)

Decisions filling gaps:

- **CarPlay search & cache.** `CarPlaySearch.rank` (`Pageless/Services/CarPlaySearch.swift`) is a pure ranking function: visible library matches (from `LibraryBookVisibility` + `LibrarySearch.results`) first, then cached Audiobookshelf browse pages read directly from `Caches/Audiobookshelf/<sha256(baseURL\nusername)>/` via `CarPlayABSCache` (zero network calls), then legacy seed catalog, then local `LibriVoxBook` cache. Duplicates already in the library (`absItemID` / `catalogId`) collapse to the library row. Tapping an unadded ABS result fetches the expanded item and adds it as streaming via `AudiobookshelfLibraryService.addToLibrary`.
- **CarPlay moments, tab order & thumbnails.** `saveCarPlayMoment()` keeps the `audioPlayer.currentAudiobook != nil` guard and delegates to `SaveMomentAction.saveCurrentMoment`, dropping `"CarPlay N"`. `makeRootTemplate()` orders tabs via `LibraryTab.order(startOnFreeBooks:)` and `refreshLibraryTemplates()` references stored template properties rather than hardcoded indices. Library and library-search rows render 96pt thumbnails (cover data downscaled off-main-actor via `preparingThumbnail(of:)`, else `GeneratedCoverView.renderImage(title:side:)`) cached in `NSCache`.
- **Download Live Activity hub.** `DownloadLiveActivityHub` (`Pageless/Downloads/DownloadLiveActivityHub.swift`) is the single `@MainActor` owner of the activity keyed by `DownloadActivitySource` (`.librivox`, `.audiobookshelf`). `DownloadActivitySnapshot.aggregate` is generalized over `DownloadActivityEntry`; `LibriVoxDownloadRuntime` configures `DownloadLiveActivityHub.shared` and both `LibriVoxDownloadManager` and `ABSDownloadManager` report into it. `ABSDownloadManager.activityEntry(for:fraction:isComplete:)` maps `completed.count / tracks.count`, `.failed` on `error != nil` (sanitizing any URL, server host, or username out of `failureMessage`), and `.complete` for a 2s window on `finalize`. The activity ends only when every source is empty.
- **Tests.** `CarPlaySearchTests` (source ranking, duplicate collapsing, folded multi-word ABS matching) and `DownloadLiveActivityHubTests` (LibriVox finishing while ABS runs, ABS job-to-entry mapping, credential/URL sanitization).

Physical-device / CarPlay-simulator checks owed (cannot be exercised on standard iOS Simulator):

1. CarPlay simulator / head unit: verify tab order follows `startOnFreeBooks`, library rows populate thumbnails without stutter, voice search returns Library -> ABS -> LibriVox order with no duplicates, and Save Moment creates a chapter/timestamp-named moment.
2. Physical iPhone Lock Screen / Dynamic Island: start a LibriVox and an ABS download together, let LibriVox finish first, and confirm the Live Activity stays alive with ABS progress until ABS completes.

## Layer 2 (Spotlight & routes)

**Files.** `Pageless/Services/SpotlightEntry.swift` (pure attribute builder and
`SpotlightReconcilePlan`), `Pageless/Services/SpotlightIndexingService.swift`,
`Pageless/App/UnpagedRoute.swift` (`.book` / `.moment`, `init?(userActivity:)`,
`init?(spotlightIdentifier:)`, `UnpagedRouter.open(userActivity:)`, `UnpagedRouteDestination.resolve`),
`Pageless/Views/ContentView.swift`, `AudiobookDetailView.swift` (`highlightMomentID:`),
`LibrarySearchView.swift` (`focusMomentID:`), `MomentSearchView.swift`. Tests:
`PagelessTests/ServiceTests/SpotlightIndexingTests.swift`, `PagelessTests/UnpagedRouteContentTests.swift`.

**Durable rules for `docs/ios/system-surfaces.md`:**
- The index is a **named** `CSSearchableIndex(name: "Unpaged")`. `.default()` raises "Batching not
  supported" from `beginIndexBatch` and crashed the app at launch (found on the simulator, fixed in
  `eaafb80`).
- Each pass indexes `LibraryBookVisibility.visibleBooks` (no download-entry exception) and their
  moments. Unique ids `book.<uuid>` / `moment.<uuid>`, domains `books` / `moments.<bookUUID>`. The
  id → SHA-256 record of what was sent lives in `Caches/Spotlight/index-state.json`: local, never
  synced, never backed up. With no record (first run, purged Caches, a new `CFBundleVersion`) the pass
  deletes the whole index first and re-sends everything. A failed send deletes the record.
- The cover's change marker is its byte count, so a recrop to the identical size keeps the old
  thumbnail until the next rebuild. Accepted.
- Attributes are title, display name, description (author · series, or quote — note — book title),
  author and keywords (series, or book title), plus a 180px JPEG thumbnail (cover, else a generated cover).
  Never `contentURL`/`url`, transcripts, ABS ids, server URLs, tokens or file paths
  (`SpotlightEntry.attributeValues` is what the privacy test checks; add any new attribute there).
- Triggers: `start` runs one pass at once, then debounced (2 s) passes on `ModelContext.didSave` and
  finished CloudKit imports, and on `didBecomeActive` when no pass ran in the last 60 s. It skips
  while protected data is unavailable. A save during a pass queues exactly one more pass.
- Routes never autoplay. A visible book opens `AudiobookDetailView` (pushed with
  `navigationDestination(item:)` after `resetToLibraryRoot`). A moment of a visible book opens the
  book with the moments list expanded and filters cleared if they hid the moment. The list scrolls to
  the moment and outlines it in amber for about 4 s (`audiobookDetail.highlightedMoment`). A moment
  whose book is hidden (archived, cloud-only) opens the search sheet's Moments scope showing that one
  moment ("Saved Moment", "Show All"; `momentSearch.focused`). Typing or changing scope drops the
  focus, and the stored scope preference doesn't change. Unknown or deleted ids land on the Library.
  Content routes wait for `onboarding.isComplete` and are read with `initial: true`, so a cold
  launch keeps them.

**Verification.**
- Unit: `xcodebuild … test -parallel-testing-enabled NO -only-testing:PagelessTests/SpotlightIndexingTests
  -only-testing:PagelessTests/UnpagedRouteContentTests -only-testing:PagelessTests/UnpagedRouterImportTests`
  on `5B2A867C…` (iOS sim "Unpaged e2e s09-core"): 13/13 passed, both on Layer 2 alone and on
  `0d9ac7e` + `eaafb80`. A mutation (transcript added to the moment description) made
  `attributesCarryNoPrivateValues` fail as intended.
- Simulator, fixture `-e2e-fixture -e2e-reset-fixture -e2e-moment-search -onboardingComplete YES`,
  `xcrun simctl openurl`: book link → detail, no mini player; moment link → expanded list with the amber
  outline; moment of `E2E Missing Audio` → search sheet on that moment; zero UUID → Library tab. After
  the fix the log read "Spotlight reconciled: 12 indexed" (4 visible books + 8 moments; the hidden
  book's moment left out), and a relaunch with no changes sent nothing. Screenshots are outside the
  repo (`…/scratchpad/s10/l2/01-book-link.png`, `03-moment-highlight-2.png`, `04-hidden-moment-search.png`,
  `05-unknown-library.png`).
- Not run: a real Spotlight search and tap (`onContinueUserActivity`) on a simulator or device. The mapping
  is unit-tested and the route path is the same one `openurl` exercised.

**For the E2E layer to add** (I didn't edit `e2e/` or `E2EFixtures.swift`): a test that reads a fixture
book's id, then opens `unpaged://book/<id>`, `unpaged://moment/<id>` and an archived book's moment link,
accepting "Open" the way `resume-widget.e2e.ts` does. It asserts the detail title, that
`miniPlayer.title` is hidden, `audiobookDetail.highlightedMoment` and `momentSearch.focused`. Fixture ids
are random, so either add a DEBUG hook that writes the seeded ids to a file in the fixture folder, or
seed known UUIDs.

## Layer 4 (Settings & onboarding)

What shipped (`SettingsDesign.swift`, `SettingsView.swift`, `AISettingsView.swift`,
`ICloudSettingsView.swift`, `OnboardingScenes.swift`, `LegalURLs.swift`, new
`Utilities/SettingsEssentials.swift`, `e2e/tests/settings.e2e.ts`, `accessibility-layout.e2e.ts`):

- **Dynamic Type.** Every fixed `.system(size:)` in the four Settings files is now a semantic style
  (11 → `caption2`, 12 → `caption`, 13 → `footnote`, 14/15 → `subheadline`, 16 → `callout`,
  section title 20 → `title3`, sheet title 26 → `title`, subview title 18 → `headline`).
  `SettingsDesign.displayFont` stays for its other callers (Plus card, coffee page). Caps on fixed
  geometry: sheet header `...xxxLarge` (one row: title, back, Done), section headers `...accessibility1`
  (also `.isHeader`), the Open To / Appearance pills `...xxxLarge` with `lineLimit(1)`, glyphs in
  44pt circles `...xLarge`, the iCloud checkmark in its 18pt circle `...large`. Legal links stack
  through `ViewThatFits`. `HomeTabRow` segments carry `.isSelected`.
- **System section** ("Shortcuts & storage.") sits after Plus, before Support, so the iCloud and
  Plus rows keep their place. Rows use `SettingsAdaptiveRow`: icon + label beside the value or
  button, stacked at accessibility sizes, trailing content never truncates.
  - Shortcuts & Action Button: note names Save Moment and Play Latest Book; an "Open Shortcuts"
    pill opens `shortcuts://` (`settings.shortcuts.link`). **Deviation:** not `ShortcutsLink`,
    whose system label reads "Pageless shortcuts" (it uses `CFBundleName`), breaking the Unpaged
    copy rule. If `CFBundleName` ever becomes Unpaged, `ShortcutsLink` can come back.
  - Permissions: Microphone and Speech Recognition as Allowed / Off / Not asked
    (`PermissionDisplayState`), re-read on appear and on `scenePhase` active; never prompts;
    "Open Settings" opens `UIApplication.openSettingsURLString`. Ids
    `settings.permissions.microphone|speech|openSettings` (status in the accessibility value).
  - Downloaded audio: `DownloadedAudioStorage.totalBytes()` (`@concurrent`, allocated size of
    `Application Support/Audiobooks` + `ABSDownloads`), `ByteCountFormatter` `.file`, "None" at
    zero. Id `settings.storage`, value in the accessibility value.
- **Inline pickers** (On Resume, Skip, Default Speed…) stack their value under the title at
  accessibility sizes; at default size they lay out exactly as before.
- **About:** Support (`LegalURLs.support`, `/support/`), Privacy, Terms (now `/terms/`), then
  "Unpaged <CFBundleShortVersionString> (<CFBundleVersion>)" (`settings.version`).
- **Onboarding iCloud scene:** two iPhone glyphs ("This iPhone", "Another iPhone", with a Dynamic
  Island mark) replace iPhone/iPad/Mac; sub reads "Pick up on another iPhone…", the on-state
  caption "…syncs across your iPhones." The sub-line ("Pick up on any iPhone, right where you
  stopped.") stays one line like the original, so the scene height is unchanged.
- **Test consequences:** at accessibility-XXXL the Settings page is ~19 screens, past
  `scrollUntilVisible`'s budget, so the iCloud a11y tests `dragUntilVisible` to `settings.icloud`,
  and to the iCloud page's audio switch (now below its label). The onboarding step of that test
  waits for the iCloud toggle instead of swiping: the swipe raced the toggle's reveal and paged to
  the Done scene, on the base build `bcc5340` as well (1 of 2 runs failed there).

Docs owed at fold time: `docs/ios/onboarding.md` (sync art), `support.md` (version line now
real, Permissions row, Downloaded audio), AGENTS.md "Large text" note about Settings caps.

Verification: `xcodebuild … build` of the shared tree at `a82df05` (all layers) succeeded once
the other layers' errors were fixed. E2E ran on an isolated worktree build (base `bcc5340` + Layer 4 commits only), because
the shared tree failed in Layer 2/3 files (`CarPlayCoordinator.swift`, `DownloadLiveActivityHub.swift`)
earlier in this run; no compile error in Layer 4 files in either build. Simulator `Unpaged e2e`
(iPhone 18 Pro, iOS 27). Evidence: `scratchpad/s10/l4/` (screenshots, `e2e-final.log`, `report.json`).
Final run: `tests/settings.e2e.ts` + `tests/accessibility-layout.e2e.ts`, 16/16 passed (worktree
build at Layer 4 HEAD `44769f4`). Not run: the full E2E suite; anything on a physical iPhone.

## Review round 1 fixes

PR #120 review findings F1–F5, fixed in this order. Durable rules for `docs/ios/system-surfaces.md`
and `docs/ios/free-books.md` at fold time.

- **F1, background intent launch.** An `AudioPlaybackIntent` with `openAppWhenRun = false` launches a
  terminated app with no scene, so `ContentView.onAppear` never ran and the player had no
  `modelContext`: `PlaybackPersistence` saved nothing and skip/resume intervals ignored Settings.
  `AppDelegate.init` now calls `AudioPlayerManager.configureFromStorage(modelContext:)` (new, in
  `PlaybackSettings.swift`, with `StoredPlaybackDefaults.read`) before `installIntentBridge()`.
  CarPlay uses the same helper (its private copy is gone). `ContentView`'s `configure` and
  `applyPlaybackDefaults` stay: they are idempotent and run with the live `@AppStorage` values, and
  its `onChange` handlers still apply every later change. Verified by build and reasoning only: a
  background `AudioPlaybackIntent` launch can't run on a Simulator. Physical-iPhone check (add to the
  list above): with the app terminated, play from a control, pause, relaunch: the book's progress
  and a reading session are saved, and a changed skip interval applies to the lock-screen buttons.
- **F2, Spotlight on every save.** `ModelContext.didSave` goes through `SpotlightSaveFilter`: a pass is
  scheduled only for an insert or delete of an `Audiobook` or `Moment`, or an update (of a book,
  moment or one of its tracks) whose entry hash, or whether it is visible, differs from the record of
  what Spotlight holds (`knownHashes`, loaded at `start`, refreshed after each pass). Progress,
  `lastPlayedAt` and `ReadingSession` inserts match none of these. Trade-off, accepted:
  `isDownloaded` lives in `DeviceDownloadState`, not in SwiftData, so a flip with no model change
  (for example an own book whose files vanish) is seen at the next foreground (60 s throttle), CloudKit
  import, or relevant save. Track updates count because a finished download rewrites `storedFileName`.
  An unreadable save or `invalidatedAllIdentifiers` counts as relevant.
- **F3, launch cost.** The launch pass waits 5 s (`launchDelay`); a save in that window doesn't
  pull it forward. Cover bytes are captured on the main actor and decoded, downscaled and JPEG-encoded
  in a `@concurrent` function; generated fallback covers (`ImageRenderer`, main-actor only) render
  in chunks of 6 with `Task.yield()`. A record from an older `CFBundleVersion` no longer wipes the
  index: `SpotlightReconcilePlan.make(…, resendAll: true)` re-sends every current id over itself and
  still deletes ids that left. With no record at all (first run, purged Caches) the pass still calls
  `deleteAllSearchableItems` first, since nothing is known.
- **F4, stale ABS failure.** `ABSDownloadManager.activityEntries` leaves out a job whose `error` was
  restored from the manifest; only failures raised this launch (`jobsFailedThisSession`) reach the
  hub, so an old failure can't outrank a later `.complete` and pin the activity. A retried job
  (error cleared) is reported again. The job still shows its failure and Retry in the app.
- **F5, ABS progress gate.** `lastReportedFractions[bookID]` holds the last value handed to the
  activity; `shouldReportFraction(next:lastReported:)` opens at 2 points past it, or at the end of
  the track once. Cleared on start, retry, cancel, track completion and finalize.
- **Tests.** `SpotlightIndexingTests` (save filter: progress ignored, rename/archive/moment
  insert/delete caught, hidden-book progress ignored then unarchive caught; build change re-sends
  without wiping) and `DownloadLiveActivityHubTests` (restored failure + LibriVox completion ends
  the activity; session failure and retried job still report; the progress gate).
