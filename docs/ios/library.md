# Library tab

Read this before changing the Library tab's filters, sorts, search sheet, lists, series editing or the way its grid opens a book. Code: `ContentView` (grid, header, search sheet), `LibraryFilterBar`, `LibraryFilter`, `LibraryViewModel.sorted`, `LibrarySearchView`, `LibrarySearch`, `LibraryLists`, `ListPickerSheet`, `EditBookDetailsSheet`, `BookDetailsEdit`, `SeriesSequence`. Importing a book into the library has its own section at the end (`Import`).

## Visibility is the one set

`LibraryBookVisibility` decides which books the Library tab shows. The grid, the header count, book search, the filter bar's Source and List choices, and the list picker all read it, so none finds, counts or offers a book another hides. Filters narrow that set; they never widen it. A new surface that lists library books goes through it too.

## Listening status

`Audiobook.listeningStatus` is the only status rule (`.finished` when `isFinished`; `.inProgress` when any time was listened or a progress position exists; else `.notStarted`). The Status filter, the search row's pill, the context menu and the detail screen all read it. Do not recombine the raw flags at a call site, or the places drift (a book showing a percent but filed as Not Started).

## Filters

`LibraryFilter` is pure: `matches(_:)` and `isActive`, applied after visibility, on the Library page only (Favorites has none). The bar is chip `Menu`s, filled when not All, with "Clear" while any filter is active.

