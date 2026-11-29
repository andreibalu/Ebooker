# Slice 07 notes: Library search, filters, series and lists

Temporary. Fold durable rules into `docs/ios/` and delete before merge.

Spec: `docs/roadmap/slices/07-library-search-filters-and-series.md`.

## Decisions (proposed, pending decision review)

D1. **Naming: "Lists", not "Shelves".** The third library tab is already called "Shelves"
(`LibraryTab.freeBooks`, the LibriVox / Audiobookshelf browse surface), and free-books and ABS
both use "collections". User-made groups are **Lists**, with one built-in list, **Up Next**.
Code follows the UI: `listNames`, `ListPickerSheet`.
Rejected: "Shelves" (two different things with one name in one header row); "Collections"
(collides with LibriVox and ABS collections).

D2. **Schema: three optional synced String columns on `Audiobook`.** `_seriesName`,
`_seriesSequence`, `_listNamesRaw` (JSON `[String]`, the `Moment._categoriesRaw` pattern),
behind computed `seriesName: String?`, `seriesSequence: String?`, `listNames: [String]`.
Setters trim, store nil for empty, and for lists dedupe case-insensitively (first spelling wins),
drop empties, cap each name at 40 characters. `SchemaCompatibilityTests` must pass.
- A list exists while at least one book carries its name; Up Next always shows. There is no list
  entity, so creating a list means adding a first book to it. Rename and delete rewrite every
  `Audiobook` row that carries the name (archived and cloud-only included, so it syncs), saved once.
- Up Next is stored as the literal name `"Up Next"`; a user name that folds to it is the same list.
- Conflict behavior: CloudKit merges per record field, so two devices editing one book's lists
  at once is last-writer-wins for that book. Accepted.
- Merge (`OrphanRestoreService.merge`, deletes the local row): the surviving cloud row takes the
  union of both rows' lists, and takes the local series fields only where its own are nil.
  Restore on import and archived free-book reactivation reuse the row, so nothing to copy.
Rejected: `@Model Shelf` with a many-to-many relationship. CloudKit needs optional inverses on
both sides, the join would sync as its own records with ordering and orphan cases (a list
deleted on one device while another adds a book), archived/cloud-only books would need rules
for list membership, and merge would have to repoint relationships. The JSON column needs none
of that.

D3. **Series order.** `SeriesSequence.compare` (pure, Models or Services): a sequence whose
leading token parses as a decimal (`"1"`, `"2.5"`, `"10"`, `"3a"` → 3) compares numerically,
ties by `localizedStandardCompare` of the full string; non-numeric sequences come after numeric
ones; nil last. **Title sort** keys a book with a series on `seriesName` and then sequence, so a
series' volumes sit together in order where the series name falls alphabetically; books without
a series key on their title. Other sorts ignore series.
Rejected: a separate "Series" sort option (spec keeps the five plus Remaining Time).

D4. **Unified search sheet.** The header magnifying glass opens a new `LibrarySearchView` with
a segmented `Books | Moments` picker at the top. Default Books; the last scope is remembered
(`@AppStorage("librarySearchScope")`), and `-e2e-reset-fixture` clears it. Moments embeds the
existing `MomentSearchView` content unchanged, identifiers included (extract its body into a view
the sheet hosts; `MomentSearchView` keeps working for any other caller). The button's
accessibility label becomes "Search library" and its identifier becomes `librarySearchButton`;
E2E that taps `momentSearchButton` moves to the new id and picks the Moments scope
(`librarySearch.scope.moments`). The header row is unchanged in width (same one icon), so 320pt
and the `ViewThatFits` fallback are unaffected.
Rejected: inline `.searchable` on `ContentView`. The library uses a custom header with no
navigation bar and a paging `TabView`, so `.searchable` would add a bar the layout doesn't have,
and it would search only the current page.

D5. **Book search rules.** `LibrarySearch` (pure): fold query and fields with
`.caseInsensitive, .diacriticInsensitive` (locale-aware `folding`), split the query into words;
a book matches when every word is a substring of at least one of title, author, seriesName,
listNames. Searched set: the books the Library tab would show (`LibraryBookVisibility` with
`.allBooks`), so cloud-only orphans and archived free books never surface. Rank: title-prefix
match first, then any title match, then others; ties by recently played. Empty query shows up to
20 recently played books under "Recent". Row: cover, title, author, series line when set,
progress or Finished pill, downloaded / streaming glyph with an accessibility label, and a Play
button. Tapping a row pushes `AudiobookDetailView` inside the sheet's `NavigationStack`; Play
loads the book, dismisses the sheet and opens the player (the `onOpenPlayer` pattern
`MomentSearchView` uses). Identifiers: `librarySearch.field`, `librarySearch.row.<title>`,
`librarySearch.play.<title>`, `librarySearch.noResults`, `librarySearch.recent`.

