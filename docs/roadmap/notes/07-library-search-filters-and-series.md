# Slice 07 notes: Library search, filters, series and lists

Temporary. Fold durable rules into `docs/ios/` and delete before merge.

Spec: `docs/roadmap/slices/07-library-search-filters-and-series.md`.

## Decisions (settled after decision review)

Two Opus 5.5 `high` reviews (the Neon review was skipped, see Run log). Both accepted the
direction; their amendments are folded in. The proposals they replace are in git history
(`143376a`).

D1. **Naming: "Lists", not "Shelves".** "Shelves" is the browse tab (`LibraryTab.freeBooks`), and
LibriVox and ABS both use "collections". User-made groups are **Lists**, with one built-in list,
**Up Next**. Code follows the UI: `listNames`, `ListPickerSheet`.

D2. **Schema: three optional synced String columns on `Audiobook`.** `_seriesName`,
`_seriesSequence`, `_listNamesRaw` (JSON `[String]`, the `Moment._categoriesRaw` pattern), behind
computed `seriesName: String?`, `seriesSequence: String?`, `listNames: [String]`. Setters trim and
store nil for empty; lists dedupe by `MomentSearch.fold` (first spelling wins), drop empties and
cap each name at 40 characters. `SchemaCompatibilityTests` must pass.
- A list **exists** while at least one book the Library tab shows carries it (the
  `LibraryBookVisibility` `.allBooks` set). Up Next always exists. A name held only by archived or
  cloud-only rows doesn't show in the picker or the List chip.
- Up Next is stored as the literal `"Up Next"`; a name that folds to it is Up Next.
- **Rename and delete** rewrite every `Audiobook` row carrying the name (archived and cloud-only
  included, so it syncs), saved once. Renaming onto an existing name merges the two lists
  (dedupe per book). A case-only rename is allowed. Delete's count N in the confirmation is the
  visible books carrying it.
- **Row-deleting paths union lists.** `OrphanRestoreService.merge` and `restoreFreeBackup` delete
  one row; the survivor takes the union of both rows' lists, and the deleted row's series fields
  only where its own are nil. `FreeBookIdentityService.promoteToDownloaded` and restore on import
  reuse the row, so need nothing. New-row creation sites start with nil and need no change.
- Conflicts: CloudKit merges per record field, so concurrent list edits on one book are
  last-writer-wins for that book, and a rename racing an offline device's add can bring the old
  name back on that one book. Accepted; recorded in `icloud-sync.md`.
- "Remove from Library" on an ABS book deletes its record, so its lists and user series go with
  it (record in `icloud-sync.md`).

D3. **Series order.** One pure comparator, `SeriesSequence.compare`, extracted from
`ABSBookGroup.readingOrder` (`AudiobookshelfModels.swift`, Decimal with `en_US_POSIX`, then
`.numeric, .caseInsensitive`, present before missing), which then calls it so both orders agree.
**Title sort stays literal.** **Author sort** keys on author, then series name, then sequence, then
title, so a series' volumes sit together under their author in order.

D4. **Unified search sheet.** The magnifying glass opens `LibrarySearchView`: one
`NavigationStack`, one `.searchable` field, and a segmented `Books | Moments` picker under it
(not `.searchScopes`, whose bar hides when the field is inactive). The Moments body is extracted
from `MomentSearchView` into a view with no stack or field of its own, which the host shows with
the shared query; `MomentSearchView` wraps the same view for any other caller. The query carries
across scopes. Prompts: "Search books" and "Search saved moments" (E2E finds the field by that
prompt). Done keeps `momentSearch.done`. Default Books; last scope remembered
(`@AppStorage("librarySearchScope")`), cleared by `-e2e-reset-fixture`. The header button's label
becomes "Search library" and its identifier `librarySearchButton`; scope segments are
`librarySearch.scope.books` / `.moments`. E2E taps of `momentSearchButton` move to the new id and
pick Moments. The router's `.downloads`/`.library` handler also closes the search sheet.

D5. **Book search rules.** `LibrarySearch` (pure) reuses `MomentSearch.words` and
`MomentSearch.fold`: a book matches when every word is a substring of at least one of title,
author, seriesName, listNames. The searched set is the Library tab's visible set, through a new
`LibraryBookVisibility` overload that takes an `Audiobook` and its download entry, used by search,
`displayedBooks` and `visibleCount`. Rank: title prefix, then title contains, then the rest; ties
by recently played, then id. Empty query: up to 20 recently played under "Recent". Row: cover,
title, author, series line when set, progress or Finished pill, downloaded / streaming glyph with
an accessibility label, Play button. Tapping a row pushes `AudiobookDetailView` inside the sheet's
stack. Every way that detail screen opens the player goes through one deferred closure: dismiss
the sheet, then open the player. Play follows `MomentRow`'s rule: disabled with the reason when
the ABS server is disconnected or a streaming book is offline. Identifiers:
`librarySearch.row.<title>`, `librarySearch.play.<title>`, `librarySearch.noResults`,
`librarySearch.recent`.

