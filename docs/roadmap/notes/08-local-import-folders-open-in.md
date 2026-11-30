# Slice 08 notes: Frictionless Local Import

Temporary. Fold durable rules into `docs/ios/library.md` (import section) before merge, then delete.

## Decisions (after review: Opus 5.5 `high` of record + second Opus 5.5 `high` standing in for Neon)

1. **Document types.** One `CFBundleDocumentTypes` entry: `CFBundleTypeName = "Audio"`, `CFBundleTypeRole = Viewer`,
   `LSHandlerRank = Alternate`, `LSItemContentTypes = [public.audio]`; plus `LSSupportsOpeningDocumentsInPlace = true`.
   No `UTImportedTypeDeclarations`: `.m4b` is the system type `com.apple.protected-mpeg-4-audio-b` (conforms to
   `public.audio`; confirm on the iOS Simulator). `public.audio` also admits `.aax` and other formats AVFoundation can't
   read: those fail with "Unpaged can't play <file>. Its format isn't supported." (new `LibraryImportError.unsupportedFormat`),
   not "could not be accessed". `plutil -lint Info.plist` passes.
2. **Never mutate originals; app-owned Inbox copies are ours.** SwiftUI `onOpenURL` doesn't expose `openInPlace`, so the
   only signal is the path: a URL whose symlink-resolved path is inside the app's `Documents/Inbox` or
   `tmp/*-Inbox` is app-owned (`AppInbox.isAppOwned`). App-owned files are copied (not moved, so a retry after a failed
   copy still works) and deleted when the flow ends for any reason (committed, failed, cancelled, refused, tracks removed
   in the sheet). At launch `AppInbox.sweep()` deletes leftovers older than ten minutes (added-to-directory date, creation
   date as fallback), never one the router or an import holds (`AppInbox.protect`; review round 1). Non-owned URLs are never written.
3. **Open In routing.** Security-scoped URLs stay out of the `Equatable` route enum. `UnpagedRouter.receiveFile(_:)`
   starts access immediately and appends to a pending `ImportHandoff`; a trailing debounce (~0.4 s, restarted per URL)
   closes the batch and publishes `router.pendingImportHandoff`. `ContentView` drains it with `router.takeImportHandoff()`
   on change of the handoff *and* of `onboarding.isComplete` (after the home-tab assignment), only when onboarding is
   complete. Draining closes the player, the search sheet, Settings, Plus hub, ABS connect, the system file picker,
   edit/list sheets, pops the stack and selects the Library (`.allBooks`) tab, then calls
   `viewModel.receiveHandoff(_:modelContext:)`. If an import flow is active (any phase but `.idle`) the handoff is refused:
   access released, its Inbox copies deleted, alert "Finish the current import first".
4. **Folder import.** `.fileImporter` allows `[.audio, .folder]`. Enumeration runs off the main actor and includes hidden
   files so iCloud stubs (`.Name.mp3.icloud`) are mapped back to `Name.mp3`; then hidden names, packages, `__MACOSX`,
   `.DS_Store` are dropped; kept files have an extension whose `UTType` conforms to `.audio`. Sort: relative path
   compared component by component with `localizedStandardCompare`. Several picked items: concatenated in natural order of
   their top-level names. Cap: 500 audio files per import (alert above it). Each file gets an `NSFileCoordinator`
   coordinated read before metadata/fingerprinting, which downloads it from any File Provider; failure names the file.
   Prepare shows progress ("Preparing 3 of 120…") with Cancel. In folder mode an unreadable/unsupported file is skipped and
   counted (`skippedFileCount`, sheet shows "N files skipped"); explicitly picked files keep failing the whole import.
   Title fallback (no single shared album tag): the folder's display name when exactly one folder was picked.
   When a folder yields duplicate track titles (`01` in Disc 1 and Disc 2), the title is prefixed with its subfolder
   ("Disc 2 · 01"). No folder-image cover (`cover.jpg`) this slice. Empty folder → existing "Choose at least one audio file".
