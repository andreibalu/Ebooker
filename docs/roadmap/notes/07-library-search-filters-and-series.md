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

## Run log

- 2026-11-29: Neon `high` decision review skipped: Antigravity quota reached (resets in about
  98 hours). A second Opus 5.5 `high` review on the other Claude account took its place. Later
  Neon roles in this slice go to Claude until the quota resets.