D6. **Library filters.** A horizontally scrolling bar of chip `Menu`s under the tab picker on the
**Library** page only, running to the screen edges.
- **One status rule:** `Audiobook.listeningStatus` (`.notStarted`, `.inProgress`, `.finished`):
  finished when `isFinished`; in progress when `listenedDuration > 0 || hasProgressPosition`; else
  not started. The existing call sites (`ContentView` context menu, `AudiobookDetailView`) use it.
- **Status:** All / In Progress / Not Started / Finished, plus "Hide Finished" in the same menu
  (persisted, `libraryHideFinished`). Hide Finished applies only when Status is All.
- **Availability:** All / Downloaded (`isDownloaded`) / Streaming (`isStreamingOnly`).
- **Source:** All / My Files / LibriVox / Audiobookshelf, shown only when visible books come from
  more than one source. While hidden it counts as All.
- **List:** All / Up Next / each existing list (D2). A selected Source or List with no books left
  resets to All.
- **Sort:** the five options plus **Remaining Time** (`adjustedRemainingDuration`, least first;
  finished books and zero-duration books always after the rest), and a "Reverse Order" toggle per
  tab (`librarySortReversed`, `favoritesSortReversed`, default false). Every sort breaks ties by
  `id` so reversing is stable; Reverse flips the primary key, and Remaining Time keeps finished
  and zero-duration books last. The tab-title re-tap menu stays and gains the toggle.
- Chips show the active value, filled when not All; "Clear" shows when any filter is active.
  Status, Availability, Source and List are view state that resets at launch.
- Filters hiding everything: "No Matching Books" with **Clear Filters** (`libraryFilters.clear`).
- The header count stays the unfiltered library count.
- **Navigation.** Library grid cards push `AudiobookDetailView` by value
  (`NavigationLink(value:)` with a `navigationDestination(for:)` on the root, like
  `ABSGroupRoute`), so a book that leaves the filter while its detail screen is open (played,
  downloaded, finished) doesn't pop it. E2E proves this.
- One pure `LibraryFilter` (`status`, `availability`, `source`, `listName`, `hideFinished`) with
  `matches(_:)` and `isActive`, applied after visibility in `displayedBooks(for:)`.
- Layout: the bar caps Dynamic Type like other fixed chrome and passes
  `accessibility-layout.e2e.ts`. That suite runs at 402pt only, so the E2E layer adds a DEBUG
  launch hook that narrows the root to 320pt and runs the header and filter bar checks there.