5. **Security-scoped lifetime and phases.** `LibraryViewModel` owns one `ImportSession` (accessed URLs, app-owned Inbox
   URLs, the prepare/copy task handle) and an `importPhase` enum: `.idle`, `.preparing(completed:total:)`, `.reviewing`,
   `.copying(fraction:completedTracks:totalTracks:)`, `.committing`. A new selection while not `.idle` is refused (picker
   button disabled; Open In refused per 3) — never overwrites the held access. Release happens in exactly one place,
   `finishSession()`, called only after any running task has been cancelled **and awaited**. The sheet's `onDismiss` calls
   `cancelImport()` (cancel → await → rollback → release), not a direct release. Child URLs of an accessed directory are
   covered by the directory's process-wide access; per-file start/stop calls on them are balanced no-ops.
6. **Track editing.** Sheet edits a local copy: `onMove`, `onDelete` (EditButton in the section header), live file count
   and length, Save disabled at 0 tracks. Stored names and `orderIndex` follow the edited order. Duplicate check runs on
   the edited list at Save and again on main right before insert (CloudKit may have synced a match during the copy).
   The orphan-restore match stays decided before the sheet on the full selection.
7. **Cover picker.** Sheet always shows a cover: picked > embedded > `GeneratedCoverView(title:)`. Tap → `PhotosPicker`
   → `CoverCropView`, downscaled/JPEG-encoded the same way as `AudiobookDetailView`; "Use Original Cover" clears the pick.
   Only picked or embedded data is stored; the generated cover never is. No permission needed.
8. **Async staging.** The project defaults to `MainActor` isolation (`SWIFT_DEFAULT_ACTOR_ISOLATION`), so the worker is a
   `nonisolated` async function taking only values: `[(source: URL, destination: URL)]` inside the transaction's staging
   folder, plus a `@Sendable` progress closure and a `@Sendable` copy seam for tests. It copies with `FileHandle` in 4 MB
   chunks, checking `Task.isCancelled` per chunk (instant Cancel, byte progress). `LibraryMutationTransaction` stays on
   main. Failure/cancel during the copy rolls back **only the transaction** (no `modelContext.rollback()`, which would
   discard unrelated unsaved edits). After the copy: re-check duplicate, then insert + promote + save + commit with no
   `await` in between. The copy runs inside `UIApplication.beginBackgroundTask`; its expiration cancels and rolls back and
   the sheet says "Import was interrupted. Tap Save to try again." Startup sweep: `LibraryMutationTransaction` removes
   uncommitted transaction folders that have staging but no `backup*` folder (an interrupted import), alongside
   `retryCommittedCleanup`. Sheet: determinate `ProgressView` + "Importing 3 of 12…"; Cancel works while copying;
   interactive dismiss disabled while copying (Cancel button is the way out).
9. **Out of scope, recorded as known limitations.** `OrphanRestoreService.adopt` (restore match, now reachable from folders
   and Open In) and the iCloud Library "Locate…" importer keep their synchronous copy and files-only picker: a very large
   restore still blocks the UI while copying. No `BGContinuedProcessingTask`. Android parity ships separately.
10. **Public docs.** `support.md`: rewrite the iOS import answer (folders, natural order, reorder/remove, cover, Open In /
    share sheet / AirDrop, originals never changed, keep Unpaged open or audio playing until it finishes).
    `privacy-policy.md`: import sources gain the share sheet and AirDrop; update its Gist after merge. EULA unchanged.
    No `NS*UsageDescription` changes.

## Cross-layer API (code against these names; the owning layer commits them)

Core (`Pageless/Services/`, `Pageless/ViewModels/LibraryViewModel.swift`):
- `struct ImportHandoff: Sendable { var urls: [URL]; var accessedURLs: [URL]; var inboxURLs: [URL] }` (`Services/ImportHandoff.swift`)
- `enum AppInbox { static func isAppOwned(_ url: URL) -> Bool; static func sweep() }` (same file)
- `LibraryMutationTransaction.sweepInterruptedTransactions(rootURL:)` (static; called at launch)
- `enum ImportPhase: Equatable { case idle, preparing(completed: Int, total: Int), reviewing, copying(fraction: Double, completedTracks: Int, totalTracks: Int), committing }`
- `PendingImportSelection` gains `skippedFileCount: Int` and `folderName: String?`.
- `LibraryViewModel`: `importPhase`, `isImportFlowActive`, `handleImportSelection(_:modelContext:)` (picker, files or folders),
  `receiveHandoff(_:modelContext:)`, `cancelPreparation()`,
  `importAudiobook(_ pending:, tracks: [TrackImportPreview], title:, author:, coverArtData: Data?, modelContext:) async throws`,
  `cancelImport() async`.
