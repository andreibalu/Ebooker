# Slice 13 — Manage downloaded audio

**Owner's request (2026-12-04):** on Settings → Downloaded audio, "Other files" showed 921.6 MB with no way to tell what it is. Make it list what those files are and let the owner delete them. Also add swipe-to-delete to every row in the Downloaded audio list. Ship to internal TestFlight.

**Platform:** iOS. **Branch:** `feat/13-downloaded-audio-manage`.

## Background (what "Other files" is today)

`DownloadedAudioStorage.scan` sizes each top-level entry of `Application Support/Audiobooks/` and `ABSDownloads/`. `DownloadedAudioBreakdown.attribute` gives `Audiobooks/<folderName>` to the `Audiobook` with that `folderName` (every record, archived ones included), ABS staging to the book its manifest names, and everything else to one "Other files" row. Book folders are named with a random UUID (`LibraryImportService`, `LibriVoxDownloadService`, `StreamingLibraryService`), so a leftover folder carries no title. What lands in Other:

1. **Leftover book folders:** `Audiobooks/<uuid>/` with no record. A book deleted through CloudKit (deleted on another device, merged, or deleted by an older app version) drops its record here and nothing removes its folder. `docs/ios/icloud-sync.md` → "No sweep of folders without a book" keeps them on purpose.
2. **Library transactions:** `Audiobooks/.transactions/<id>/`. Launch sweeps only uncommitted ones with staging and no backup; one with `backup*` is kept because it "may hold the only copy of a book's audio" (`LibraryMutationTransaction.sweepInterruptedTransactions`).
3. **Abandoned Audiobookshelf staging:** `ABSDownloads/<jobID>/` and `<bookID>.json` whose book no longer exists.
4. **Loose files** at either root.

## Proposed decisions (for the decision review)

- **D1. "Other files" becomes a row that pushes an "Other files" page** listing each top-level entry as its own row: title, detail, size. It keeps the Downloaded audio page's look (`SettingsCard`, `DownloadedAudioRow`, `SettingsSheetHeader` with back "Downloaded audio"). *Rejected:* an inline expansion on the same page (a long folder list would bury the book list).
- **D2. Naming a leftover folder.** Read the first audio file's tags off the main actor with `AVURLAsset` common metadata (album name, then title; artist as the detail). Fall back to "Unknown audio". Detail shows "N files · modified <relative date>". Transactions show "Unfinished library change", ABS staging "Unfinished Audiobookshelf download", loose files their file name. *Rejected:* matching against the iCloud Drive container or the LibriVox catalog (more I/O, no better hit rate for own imports).
- **D3. What can be deleted from "Other files".** Each row has swipe-to-delete, and the page has a "Delete All" button at the bottom. Both confirm first with a dialog that names the size. Before deleting, the page re-fetches every `Audiobook.folderName` and every live ABS job/manifest and skips any entry that is now claimed. Entries modified in the last 24 hours are listed but **not deletable** (row says "In use", no swipe, excluded from Delete All), which covers an import, download or transaction in flight and a CloudKit import still arriving. Transactions with a `backup*` folder **are** deletable once older than 24 h: the launch recovery has had its chance, and the page says "Unfinished library change" so the owner chooses. *Rejected:* an automatic sweep (the iCloud-sync doc's reason still stands); hiding transactions (they are real bytes and the owner asked to see everything).
- **D4. Swipe-to-delete on each book row in Downloaded audio** runs the same action the Library context menu runs for that book, through the same confirmation copy, so there is one meaning per source:
  - Audiobookshelf, downloaded: **Remove Download** (`ABSDownloadManager.removeDownload`; it keeps streaming from the server).
  - Audiobookshelf, downloading or failed: **Cancel Download** (`ABSDownloadManager.cancel`).
  - LibriVox free book: **Remove Download** (`LibraryViewModel.deleteFreeBook`: archives with sync on, deletes with sync off).
  - Own book, sync on: **Remove from this iPhone** (`softDeleteAudiobook` + `CloudAudioStore.evictLocalCopies`), with the same iCloud-state message (`softDeleteMessage`).
  - Own book, sync off: **Delete** (`deleteAudiobook(alsoDeleteFiles: true)`), with copy saying the book leaves Unpaged, because without sync the audio is the book.
  - The book is unloaded from the player first (`player.unloadIfCurrent`), like the Library alert does.
  - *Rejected:* a new "offload but keep book" path for sync-off own books and LibriVox books (needs new storage states; out of scope).
- **D5. Shared logic, not a copy.** The per-source delete choice (title, message, buttons, action) moves out of `ContentView`'s alert into one type both the Library alert and the Downloaded audio page use. *Rejected:* duplicating the switch in the Settings page (the two would drift).
- **D6. Swipe on a custom card.** The list is a `ScrollView` of `SettingsCard`s, not a `List`, so `.swipeActions` doesn't apply. Rows get a custom horizontal drag that reveals a red trash button, one row open at a time, rubber-banding past the button, with a full-swipe threshold that triggers the confirmation. VoiceOver gets the action through `.accessibilityAction(named:)`, and the context menu offers it too. Motion follows `AppMotion` (spring, interruptible, Reduce Motion fades). *Rejected:* converting the page to `List` (loses the card look the owner approved in slice 11).
- **D7. After a delete** the page rescans (`reloadToken`), the row collapses with a height + opacity animation, and the total animates with `.contentTransition(.numericText())`.
- **D8. Copy:** the footer becomes "Swipe left on a book to remove its audio from this iPhone." The Other files page's header text explains: "Audio here isn't part of any book in your library, usually from books removed on another device or an unfinished import. Deleting it only frees space on this iPhone."
- **D9. E2E.** A DEBUG fixture seeds a leftover folder with a tagged audio file, a transaction with a backup, abandoned ABS staging and one fresh (<24 h) leftover, plus books from each source. A new `downloaded-audio.e2e.ts` (or the existing settings test) asserts the list, the names, the "In use" row, Delete All skipping the fresh entry, and swipe-to-delete on a book row through its confirmation. Light and dark screenshots.
- **D10. Docs.** `docs/ios/system-surfaces.md` (Downloaded audio), `docs/ios/icloud-sync.md` (the no-sweep rule now has a manual way out), `support.md` (new user-visible feature).
