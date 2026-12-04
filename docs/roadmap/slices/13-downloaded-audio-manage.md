# Slice 13 — Manage downloaded audio

**Owner's request (2026-12-04):** on Settings → Downloaded audio, "Other files" showed 921.6 MB with no way to tell what it is. Make it list what those files are and let the owner delete them. Also add swipe-to-delete to every row in the Downloaded audio list. Ship to internal TestFlight.

**Platform:** iOS. **Branch:** `feat/13-downloaded-audio-manage`.

## Background (what "Other files" is today)

`DownloadedAudioStorage.scan` sizes each top-level entry of `Application Support/Audiobooks/` and `ABSDownloads/`. `DownloadedAudioBreakdown.attribute` gives `Audiobooks/<folderName>` to the `Audiobook` with that `folderName` (every record, archived ones included), ABS staging to the book its manifest names, and everything else to one "Other files" row. Book folders are named with a random UUID (`LibraryImportService`, `LibriVoxDownloadService`, `StreamingLibraryService`), so a leftover folder carries no title. What lands in Other:

1. **Leftover book folders:** `Audiobooks/<uuid>/` with no record. A book deleted through CloudKit (deleted on another device, merged, or deleted by an older app version) drops its record here and nothing removes its folder. `docs/ios/icloud-sync.md` → "No sweep of folders without a book" keeps them on purpose.
2. **Library transactions:** `Audiobooks/.transactions/<id>/`. Launch sweeps only uncommitted ones with staging and no backup; one with `backup*` is kept because it "may hold the only copy of a book's audio" (`LibraryMutationTransaction.sweepInterruptedTransactions`).
3. **Abandoned Audiobookshelf staging:** `ABSDownloads/<jobID>/` and `<bookID>.json` whose book no longer exists.
4. **Loose files** at either root.

## Decisions (after the decision review, 2026-12-04)

The decision review of record (Opus 5.5 `high`) amended D3, D4, D5, D8 and D9. The Antigravity Neon review was skipped: Antigravity hit its quota, and the Claude fallback on the second account hit its rate limit too.

Facts the review established: nothing restores a transaction backup at launch (the sweep only skips them, `LibraryMutationTransaction.sweepInterruptedTransactions`); an uncommitted transaction with a backup can be the **only copy of a book the user never deleted** (killed between `backupExistingFolder` and the save); the scan includes hidden entries, so `.transactions` arrived as one entry; LibriVox staging (`DownloadJobs/`, `LegacyFreeBookDownloadJobs/`) was not counted at all; `moveItem` keeps old dates, so a top-level mtime says nothing about how recently an entry moved.

- **D1. "Other files" pushes an "Other files" page**, one row per entry, in the Downloaded audio page's look (`SettingsCard`, `DownloadedAudioRow`, `SettingsSheetHeader` with back "Downloaded audio"). `Audiobooks/.transactions/<id>` entries are rows of their own; the `.transactions` folder itself is never a row or a delete target.
- **D2. Names.** From the first audio file's tags off the main actor (`AVURLAsset` common metadata: album name, then title; artist as detail), else the stored track name with its `001-` prefix stripped, else "Unknown audio". Detail: "N files · <relative date>". Kinds: "Unfinished library change", "Unfinished Audiobookshelf download", "Free book download in progress", loose files by name.
- **D3. What Other files may delete.**
  1. **Backups that belong to a book are restored, never deleted.** A transaction backup whose file names match the stored track names of a record whose `Audiobooks/<folderName>` is missing or empty shows "Belongs to <title>" and a **Restore** action, which moves it back to `Audiobooks/<folderName>` (only when that folder is absent or empty) and lets the book's download state follow its files. Unmatched transactions are deletable under the rules below. Real launch recovery of backups is a later slice.
  2. **Claim set, re-fetched right before any delete.** An entry is claimed, and never deleted, if any of these name it: an `Audiobook.folderName` (every record); an ABS manifest, failed ones included; a LibriVox job manifest's `folderName` or `destinationFolderName`; the player's current book's folder; a transaction still running in this launch (a static set on `LibraryMutationTransaction`).
  3. **CloudKit gate.** With sync on, Other-file deletes are disabled until a CloudKit import has succeeded in this launch, and while the iCloud account is unavailable. An account change re-imports records in batches, and every book folder looks like a leftover meanwhile. The page says why ("Waiting for iCloud…").
  4. **Recency.** The entry's newest creation or modification date across its whole tree (plus the top-level and transaction folders' own creation dates) must be older than 24 hours; younger entries show "In use" and have no delete. This is a backstop behind the claims, not the main guard.
  5. **LibriVox staging is counted.** `DownloadJobs/` and `LegacyFreeBookDownloadJobs/` join the scan. Entries there are never deletable while any job manifest exists.
  Each deletable row swipes to delete; the page has **Delete All** at the bottom, which skips everything not deletable. Both confirm with the size. *Rejected:* an automatic sweep.