D7. **Editing series and lists.**
- Edit Book Details becomes a small form sheet, `EditBookDetailsSheet` (Title, Author, Series,
  Book #, default keyboard for Book #), used by both the context menu and the detail screen. One
  pure helper applies the edit and returns a snapshot; a failed save restores all four fields.
  Edit Details stays hidden for free books (their metadata comes from the catalog), so LibriVox
  books get no series this slice.
- Lists: the context menu gets "Add to Up Next" / "Remove from Up Next" and "Lists…"; the detail
  screen gets a Lists row opening the same `ListPickerSheet`: Up Next first, then lists A–Z as
  checkmark toggles, a "New List" field, rename and delete per row (delete confirms: "Removes the
  list from N books. The books stay in your library."). Up Next can't be renamed or deleted.
- The detail screen shows "Series name · Book 2.5" under the author when set. Grid cards unchanged.

D8. **Audiobookshelf series.** `ABSBookMetadata` decodes `series` leniently: an array of
`{name, sequence?}`, or a single object, else nil, never failing the page. Confirm each endpoint's
shape (items list, group pages `minified=0`, `items/<id>?expanded=1`, series-filtered lists)
against ABS 2.36.1 source and record it in `audiobookshelf.md`. No minified `seriesName` string
parsing. The first series fills `seriesName` / `seriesSequence` when an ABS row is created
(`AudiobookshelfLibraryService`), falling back to the group item's `sequence`. Backfill: when the
ABS item detail loads the expanded item and a library row exists with nil series, fill it. Never
overwrite a series already set.

D9. **Scope edges.** iOS only. Up Next is a list, not a playback queue. No Spotlight, CarPlay or
widget change. Docs: `icloud-sync.md` (columns, both union paths, races), `audiobookshelf.md`
(series decoding, shared comparator), `system-surfaces.md` (search entry point and id),
`support.md` (search, filters, series, lists), `e2e/README.md` (new resets and hooks). Privacy and
EULA unchanged.
- Release: new synced fields need the CloudKit schema deployed to Production before a TestFlight
  or App Store build syncs them; `release.md` has no step for it. Ask the owner.

## Layers

- **Core** (`Pageless/Models/`, `Pageless/Services/`, `Pageless/ViewModels/LibraryViewModel.swift`,
  `PagelessTests/`): columns, `SeriesSequence`, `LibrarySearch`, `LibraryFilter`, sort additions,
  list rename/delete, merge rule, ABS decoding and fill, `commitRename` fields. Unit tests:
  schema, series compare, search folding and ranking, filter combinations, ABS series parsing.
- **UI** (`Pageless/Views/`, `Pageless/Utilities/`): search sheet, filter bar, list picker,
  edit alerts, detail rows.
- **E2E & Docs** (`e2e/`, `Pageless/App/E2EFixtures.swift`, `docs/ios/`, `support.md`).

## Core layer (notes for UI and Docs)

APIs (all in `Pageless/Models/` unless noted; signatures are stable):
- `Audiobook`: `seriesName`, `seriesSequence`, `listNames` over `_seriesName`, `_seriesSequence`,
  `_listNamesRaw`; `listeningStatus: AudiobookListeningStatus`.
- `SeriesSequence.compare(_:_:)` (nonisolated); `ABSBookGroup.readingOrder` calls it.
- `LibrarySortOption.remainingTime`; `LibraryViewModel.sorted(_:by:reversed:)`.
- `LibraryFilter` (+ `LibraryStatusFilter`, `LibraryAvailabilityFilter`, `LibrarySourceFilter`, each with
  `title`; `LibrarySourceFilter.source(of:)`), `LibraryFilter.sources(in:)`, and
  `resetting(availableSources:availableLists:)` for the "selected Source or List has no books left" rule.
- `LibrarySearch.results(query:in:)` (`Services/`), `LibraryLists` (`upNext`, `normalized`,
  `existingNames(in:)`, `count(of:in:)`, `contains`, `add`, `remove`, `toggle`,
  `rename(_:to:context:)`, `delete(_:context:)`, `absorb(_:into:)`; `LibraryListError`
  `.emptyName` / `.reservedName`).
- `BookDetailsEdit` (`init(snapshotOf:)`, `apply(to:)` returning the previous values, `restore(to:)`,
  `applyAndSave(to:in:)`). `LibraryViewModel` gains `renameSeriesNameInput` / `renameSeriesSequenceInput`,
  and `commitRename(modelContext:)` (saves; a failed save restores all four fields and alerts).
  `commitRename()` with no context still just writes the fields.
- `LibrarySettingsKey` (`hideFinished`, `librarySortReversed`, `favoritesSortReversed`, `searchScope`),
  `LibrarySearchScope` (`.books`, `.moments`, `storageKey`) in `PlaybackSettings.swift`.
- ABS: `ABSBookMetadata.series: ABSSeriesList?`, `firstSeries: ABSSeriesEntry?`;
  `AudiobookshelfLibraryService.fillSeries(of:from:fallbackSequence:)`; `addToLibrary` takes
  `fallbackSequence:`.
- `LibraryBookVisibility` lives in `ContentView.swift` (UI), so the D5 overload is the UI agent's.

Gaps decided (small, not in D1–D9):
- Author sort keeps the old fallback (an empty author sorts by its title), then series name (books with
  a series before those without), `SeriesSequence`, title. Reverse flips this whole chain; the id
  tie-break never flips.
- Remaining Time: finished and `totalDuration <= 0` books sort last in either direction, by title then id.
- `LibraryFilter.isActive` counts `hideFinished`, so Clear Filters also clears it.
- Search tiers use the first query word (title prefix, title contains, rest). The empty-query "recent"
  list and rank ties use `lastPlayedAt ?? createdAt` (the Recently Played sort key).
- `BookDetailsEdit`: an empty series name clears the book number too. `absorb` carries a sequence
  only with its series (never pairs a sequence with another series' name).
- A list rename or delete that finds no carrying row is a no-op (no save). Up Next throws
  `.reservedName` from `rename` / `delete`; renaming another list onto "up next" merges into Up Next.
- ABS sequence may arrive as a JSON number; it is kept as text ("3", "1.5").

ABS 2.36.1 `series` shapes (server source, tag `v2.36.1`; `Book.js`, `LibraryItem.js`,
`libraryItemsBookFilters.js`):
- `GET /api/items/<id>?expanded=1`: `media.metadata.series` is an **array** of `{id, name, sequence}`
  (`oldMetadataToJSON`); `sequence` is a string or `null`. `seriesName` (a "Name #1, Other" string) is
  there too and is not parsed.
- `GET /api/libraries/<id>/items` (the minified list, also with `collapseseries=0`): metadata has only the
  `seriesName` string, **no `series` key**, unless the list is filtered by `series.<id>`; then
  `LibraryItem.getByFilterAndSort` sets `media.metadata.series` to a single **object**
  `{id, name, sequence|null}` (not an array).
- `GET /api/libraries/<id>/series?minified=0` (group pages): books are the series' items; the app
  reads each book's top-level `sequence`. `ABSBookGroup.readingOrder` and Author sort share
  `SeriesSequence.compare`.
- Lenient decoding covers all of these and a missing key, null, or garbage (never fails the page).
  Fill on row creation uses the first series entry, falling back to the group item's `sequence`
  (`summary.sequence` in `ABSBookDetailViewModel`) when the entry has none; the detail load backfills a
  row with no series. Never overwrites a series already set.

## E2E & Docs layer

Fixtures (`Pageless/App/E2EFixtures.swift`):
- `-e2e-library-mix` seeds eight books beside the two standard ones (table in
  `e2e/tests/library-search-filters.e2e.ts`, description in `e2e/README.md`). The books use the
  folder names the tests address (`E2E-Finished-Book`, `E2E-In-Progress-Book`,
  `E2E-Listened-Only-Book`, `E2E-Harbour-One/Two/Ten`, `E2E-Free-Stream-Book`,
  `E2E-Shelf-Server-Book`). It writes `seriesName`, `seriesSequence` and `listNames` straight onto
  the models.
- `-e2e-reset-fixture` also clears `librarySearchScope`, `libraryHideFinished`,
  `librarySortReversed`, `favoritesSortReversed`, and (beyond the brief) `librarySortOption` and
  `favoritesSortOption`: the sort keys persist across launches, so a test that picks Title would
  otherwise leave every later reset run sorted by title.
- `-e2e-root-width <points>` plus `View.e2eRootWidth()` (DEBUG, in `E2EFixtures.swift`). **One line
  is still needed outside E2E's paths**, in `Pageless/App/PagelessApp.swift`, after
  `.appAppearance(appearance)` on `PagelessRootView(...)`:
  ```swift
  #if DEBUG
  .e2eRootWidth()
  #endif
  ```
  Until it lands, the two 320 pt cases in `accessibility-layout.e2e.ts` fail on the window-bounds
  assertions (the app stays 402 pt wide).

Tests: `library-search-filters.e2e.ts` (new, 12 cases), `moment-search.e2e.ts` (opens through
`openLibrarySearch(screen, 'moments')`), `accessibility-layout.e2e.ts` (the search button, plus three
filter-bar / empty-state / search-row cases: 402 pt large text, 320 pt default, 320 pt large text),
`library.e2e.ts` (Edit Details by id). Shared helpers in `native-actions.ts`: `openLibrarySearch`,
`scopeSegment`, `chooseFilter`.

Things the first run may need to adjust (nothing was run):
- `librarySearch.scope.*` is set on the `Text` inside a segmented `Picker`; UIKit may not expose it,
  so `scopeSegment` falls back to the segment's title (`Books` / `Moments`) as a button.
- Menu entries are `Picker` options and a `Toggle`; `chooseFilter` taps the last button with the
  entry's name, because a chip showing a value carries the same words.
- Order assertions use only the first card (`Remaining Time`, `Reverse Order`) and one grid row
  (`Author` keeps Harbour One and Two on the first row, Ten after), since the grid is lazy.
- `Listened Only` relies on `listenedDuration > 0` with no progress marker counting as in progress
  (the D6 rule); the Not Started filter test relies on Play moving `Another Book` out of it after
  about a second of listening.

Docs touched: `icloud-sync.md` (new "Series and lists"), `audiobookshelf.md` (shared comparator,
series shapes and fill), `system-surfaces.md` ("Library search"), `e2e/README.md`, `e2e/COVERAGE.md`,
`support.md` (four FAQ entries; last-updated date moved). The support Gist mirror is the
orchestrator's.

Open: the library filter, sort and list rules (D6) and "the detail screen is pushed by value"
have no `docs/ios/` home. `AGENTS.md` → Architecture could take one bullet, or a new
`docs/ios/library.md` (its Feature references list would then name it).

## Run log

- 2026-11-29: Neon `high` decision review skipped: Antigravity quota reached (resets in about
  98 hours). A second Opus 5.5 `high` review on the other Claude account took its place. Later
  Neon roles in this slice go to Claude until the quota resets.
