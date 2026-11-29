# Library tab

Read this before changing the Library tab's filters, sorts, search sheet, lists, series editing or the way its grid opens a book. Code: `ContentView` (grid, header, search sheet), `LibraryFilterBar`, `LibraryFilter`, `LibraryViewModel.sorted`, `LibrarySearchView`, `LibrarySearch`, `LibraryLists`, `ListPickerSheet`, `EditBookDetailsSheet`, `BookDetailsEdit`, `SeriesSequence`.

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