- **D4. Swipe on a book row in Downloaded audio** runs the same removal the Library context menu runs:
  - **Audiobookshelf:** always `ABSDownloadManager.removeDownload` (it cancels first, and also covers a book with files but no job). Copy says Cancel Download only while a job runs.
  - **LibriVox:** `deleteFreeBook`, but from this page the files are always deleted (sync off passed `deleteFiles: isDownloaded`, which leaves an archived or partial book's bytes behind as Other).
  - **Own book, sync on:** soft delete plus `CloudAudioStore.evictLocalCopies`, with `softDeleteMessage` including the still-copying-to-iCloud warning.
  - **Own book, sync off:** one destructive button that removes the book and its files (the Library alert keeps its two buttons, so this page's copy differs on purpose).
  - **Shared folders:** before any removal that deletes files, count the records with that `folderName`; when more than one, delete only the record. The Library alert gets the same fix.
  - The book is unloaded from the player first.
- **D5. Extraction.** A value `BookRemovalPlan(book:, context: .library | .storage, syncOn:)` gives the title, message and buttons; an executor performs them through `LibraryImportService`, `CloudAudioStore.evictLocalCopies` and `ABSDownloadManager`, with the shared-folder check inside. `LibraryViewModel` and `ContentView`'s alert use it; the Library keeps its two-button sync-off variant through `context`.
- **D6. Swipe on the card rows.** A custom horizontal drag on each row reveals a red trash button; it locks to horizontal only after ~10 pt of mostly-horizontal travel so the `ScrollView` keeps vertical scrolling; one row open at a time; rubber-band past the button; a full swipe opens the confirmation (never deletes without it). VoiceOver gets `.accessibilityAction(named:)` and the context menu offers the same action. Spring motion from `AppMotion`; Reduce Motion fades.
- **D7. After a delete or restore** the page rescans; a row leaves only once the rescan confirms its bytes went, collapsing with height and opacity; the total animates with `.contentTransition(.numericText())`.
- **D8. Copy.** Downloaded audio footer: "Swipe left on a book to remove it from this iPhone." Other files header: "Audio here isn't part of any book in your library, usually from books removed on another device or an unfinished import. Deleting it only frees space on this iPhone."
- **D9. E2E.** A DEBUG fixture seeds: a leftover folder with a tagged audio file; an old unmatched transaction with a backup; a backup whose files match a live record with an empty folder (Restore, no delete); a backup made seconds ago from old files ("In use"); two records sharing one folder; a finalizing LibriVox job and its destination folder; abandoned ABS staging; books from each source; and a sync-on launch before the first import (deletes disabled). `downloaded-audio.e2e.ts` asserts the list, names, Restore, In use, Delete All skipping protected entries, and swipe-to-delete on a book through its confirmation, with light and dark screenshots.
- **D10. Docs.** `system-surfaces.md` (Downloaded audio, Other files), `icloud-sync.md` (manual way out of the no-sweep rule, backups restored not deleted), `library.md` (removal plan replaces the alert's inline switch), `support.md`.