- **Hide Finished** applies only while Status is All; any other status already says which books to show. It is a persisted switch (`libraryHideFinished`); `isActive` counts it, so Clear Filters also clears it.
- **Persistence.** Only sort option, sort direction and Hide Finished persist. Status, Availability, Source and List are view state and reset at launch, so a filter forgotten last week doesn't make the library look empty.
- **A hidden Source counts as All.** The Source chip shows only while visible books come from more than one source. While it is hidden, `resetting` sets the stored choice back to All (not just the applied one), so "Clear" never shows with nothing filled and the choice can't come back silently when a second source returns.
- **A List or Source with no books left resets to All** (`resetting`, run when the available sources or lists change, from the root view so it runs whichever tab is showing and once on appear; the Library page is lazy and may be unloaded when a list is deleted from a Favorites book's detail screen). A list name takes the spelling of the list that exists now, so a rename, including a case-only one, can't leave the chip showing the old text. Renaming a list from the picker also moves the selected List filter to the new name.
- **No Matching Books.** When filters hide everything but the library has books, the grid shows "No Matching Books" with Clear Filters (`libraryFilters.clear`). The header count stays the unfiltered library count. The state caps Dynamic Type like other fixed chrome, or its one way out falls below the fold.
- The bar and everything under the tab picker must stay usable at accessibility sizes and 320 pt (see AGENTS.md → Large text and Button Shapes). The 402 pt simulator can't show 320 pt, so DEBUG launches take `-e2e-root-width <points>` (`E2EFixtures.swift`, applied to the root view) and `accessibility-layout.e2e.ts` measures the header, bar, empty state and search row against the narrowed window.

## Sorts

Sort option and direction persist per tab (Library and Favorites each have their own keys). Reverse flips the primary key only.

- **Every sort breaks ties by `id`, and the id tie-break never flips**, so reversing keeps equal books in a stable order and Reverse twice is the identity.
- **Remaining Time** sorts least left first by `adjustedRemainingDuration` (it accounts for playback speed). Finished books and books with no duration go **last in either direction**, by title then id: the "nothing left to listen to" books are never what Reverse should surface first. Check this rule first when adding a sort that has a "not applicable" group.
- **Author** keys on author (an empty author sorts by its title, as it always did), then series name (books in a series before those without), then `SeriesSequence.compare`, then title, so a series' volumes sit together under their author in reading order. Reverse flips that whole chain. **Title sort stays literal**; it does not group series.
- `SeriesSequence.compare` is shared with Audiobookshelf's series pages (`audiobookshelf.md`), so one number reads in the same order everywhere.

## Search sheet

The header's magnifying glass opens `LibrarySearchView`; its entry points, scopes and the Moments body are in `system-surfaces.md` → Library search. What matters here:

- Books match on title, author, series name and list names (folded, every word somewhere), so a list or series name finds its books.
- **Every way the sheet opens the player goes through one closure**, which the presenter defers until the sheet has closed (the player sits under the sheet): a book's Play, a moment, and Play on a detail screen pushed inside the sheet. Starting playback is asynchronous, so the closure can fire after the user already dismissed the sheet. The presenter therefore opens the player directly when the sheet is no longer up, and never leaves a "open the player when it closes" flag set. A late request is dropped, not opened, when the router's reset ran since its sheet was built (`searchPlayRequestToken`, bumped with the other resets: the download Live Activity link closes everything and must not be undone by a Play that was still loading) or when another root sheet is up (`isAnotherRootSheetPresented`). A stale flag opens the player uninvited the next time the sheet closes, so the flag is also cleared whenever the sheet presents.
- Rows lay out for accessibility sizes too: a title that truncates to a few letters is useless, so there the cover is dropped and Play moves under the text, and the title, author and series wrap instead of truncating.

## Opening a book from the grid

Grid cards push `AudiobookDetailView` **by value** (`LibraryBookRoute`, `navigationDestination(for:)` on the root, like `ABSGroupRoute`), and search does the same inside its own stack. A destination-style `NavigationLink` is tied to the row that made it, so a book that leaves the filtered grid while its detail screen is open (it was played, downloaded or finished under a Not Started filter) would pop the screen out from under the user. By value, the screen stays. `library-search-filters.e2e.ts` proves it.

## Lists

User groups of books, named by the user, plus one built-in list, **Up Next**. The UI says "Lists"; "Shelves" is the browse tab. Up Next is a list, not a playback queue.

- **A JSON column, no list record.** `Audiobook.listNames` is a normalized `[String]` (trimmed, empties dropped, length capped, duplicates folded with the first spelling kept; any name that folds to "Up Next" is stored as the literal). Nothing exists to sync or orphan except those names (`icloud-sync.md` → Series and lists).
- **Existence rule.** A list exists while at least one *visible* book carries it; Up Next always exists. A name held only by archived or cloud-only rows doesn't appear in the picker or the List chip. The picker also shows a name the open book carries that no visible book does, so the user can still untick it.
- **Rename and delete rewrite every row** carrying the name, hidden rows included, and save once with rollback. Renaming onto an existing name merges (one entry per book) under the spelling that list already has on any row, so one list never keeps two spellings, and the rename notification carries that stored spelling; a case-only rename (the typed spelling stands) is a rename; a rename or delete that finds no carrying row is a no-op. Up Next can't be renamed or deleted (`LibraryListError.reservedName`), and a blank new name is refused: the Rename button is disabled while the trimmed input is empty, and the errors have readable descriptions for any other path. The delete confirmation counts visible books.
- **Merging paths union lists** (`LibraryLists.absorb`, called by the paths that delete a duplicate row). The rule and the sync caveats are in `icloud-sync.md`; don't repeat or loosen them here.
- Adding or removing a book from a list saves immediately and reverts the in-memory change when the save fails.

## Series

`seriesName` and `seriesSequence` (a text book number such as "2.5") are optional synced columns. A book's series line reads "Name · Book 2.5" on the search row and under the author on the detail screen; grid cards are unchanged.

- **Edit Book Details** (`EditBookDetailsSheet`) edits title, author, series and book number for owned and Audiobookshelf books; it stays hidden for free books, whose metadata comes from the catalog, so LibriVox books have no series. The write goes through `BookDetailsEdit.applyAndSave`, which restores all four fields when the save fails; the sheet then refreshes the player's metadata and the widget snapshot. An empty title keeps the old one; an empty series name clears the book number with it.
- **Audiobookshelf rows fill from the server only when the book has no series**, so an edit is never overwritten, and clearing the series lets the server's fill back in the next time the row is created or its detail loads (`audiobookshelf.md` → Series on a book). A fallback book number from a series page applies only to that series.

## Import

How audio gets into the library from the Files picker (files or folders), Open In, the share sheet and AirDrop. Code: `LibraryViewModel` (the flow and `ImportPhase`), `ImportSelectionExpander`, `LibraryImportService`, `ImportCopyWorker`, `LibraryMutationTransaction`, `ImportHandoff` and `AppInbox`, `UnpagedRouter.receiveFile`, `ImportAudiobookSheet`, `ImportPreparingBanner`, and the drain in `ContentView`.

**Expansion** (`ImportSelectionExpander`). A picked folder is walked off the main actor; hidden entries are *included* in the walk, because an iCloud file that isn't downloaded shows up as a hidden stub (`.Name.mp3.icloud`) that must map back to `Name.mp3`. Only then are hidden names, packages, `__MACOSX` and `.DS_Store` dropped, and a file stays only when its extension's `UTType` conforms to `.audio`. That is also why `.ogg` and `.opus` never import on iOS: they are dynamic types that don't conform, so Files doesn't offer them either. Order is the relative path compared component by component with `localizedStandardCompare`, so `Chapter 2` precedes `Chapter 10` and `Disc 1/…` precedes `Disc 2/…`; comparing the whole path as one string would interleave a folder's files with its siblings'. Several picked items concatenate in the natural order of their top-level names. The cap (`maxAudioFiles`) bounds memory, time and the prepare loop, and an import above it is refused with an alert, not truncated.

**Reading and naming.** Each file is read through an `NSFileCoordinator` coordinated read before its metadata and fingerprint are taken, which makes a File Provider download it; a failure names the file. In folder mode an unreadable or unsupported file is skipped and counted (`skippedFileCount`, shown as the sheet's footer); a file the user picked by hand still fails the whole import, because they asked for exactly that file. When no single album tag names the book, the title is the folder's name if exactly one folder was picked. Duplicate track titles (`01` in two discs) get the subfolder as a prefix on every subfolder track, so the list reads in one style. `public.audio` also admits formats AVFoundation can't read (`.aax`), which fail as `unsupportedFormat`, not "could not be accessed".

**Editing before Save.** The sheet edits a local copy of the previews: reorder, remove, live file count and length, Save off at zero tracks. Stored names, `orderIndex` and durations follow the edited list. The duplicate check runs on the edited list at Save and again on the main actor right before insertion, because CloudKit may have synced a match during the copy. The restore match (`OrphanRestoreService`) is decided before the sheet, on the full selection.

**One flow at a time.** `LibraryViewModel.importPhase` is the single gate: `.idle`, `.preparing`, `.reviewing`, `.copying`, `.committing`. The `+` buttons are off while a flow is active, and a handoff or selection that arrives during one is refused (access released, Inbox copies deleted, "Finish the current import first"), never allowed to overwrite the access the running flow holds.

**Security-scoped access.** A selection's access lives in one `ImportSession`, released in exactly one place, `finishSession()`, and only after the task that uses it has been cancelled *and awaited*. Releasing earlier lets a copy still reading lose its file mid-read. The sheet's `onDismiss` runs `cancelImport()` (cancel, await, roll back, release), not a bare release. Files inside an accessed folder are covered by the folder's access.

**Copy** (`ImportCopyWorker`). Runs off the main actor (the project defaults to main-actor isolation, so the worker is `nonisolated` and takes only values), in `FileHandle` chunks, checking cancellation per chunk so Cancel is instant and progress follows bytes. It runs inside a `UIApplication` background task whose expiry cancels and rolls back; the sheet then says the import was interrupted and Save tries again. After the copy, the duplicate re-check, insert, promote, save and commit run with no `await` between them.

**Rollback.** A failure or cancel during the copy rolls back *the transaction only*. `modelContext.rollback()` would throw away unrelated unsaved edits, so it is used only for failures after the insert. `LibraryMutationTransaction.sweepInterruptedTransactions` runs at launch (`AppDelegate`) and removes transaction folders that have staging but no backup, the leftovers of an interrupted import; a transaction with a backup or a promoted staging belongs to the existing recovery and is left alone.

**Open In, share sheet, AirDrop.** The app declares one audio document type (`public.audio`, `Alternate` rank, open in place). `onOpenURL` hands each `file://` URL to `UnpagedRouter.receiveFile`, which starts security-scoped access at once (iOS may revoke it otherwise), and a trailing debounce batches a burst into one `ImportHandoff`. Security-scoped URLs stay out of the `Equatable` route enum for that reason. `ContentView` drains the handoff only when onboarding is complete, after closing every sheet and the player and selecting the Library tab, then calls `receiveHandoff`. A cold launch delivers the URL after the root view is up, so the drain also runs when the handoff or `onboarding.isComplete` changes.

**Inbox ownership.** SwiftUI doesn't say whether a URL was opened in place, so the path decides: a file whose symlink-resolved path is inside `Documents/Inbox` or `tmp/*-Inbox` is an app-owned copy (`AppInbox.isAppOwned`). Those are copied, not moved (a retry after a failed copy still works) and deleted when the flow ends for any reason. Every other URL is never written or deleted. The launch sweep of leftover Inbox files (`UnpagedRouter.sweepLeftoverInboxFiles`) runs from the root view after a grace period and skips itself when a file arrived this launch, because an early sweep would delete the very file a cold Open In is about to deliver. A file delivered later than the grace period can find its copy swept; the import then fails with the normal unreadable-file message.

**Known limitations.** The restore-match path (`OrphanRestoreService.adopt`) and the iCloud Library "Locate…" importer still copy synchronously on the main actor and accept files only, so a very large restore blocks the UI while it copies. No `BGContinuedProcessingTask`: an import that outlives the background-task budget is rolled back and retried by the user. A folder's `cover.jpg` is not used as the cover.