D6. **Library filters.** A horizontally scrolling bar of chip `Menu`s under the tab picker, on
the **Library** page only (Favorites already is a filter), running to the screen edges:
- **Status:** All / In Progress / Not Started / Finished, plus a "Hide Finished" toggle in the
  same menu. Finished = `isFinished`; In Progress = not finished and `hasProgressPosition` with
  time or track index above zero; Not Started = the rest. Hide Finished applies only when Status
  is All (choosing Finished shows finished books).
- **Availability:** All / Downloaded (`isDownloaded`) / Streaming (`isStreamingOnly`).
- **Source:** All / My Files / LibriVox (`isFreeBook`) / Audiobookshelf (`isAudiobookshelfBook`),
  shown only when the visible books come from more than one source. A stored source with no books
  left resets to All.
- **List:** All / Up Next / each list name. Always shown (Up Next is built in).
- **Sort:** the existing options plus **Remaining Time** (least left first), and a
  "Reverse Order" toggle. Each tab keeps its own reversed flag (`librarySortReversed`,
  `favoritesSortReversed`, default false), so existing order is unchanged until the user flips it.
  The tab title re-tap menu stays and gains the same toggle; Favorites keeps only that menu.
- Chips show the active value and a filled style when not All; a "Clear" chip appears when any
  filter is active.
- Persistence: sort, reversed and Hide Finished persist (`@AppStorage`, keys in
  `PlaybackSettings.swift`); Status, Availability, Source and List are view state that resets at
  launch, so a forgotten filter never hides books across launches.
- Empty result with filters active: "No Matching Books" with a **Clear Filters** button
  (`libraryFilters.clear`), distinct from the empty-library state. Hide Finished alone hiding
  everything shows the same state.
- The header count stays the unfiltered library count.
- One pure `LibraryFilter` struct (`status`, `availability`, `source`, `listName`,
  `hideFinished`) with `matches(_:)` and `isActive`, applied after `LibraryBookVisibility` in
  `displayedBooks(for:)`. Downloads sections above the grid are unaffected.
- The bar caps Dynamic Type like other fixed chrome and must pass
  `accessibility-layout.e2e.ts` at accessibility sizes, Button Shapes on, 320pt.

D7. **Editing series and lists.**
- Both Edit Book Details alerts (`ContentView` context menu and `AudiobookDetailView`) gain
  "Series" and "Book #" fields next to title and author; one save path through
  `LibraryViewModel.commitRename` (extended) so both screens match.
- Lists: the book context menu gets "Add to Up Next" / "Remove from Up Next" and "Lists…";
  the detail screen gets a Lists row showing the book's lists and opening the same
  `ListPickerSheet`: Up Next first, then lists A–Z, each a checkmark toggle; a "New List" field;
  rename and delete through each row's context menu (delete confirms with "Removes the list from
  N books. The books stay in your library."). Up Next can't be renamed or deleted.
- The detail screen shows "Series name · Book 2.5" under the author when set. Grid cards are
  unchanged.

D8. **Audiobookshelf series.** `ABSBookMetadata` decodes optional `series` (expanded:
`[{name, sequence}]`) and `seriesName` (minified: `"Name #2, Other #1"`, first entry split at the
last `" #"`). The first series fills `seriesName` / `seriesSequence` when an ABS book row is
created, and fills a nil series on an existing ABS row when it is added or downloaded again;
it never overwrites a series the user set. No other ABS sync change.

D9. **Scope edges.** iOS only; Android parity later. Up Next is a list, not a playback queue
(nothing auto-plays the next book). No Spotlight, CarPlay or widget change. `support.md` gets
FAQ entries for search, filters, series and lists; `docs/ios/icloud-sync.md` records the three
columns and the merge rule; privacy and EULA unchanged (library metadata already syncs to the
user's private CloudKit database).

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