- `LibraryImportService.importAudiobook(from:tracks:title:author:coverArtData:modelContext:mutationEnvironment:progress:) async throws`.

System (`Info.plist`, `Pageless/App/`): `UnpagedRouter.receiveFile(_ url: URL)`, `var pendingImportHandoff: ImportHandoff?`,
`func takeImportHandoff() -> ImportHandoff?`; `onOpenURL` sends `file://` URLs there; launch calls the two sweeps;
DEBUG `-e2e-open-in <name>[,<name>…]` feeds fixture-directory files into `router.receiveFile` at launch.

UI (`ImportAudiobookSheet.swift`, `ContentView.swift`): picker types, handoff draining (3), sheet per 6–8.

## System layer (Info.plist, router, launch)

Committed on `feat/08-local-import-folders-open-in`: `Info.plist`, `UnpagedRouter`, `PagelessRootView.onOpenURL`,
`AppDelegate`, the DEBUG `-e2e-open-in` hook (`E2EFixtures.openInFiles()`), `e2e/README.md`, and
`PagelessTests/UnpagedRouterImportTests.swift` (4 tests: one handoff per burst with a restarted debounce, access/Inbox
bookkeeping, a second burst appending before drain, the same file twice kept once).

- **Type check (iOS 27.2 Simulator, `UTType(filenameExtension:)`).** `m4b` is `com.apple.protected-mpeg-4-audio-b`, conforms
  to `.audio`. Also conform: `m4a`, `mp3`, `aac`, `flac`, `wav`, and `aax` (`com.audible.aax-audiobook`, so it is offered
  and fails with the unsupported-format message). `opus` and `ogg` are dynamic types that do **not** conform, so Files
  won't offer them and a folder scan drops them. The built app's Info.plist carries `CFBundleDocumentTypes` and
  `LSSupportsOpeningDocumentsInPlace = true`.
- **API as committed.**
  `UnpagedRouter.init(importDebounce: Duration = .milliseconds(400), startAccess:, isAppOwnedInboxFile:)` (the closures
  default to `startAccessingSecurityScopedResource` and `AppInbox.isAppOwned`; tests pass fakes),
  `receiveFile(_:)`, `private(set) var pendingImportHandoff: ImportHandoff?`, `takeImportHandoff() -> ImportHandoff?`,
  `sweepLeftoverInboxFiles()` (was `hasReceivedFile` and `sweepLeftoverInboxFiles(afterGrace:) async` before round 1).
  Access is recorded in `accessedURLs` only when `startAccess` returned true; Inbox URLs go to `inboxURLs`. A URL already
  held (building or pending) is ignored, so one file is never accessed or imported twice. A later burst before a drain
  appends to the pending handoff.
- **Launch sweeps.** `LibraryMutationTransaction.sweepInterruptedTransactions(rootURL: defaultAudiobooksRoot())` runs in
  `AppDelegate.init`, after the container and before any UI. **`AppInbox.sweep()` can't run there**: on a cold launch
  through Open In, iOS has already copied the file into `Documents/Inbox`, and `onOpenURL` delivers it after
  `AppDelegate.init`. Original choice: `PagelessRootView` waited 2 s and skipped the sweep when the router had received a
  file. Review round 1 replaced that: the sweep runs at once from `.task` and deletes only entries more than ten minutes
  old that no flow or router holds, so a late delivery (or a resume from suspension) can't lose its copy; see "Review
  round 1 fixes".
- **DEBUG hook.** `-e2e-open-in a.m4b,b.m4b` (names resolve in the `E2EFixtures` folder, last path component only) calls
  `receiveFile` once per launch from a root-view `.task`, only when `-e2e-fixture` is set. Fixture files are not in an
  app Inbox, so they model the open-in-place case.
