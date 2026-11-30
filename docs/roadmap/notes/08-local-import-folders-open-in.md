# Slice 08 notes: Frictionless Local Import

Temporary. Fold durable rules into `docs/ios/library.md` (import section) before merge, then delete.

## Proposed decisions (decision gate, pending review)

1. **Document types.** `Info.plist` gets one `CFBundleDocumentTypes` entry, `LSItemContentTypes = [public.audio]`,
   `CFBundleTypeRole = Viewer`, `LSHandlerRank = Alternate`, plus `LSSupportsOpeningDocumentsInPlace = true`.
   No `UTImportedTypeDeclarations`: M4B is the system type `com.apple.protected-mpeg-4-audio-b`, which conforms
   to `public.audio` (checked with `UTType(filenameExtension: "m4b")` on macOS 27); the spec's
   `com.apple.m4b-audio` does not exist and importing it would shadow the system type.
   Rejected: listing `public.mp3` / `public.mpeg-4-audio` separately (redundant under `public.audio`); in-place
   `false` (forces every hand-off through `Documents/Inbox`, and App Store validation warns when the key is absent).
2. **Never mutate originals.** Every route (picker files, picker folders, Open In) copies into
   `Application Support/Audiobooks/<UUID>/` through `LibraryMutationTransaction`. When the hand-off URL lies
   inside the app's own `Documents/Inbox` (AirDrop, "Copy to Unpaged" share sheet), the app deletes that Inbox copy
   after the import commits or is cancelled, since it is the app's own copy. In-place URLs are never deleted.
3. **Open In routing.** `PagelessRootView.onOpenURL` sends `file://` URLs to the router as a new
   `UnpagedRoute.importFiles([URL])`. It starts security-scoped access immediately (before any await) and hands
   ownership of that access to `LibraryViewModel`, which releases it on every exit path. URLs arriving within
   ~0.5 s are coalesced into one import (AirDrop of several files). If onboarding is not complete, the route waits
   until onboarding completes, then opens. If an import flow (preparing, sheet, restore-match) is already open,
   the new hand-off is refused with an alert ("Finish the current import first") and its access is released.
   On arrival the route closes the player and other root sheets like `.library` does, selects the Library tab, and
   runs the same `handleImportSelection` → `routePreparedImport` path (duplicate + orphan restore checks included).
4. **Folder import.** `.fileImporter` allows `[.audio, .folder]`. A directory URL gets security-scoped access held
   for the whole flow; children are enumerated with `FileManager.enumerator` (recursive, skipping hidden files,
   packages, `__MACOSX`, `.DS_Store`), kept when `UTType(filenameExtension:)` conforms to `.audio`, and sorted by
   relative path component by component with `localizedStandardCompare` (so `Disc 2/01` follows `Disc 1/10`, and
   `Chapter 2` precedes `Chapter 10`). Several selected folders/files are concatenated in natural order of their
   top-level names. Title fallback (no single shared album tag): the folder's display name when exactly one folder
   was picked. In folder mode, a file AVFoundation can't read is skipped and the sheet shows "N files skipped";
   explicitly picked files keep today's behaviour (the whole import fails with the file named).
   iCloud Drive folders: placeholders (not downloaded) are detected via `ubiquitousItemDownloadingStatus` /
   `.icloud` stubs; the app starts the download with a coordinated read per file during prepare and fails with a
   clear message naming the file if a file can't be made local.
   An empty folder (no audio) gives the existing "Choose at least one audio file" alert.
5. **Security-scoped lifetime.** `LibraryViewModel` owns one list of accessed URLs (files, directories, Open-In URLs).
   Release happens only after the copy task has finished or been cancelled and awaited — never while a background
   copy may still read. Exit paths: import committed, import failed, sheet cancelled, restore match adopted/cancelled,
   duplicate detected, prepare failed. Child URLs of an accessed directory don't get their own start calls.
6. **Track editing.** The sheet edits a local copy of the track list: `onMove` reorder, `onDelete` remove, Edit mode
   via an EditButton in the section header; file count and total length update live; Save is disabled at 0 tracks.
   Saved `orderIndex` and stored file names (`001-…`) follow the edited order. The active-duplicate check runs again
   at Save against the edited list (the orphan-restore match is decided before the sheet on the full selection and
   is unchanged).
7. **Cover picker.** The sheet always shows a cover: the embedded art or `GeneratedCoverView` from the current title.
   Tapping it opens `PhotosPicker` → existing `CoverCropView`; "Remove custom cover" returns to the embedded/generated one.
   Picked cover data goes into the new book's `coverArtData`. Reuses the detail screen's picker/crop components;
   no new permission (PhotosPicker is out-of-process).
8. **Async staging.** `LibraryImportService.importAudiobook` becomes `async throws`. Duplicate check, title validation
   and transaction creation run on the main actor; copying runs in a detached task that copies each track into the
   transaction's staging folder and reports `(completed, total)`; promotion, model insertion and save return to the
   main actor. Cancel during copy cancels the task (checked between files), awaits it, rolls the transaction back,
   then releases access. During promote+save (the final commit) Cancel and interactive dismiss are disabled.
   The sheet shows "Importing 3 of 12…" with a determinate `ProgressView`. Rejected: copying with a byte-level
   progress (`FileManager` has none; one big M4B shows 0 of 1 then done — acceptable).
9. **Out of scope, unchanged.** `OrphanRestoreService.adopt` (restore-match) and the iCloud Library "Locate…" importer
   keep their synchronous copy and files-only picker. Android parity ships separately.
10. **Public docs.** `support.md` (iOS import FAQ) gains folder import, Open In / share sheet, reorder/remove, cover.
    `privacy-policy.md` and `EULA.md` are unchanged: no new data, network, permission or purchase terms.
    The Gist mirror of `support.md` is updated after merge.

## Provider notes

- Antigravity (Gemini Neon) hit its individual quota during the decision review (resets in about 70 hours).
  Its side-by-side review ran instead on a second Opus 5.5 `high`. The Gmail Claude account then hit its weekly
  limit (resets 23:00 Bucharest), so that review and the rest of the slice run on the Yahoo account. Antigravity
  roles in this slice go to Claude until the quota resets.
