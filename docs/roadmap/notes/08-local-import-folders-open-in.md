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
   in the sheet). At launch, with no import open, `AppInbox.sweep()` deletes leftovers. Non-owned URLs are never written.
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

## Provider notes

- Antigravity (Gemini Neon) hit its individual quota during the decision review (resets in about 70 hours).
  Its side-by-side review ran instead on a second Opus 5.5 `high`. The Gmail Claude account then hit its weekly
  limit (resets 23:00 Bucharest), so that review and the rest of the slice run on the Yahoo account. Antigravity
  roles in this slice go to Claude until the quota resets.