- **Verified here.** Built with `generic/platform=iOS Simulator` against a throwaway worktree that stubbed Core's
  `ImportHandoff`, `AppInbox` and `sweepInterruptedTransactions` (Core hadn't committed them); the build and the 4 router
  tests passed on `iPhone 16` (iOS 27.2). **Not run:** a build against Core's real types, the cold-launch Open In E2E,
  and a physical Open In from Files, the share sheet or AirDrop.

## Provider notes

- Antigravity (Gemini Neon) hit its individual quota during the decision review (resets in about 70 hours).
  Its side-by-side review ran instead on a second Opus 5.5 `high`. The Gmail Claude account then hit its weekly
  limit (resets 23:00 Bucharest), so that review and the rest of the slice run on the Yahoo account. Antigravity
  roles in this slice go to Claude until the quota resets.

## Core layer (Sonnet 5.5 implementer)

### Failure list (written before the tests and the code)

Selection expansion (`ImportSelectionExpander`, pure, tested with temp directories):
1. Nested discs come out in per-component natural order: `Disc 1/01`, `Disc 2/01`, `Disc 2/10`, not string order.
2. `Chapter 2` sorts before `Chapter 10`, at file and at folder level.
3. `.DS_Store`, other hidden files and folders, `__MACOSX/`, packages and non-audio files (`.txt`) never appear.
4. An iCloud stub `.Chapter 3.mp3.icloud` maps to `Chapter 3.mp3` (the real URL, not the stub); a hidden stub does not appear.
5. Several picked items (folder plus loose files) concatenate in natural order of their top-level names.
6. 500 audio files pass, 501 throw `tooManyFiles`; junk-only or empty folders throw `noAudioFiles`.
7. Title fallback: exactly one picked folder gives `folderName`; two folders or only files give nil; a shared album tag still wins.
8. Duplicate track titles in subfolders get the subfolder prefix ("Disc 2 · 01"); with no duplicates titles stay untouched.
9. Folder mode skips an unplayable file and counts it; an explicitly picked unplayable file throws `unsupportedFormat`.

App Inbox (`AppInbox`):
10. `/private/var/...` and `/var/...` spellings of the same path both count as inside the Inbox; `tmp/<id>-Inbox` counts; the Inbox directory itself, a sibling directory and a `..` escape do not.
11. `sweep` empties the Inbox directories and keeps unrelated files; `delete` removes only app-owned URLs.

Transactions (`LibraryMutationTransaction`):
12. Startup sweep removes an uncommitted transaction that holds staging only, keeps one with a `backup*` folder, keeps a committed one for the existing cleanup, and keeps one whose staging was already promoted.

Copy and commit (`ImportCopyWorker`, `LibraryImportService.importAudiobook` async):
13. The copy runs off the main thread (asserted inside the copy seam).
14. A cancel between chunks of one file stops the copy, rolls back staging, leaves no transaction folder and no book.
15. A copy failure rolls back the transaction only: an unrelated unsaved model change in the same context survives.
16. Progress is monotonic, ends at 1.0 with every track counted, and never goes out of range for zero-byte files.
17. Background-task expiration cancels the copy, rolls back and surfaces `interrupted`; the background task is ended on every path (success, failure, cancel, expiry).
18. A duplicate that appears while the copy runs (a CloudKit merge) is caught by the re-check after the copy: no book added, staging gone, `alreadyInLibrary`.
19. Edited track lists (reorder, removal) give stored names, `orderIndex`, duration and cover data that follow the edited list; zero tracks throws.

View model:
20. Phases: `.idle` to `.preparing` to `.reviewing` for a picked folder of real WAVs; a second selection while not idle is refused without touching held access.
21. `receiveHandoff` while busy releases the handoff's access, deletes its Inbox copies and alerts; while idle it prepares like the picker.
22. `cancelImport` during a copy cancels, awaits, rolls back and releases access once; app-owned Inbox files are deleted at the end of every flow, files outside it never.

### Files (Core)

- New: `Services/ImportSelectionExpander.swift` (expansion, order, title disambiguation, coordinated read `ImportFileAccess`), `Services/ImportCopyWorker.swift`, `Services/ImportHandoff.swift` (`ImportHandoff`, `AppInbox`).
- Changed: `Services/LibraryImportService.swift` (async import, folder-aware `prepareImport`, new errors), `Services/LibraryMutationTransaction.swift` (`stagingDestination(named:)`, `sweepInterruptedTransactions`), `ViewModels/LibraryViewModel.swift`.
- Tests: `ImportSelectionExpanderTests`, `AppInboxTests`, `InterruptedTransactionSweepTests`, `ImportCopyAndCommitTests`, `LibraryImportPrepareTests`, `LibraryViewModelImportFlowTests`, plus `ImportTestSupport` (WAV generator, un-edited import shorthand). `LibraryImportMutationTests`, `LibraryImportFingerprintTests` and `LibraryViewModelTests` moved to the async API.

### Public API as committed

- `LibraryImportService.prepareImport(from:progress:) async throws -> PendingImportSelection` (`progress: @MainActor (completed, total) -> Void`, defaulted; `CloudLibraryView`'s `prepareImport(from:)` still compiles and now accepts folders).
- `LibraryImportService.importAudiobook(from:tracks:title:author:coverArtData:modelContext:mutationEnvironment:progress:backgroundTask:copy:) async throws -> Audiobook`. `progress` is `@Sendable (fraction, completedTracks, totalTracks)`; `backgroundTask` and `copy` are test seams.
- `LibraryImportError` gains `unsupportedFormat(URL)`, `tooManyFiles(limit:)`, `interrupted` (its text is "Import was interrupted. Tap Save to try again."). The sync `importAudiobook(from:title:author:modelContext:…)` is gone; no production caller used it.
- `PendingImportSelection.skippedFileCount`, `.folderName` (both defaulted in the memberwise init).
- `ImportPhase` (as in Cross-layer API); `LibraryViewModel.importPhase` (`private(set)`), `isImportFlowActive`, `handleImportSelection(_:modelContext:)`, `receiveHandoff(_:modelContext:)`, `cancelPreparation()`, `cancelImport() async`, `importAudiobook(_:tracks:title:author:coverArtData:modelContext:) async throws`, plus the unchanged `routePreparedImport`, `adoptRestoreMatch`, `dismissRestoreMatchAndAddAsNew`, `cancelRestoreMatch`, `releaseSecurityScopedAccess`, `urlsHoldingSecurityAccess`.
- `ImportHandoff(urls:accessedURLs:inboxURLs:)`, `AppInbox.isAppOwned(_:)`, `AppInbox.sweep()`, `AppInbox.delete(_:)`, `LibraryMutationTransaction.sweepInterruptedTransactions(rootURL:)` (`rootURL` defaults to the library root).

### Core decisions made while building

- `.copying(completedTracks:)` counts finished files; the UI may show `completedTracks + 1` as the file in flight. The phase turns `.committing` when the last file reports done.
- `LibraryViewModel.importAudiobook` returns normally when `cancelImport()` cancelled it (that call ends the flow) and throws everything else. A duplicate found at Save or after the copy alerts "Already in Library" and ends the flow instead of throwing.
- Duplicate titles: when any two titles in the selection match, every track that sits in a subfolder gets the "Folder · " prefix (root-level tracks keep theirs), so the list reads the same style throughout.
- AVFoundation load failures now map to `unsupportedFormat` (was the raw AV error). Picked files are not filtered by extension; folder files are (`UTType` conforms to `.audio`).
- Failure after the insert (promote or save) still goes through `rollbackAndRethrow`, which calls `modelContext.rollback()`; only the copy window is transaction-only.
- `LibraryViewModel.importMutationEnvironment` and `importCopySeam` exist for tests; the app leaves the defaults.

### Test results (iPhone 16 Pro, 213BB5C1…, serial, `-derivedDataPath /tmp/unpaged-core-dd`)

- New and touched suites plus `OrphanRestoreServiceTests` and `CloudLibraryRestoreTests`: 92 tests in 11 suites, passed three runs in a row.
- Whole `PagelessTests` target: 600 tests in 90 suites passed.
- Not run: E2E (`e2e/`), anything on a physical device (File Provider downloads of real iCloud files, AirDrop, background-task expiry by iOS). The off-main copy is asserted with `Thread.isMainThread` inside the copy seam; expiry is simulated through the seam.

## UI layer (Opus 5.5 implementer)

Files: `Pageless/Views/ImportAudiobookSheet.swift`, `Pageless/Views/ContentView.swift`, new `Pageless/Views/ImportPreparingBanner.swift`.

- **Sheet API.** `ImportAudiobookSheet(pending:phase:onImport:)`; `phase` is `viewModel.importPhase` passed in so progress redraws;
  `onImport(tracks, title, author, coverArtData) async throws`. Title and author are trimmed; `coverArtData` is picked ?? embedded
  (never the generated cover).
- **Ending the flow.** Success: the view model's `finishSession()` clears `pendingImport`, which closes the sheet. Cancel: the
  button dismisses (allowed while copying, disabled while `.committing`), and the sheet's `onDismiss` in `ContentView` runs
  `Task { await viewModel.cancelImport() }`; `importAudiobook` then returns normally, so the sheet doesn't dismiss twice.
  `LibraryImportError.interrupted` keeps the sheet up with an inline "Import was interrupted. Tap Save to try again." row
  (`importInterrupted`); other errors show the existing "Could Not Import" alert. `.interactiveDismissDisabled` while copying,
  committing or between the Save tap and the first phase change.
- **Editing.** Local `@State` copy of the tracks with `onMove`/`onDelete`, `EditButton` in the "Imported Files" header
  (`importTracksEdit`), editing locked while busy. Save disabled at zero tracks or a blank title. Row ids
  `importTrackRow-<index>` follow the current order. At accessibility sizes a track row stacks its duration under the names.
- **Cover.** `PhotosPicker` (`importCoverButton`) → `CoverCropView` → JPEG 0.85, the same as `AudiobookDetailView`; the
  detail screen is unchanged (its picker code isn't shared: extracting it would have meant editing the detail screen, outside
  this layer). "Use Original Cover" (`importUseOriginalCover`) shows only when a photo was picked.
- **Preparing banner.** `ImportPreparingBanner` sits between the navigation stack and the mini player while `.preparing`
  ("Preparing 85 of 400…", "Preparing…" while the total is 0), with Cancel → `cancelPreparation()`. Its row stacks at
  accessibility sizes. Both Import buttons (header `+`, empty-state) are disabled while `isImportFlowActive`.
- **Open In draining.** `onChange(of: router.pendingImportHandoff != nil, initial: true)` and `onChange(of: onboarding.isComplete)`
  call `drainImportHandoff()`. With no flow active it reuses the `pendingRoute` reset (now `resetToLibraryRoot()`: player,
  Settings, Plus, search, edit/list sheets, stats, stack pop, `.allBooks`) plus ABS connect and the system picker, then
  `receiveHandoff`. With a flow active it leaves the screen alone and lets `receiveHandoff` refuse with its alert.

### UI verification (2026-11-30, `Unpaged e2e` iOS 27, E6A83627…, `-derivedDataPath /tmp/unpaged-ui-dd`)

Driven with `e2e/node_modules/.bin/agent-device` (T3 device tools were off), fixtures as WAVs copied into the app's
`E2EFixtures/` folder and handed over with `-e2e-open-in`. Screenshots in `/tmp/unpaged-s08-ui-shots/` (outside Git):

- `stub-01…06`: built before Core landed, against local stubs of Core's API in a scratch copy (same view code). Default sheet
  from a 5-file Open In (natural order, generated cover, Files 5 / 7m, "3 files skipped" footer from the stub), edit mode after
  deleting a row and dragging Chapter 10 above Chapter 03 (Files 4 / 6m), picked + cropped photo cover with "Use Original
  Cover" (tapping it restored the generated cover), dark (`-appAppearance dark`), and accessibility-extra-extra-large top and
  track rows.
- On the real Core build: `01-preparing-banner-light.png` (400-file handoff, "Preparing 85 of 400…", `+` disabled, Library
  tab selected by the drain), `02-copy-progress-light.png` (3 × 480 MB, "Importing 3 of 3…" with a determinate bar, Save
  reads "Importing…", fields and Edit disabled), `03-after-import-light.png` (sheet closed, book added).
  Cancel during a 3.6 GB copy (Save, then Cancel ~1.6 s later): sheet closed, no book added, no `Audiobooks/<uuid>` folder,
  `.transactions` empty. An earlier attempt with the Cancel tap landing after the copy finished imported normally, as expected.
- Not run: the background-time interruption notice (needs the app backgrounded past its task budget), real Files-app
  folder picking (system picker UI), and the E2E suite (`accessibility-layout.e2e.ts` should be rerun with the UI changes).

## E2E & Docs layer (Sonnet 5.5 implementer)

Files: `Pageless/App/E2EFixtures.swift` (hooks), one line in `ContentView.swift` (the import button also honours `-e2e-import-folder`), `e2e/tests/local-import.e2e.ts`, `e2e/README.md`, `e2e/COVERAGE.md`, `docs/ios/library.md` (new `Import` section), `support.md`, `privacy-policy.md`.

- **Hooks.** `-e2e-import-folder <name>` (implies the import button hook; builds the two-disc fixture with junk and a `broken.mp3`, or `-e2e-import-folder-files <n>` flat files, or `-e2e-import-folder-megabytes <n>` three sparse WAVs, n under 4096), and `-e2e-open-in` now generates WAVs for names it doesn't find. Documented in `e2e/README.md`.
- **Docs.** `library.md` Import section holds the invariants. `support.md`: the iOS import answer is rewritten (folders, natural order, reorder/remove, cover, Open In, share sheet, AirDrop, originals untouched, keep Unpaged open), and the iOS troubleshooting answer no longer lists only MP3/M4B/AAC and says Ogg/Opus can't be picked; the Android answer (OGG/Opus) is untouched. `privacy-policy.md`: import sources gain the share sheet and AirDrop. Gists not touched: the orchestrator mirrors them after merge.
- **Results.** 5 files, 50 of 50 in one serial run at `a6d826e` (`e2e/COVERAGE.md` → slice 08 has the commands, per-file counts and the timing notes). Evidence in `/tmp/unpaged-s08-e2e/`.
- **App findings (no defect).** With skipped files and zero tracks the sheet's footer keeps the skipped-files text instead of "Add at least one file to import." (Save is disabled either way). Loose files without an album tag take their parent folder's name as title (existing rule).
- **Not run:** the system Files folder picker, iCloud (File Provider) downloads, share sheet and AirDrop, the background-time interruption notice, and a real `onOpenURL` Inbox copy (Swift tests only).

## Review round 1 fixes

Two reviewers on PR #116. Evidence outside Git: `/tmp/unpaged-fix-r1-*.log`, `/tmp/unpaged-s08-e2e/`.

| # | Finding | Fix | Commit |
| --- | --- | --- | --- |
| 1 | Restore sheet can strand the flow in `.reviewing` | Sheet binding setter calls `restoreSheetDismissed()` (acts only while `restoreMatch` is still set, so Add as new is untouched). A failed adopt keeps the sheet up (`onRestore` returns Bool) and shows the error inside it through `sheetNotice`; a later dismissal ends the flow. Chose "dismiss only on success" over "finish and alert": the listener can retry, and no alert has to present under a closing sheet. | `824909d` |
| 2 | Cancel during prepare hangs on a File Provider download | `ImportFileAccess.makeReadable` cancels its coordinator from `withTaskCancellationHandler` and maps the error to `CancellationError`. Coordinator sits behind `ImportFileCoordinating` for tests. Residual: a cancel that lands in the instant before `coordinate` starts is caught by the `checkCancellation` right before it, not by the coordinator. | `3223070` |
| 3 | Cancel during copy only after the dismiss animation | Sheet `onCancel` starts `cancelImport(sessionID:)` at once, then dismisses. | `824909d` |
| 4 | Stale dismissal cancels a newer flow | `ImportSession.id`, `cancelImport(sessionID:)` no-ops for an ended flow; the sheet `item` binding's setter (not `onDismiss`) acts while the sheet still shows its own flow. | `824909d` |
| 5 | Repeated Cancel taps spawn several cancels | One `cancelTask` per session, later calls await it. | `824909d` |
| 6 | Open In refusal alert invisible | `sheetNotice` shown by `importNoticeAlert` inside both sheets; root alert only while preparing. On the unfixed app the root alert did show but the sheet was gone afterwards. E2E: `-e2e-open-in-late`. | `824909d`, `14c0449` |
| 7 | Inbox sweep timing | Age (10 min, added-to-directory date, creation fallback) plus `AppInbox.protect` for router- and flow-held URLs; 2 s grace and `hasReceivedFile` removed. | `8f43fc0` |
| 8 | Test gaps | Counting `startAccess`/`stopAccess` seams (picker, handoff, refused handoff, cancel mid-copy, commit), prepare seam and cancel-mid-prepare test. | `824909d` |

Tests that failed on the unfixed code (stubs with the old behaviour, same test files): `AppInboxTests` (3: age, protected, fresh-by-real-date), `ImportFileAccessTests.cancelStopsABlockedCoordinatedReadPromptly` (blocked 5 s, then `couldNotReadFile`), `UnpagedRouterImportTests.inboxFileHeldByTheRouterSurvivesASweep`, and in `LibraryViewModelImportLifecycleTests`: adopt failure, swipe-dismiss of the restore sheet, stale cancel, repeated cancel, refusal inside the sheet, inbox files held by a flow. E2E: the refusal case failed on the unfixed app. Gap tests that passed before and after (they pin behaviour, not a fix): adopt success, Add as new, restore Cancel, cancel mid-prepare, refusal while preparing, the access-balance tests, and the swipe-down E2E case.

Results: touched suites 43 of 43; whole `PagelessStoreKitSetup` + `PagelessTests` 622 tests in 92 suites with 1 failure, `StoreKitTransactionTests.coffeeTipSucceedsRepeatsAndFinishesEachTransaction`, which also fails alone and on the unfixed baseline `740caf6`. E2E `local-import.e2e.ts` 12 of 12.


## Review round 2 fixes

Three Nits on PR #116. Evidence outside Git: `/tmp/unpaged-fix-r2/*.log`.

| # | Finding | Fix | Commit |
| --- | --- | --- | --- |
| 1 | `importAudiobook` accepts a Save from an ended or cancelling flow | Guard is `session.id == sessionID && importPhase == .reviewing && session.cancelTask == nil`; otherwise it returns normally (the sheet then dismisses, as after its own Cancel). The sheet passes the id it was created with (`activeSessionID` read in `ContentView`). | `6215c37` |
| 2 | A cancel racing the start of `NSFileCoordinator.coordinate` still blocks | `CancelPump` in `ImportFileAccess.makeReadable` re-issues `coordinator.cancel()` every 50 ms from a detached task until the coordinated read returns. `docs/ios/library.md` updated. | `a602a05` |
| 3 | No unit test for `importSheetDismissed()` | `importSheetDismissed(sessionID:)` and `restoreSheetDismissed(sessionID:)` ignore an ended flow's id; `ContentView` builds both sheet bindings (`importSheetItem`, `restoreSheetItem`) with the id read when the body runs. | `224c116`, docs `98bb2b9` |

Limit of 3: the binding's id comes from the latest body evaluation, so a stale dismissal that arrives after a newer flow already re-rendered carries the newer id. That window only matters once the newer flow has a sheet open (`pendingImport` set), which needs the old sheet's dismissal callback to outlast a whole prepare.

Tests that failed on the unfixed code: `ImportFileAccessTests.cancelBeforeTheCoordinatedReadBeginsStillStopsIt` (read blocked 5 s), and in `LibraryViewModelImportLifecycleTests`: `saveAfterCancelImportIsANoOpAndStaysIdle`, `saveFromAnEndedSessionIsIgnoredByANewerReviewingFlow`, `saveWhileACancelIsInFlightIsIgnored`, `dismissalFromAnEndedSessionLeavesANewerReviewingFlowAlone`, `restoreDismissalFromAnEndedSessionLeavesANewerFlowAlone`. Gap tests that passed before and after: `dismissingTheReviewSheetEndsTheFlowAndStopsAccessOnce`, `dismissalAfterTheFlowEndedIsANoOp`. `LibraryViewModelTests.importRaceUsesDuplicateAlertAndCleanupPath` now reaches `.reviewing` through `routePreparedImport`, as the app does.

Results: touched suites 30 of 30 (item 1) and 22 of 22 (lifecycle); whole `PagelessStoreKitSetup` + `PagelessTests` 631 tests in 92 suites with 1 failure, the known `StoreKitTransactionTests.coffeeTipSucceedsRepeatsAndFinishesEachTransaction`. E2E `local-import.e2e.ts`: first run 10 of 12 (the folder case found the system picker on screen, the reorder case's poll read the old first row), rerun 12 of 12 with no code change.
