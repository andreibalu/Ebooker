# Slice 09 notes: Audiobookshelf & LibriVox Discovery Polish

Temporary. Fold durable rules into `docs/ios/audiobookshelf.md` and `docs/ios/free-books.md` before merge, then delete.

## Already shipped (slice 07), so out of scope here

`ABSBookMetadata.series` lenient decoding (array / object / junk, string or number `sequence`) and filling
`Audiobook.seriesName`/`seriesSequence` on add and on detail load (`docs/ios/audiobookshelf.md` → Item decoding).
This slice only adds the series **id** and the series link on the detail screen.

## Decisions (after review: Opus 5.5 `high` of record + Gemini 4 Neon `high`)

Server facts the reviews confirmed (advplyr/audiobookshelf `server/models/User.js`, `MeController.js`): `GET /api/me`
returns `bookmarks: [{libraryItemId, title, time, createdAt}]` on every server version; `POST
/api/me/item/<id>/bookmark {time, title}` at a time that already exists returns that bookmark and overwrites its title
(no duplicate); `PATCH` same body; `DELETE /api/me/item/<id>/bookmark/<time>`. Time is matched **exactly** (`==`), floats
are stored as sent; an empty/missing title or a null/NaN time is rejected (400).

### ABS

1. **Series link.** `ABSSeriesEntry` gains `id: String?` (lenient, blank → nil). `ABSBookDetailView` shows one row per
   series under the narrators ("Book 2 · The Expanse", or the name alone), `ForEach` keyed by offset. With an id it pushes
   `ABSGroupRoute(libraryID:, kind: "series", title: name, groupID: id)`; without one, or while `isOffline`, it is plain
   text. No "next in series" this slice.
2. **Progress and downloaded badges.** All Books tiles, search results and Recently Added pass
   `viewModel.progress(for:)`. `ABSBookGroupView` *book list* screens load `allMediaProgress()` with their items (same
   cache rules; group index screens don't) and pass progress to rows and to `ABSBookDetailView`. The progress bar shows
   only when `isFinished || progress > 0`. A downloaded glyph (`arrow.down.circle.fill`) marks tiles/rows whose item id
   matches a library row that is `isDownloaded` **and** passes the server-origin check; because tiles use
   `.accessibilityElement(children: .ignore)`, "Downloaded" is folded into the tile's own `accessibilityLabel`.
3. **View in Library.** `ABSBookDetailView` shows "View in Library" (`ABSSecondaryButtonStyle`) when
   `libraryBook != nil`, pushing by value (`LibraryBookRoute`, already registered on `ContentView`'s stack) rather than a
   view-destination link.
4. **Sort.** `enum ABSBrowseSort: String, CaseIterable { case title, recentlyAdded, author, duration }` in
   `Models/PlaybackSettings.swift`, stored in `@AppStorage("absBrowseSort")`. Title (default); Recently Added
   (`addedAt` desc); Author (`displayAuthor`, then title); Duration (shortest first). Missing `addedAt`/duration sort
   last. Ties break by title, then id. Applies to All Books and search results. The Sort menu lives in the All Books /
   results section header, not the control row (320 pt + Button Shapes).
5. **Search.** `ABSBookMetadata` decodes `seriesName: String?` (minified list). Local search matches title, subtitle,
   author, narrator, decoded series names and `seriesName` as plain text, case- and diacritic-insensitive. Search
   prompt copy mentions narrator and series.
6. **Bookmark sync** (`Services/ABSBookmarkSync.swift`, `@MainActor`, `static let shared`).
   - **Link lives on the synced `Moment`**, as optional private backing fields with computed accessors (CloudKit-shaped,
     `SchemaCompatibilityTests` must pass): `_absBookmarkTime: Double?` (server value, exact), `_absBookmarkTitle:
     String?` (last synced title), `_absBookmarkScope: String?` (token-free hash of server origin + user id),
     `_absBookmarkImported: Bool?`, `_absBookmarkDetached: Bool?`. This makes links, detachment and dedupe identical on
     every device and survive reinstall/reconnect. **Schema change → deploy CloudKit schema to Production after merge.**
   - **Planner is a pure function** (`ABSBookmarkPlanner.plan(moments:, bookmarks:, scope:, trackDurations:,
     itemDuration:) -> [Action]`) with unit tests written first; the service only executes actions.
   - **Eligibility (skip the whole item otherwise):** toggle on for the current scope; the row passes the same
     server-origin check as `progressSnapshot`/`reconcileBeforeResume` (`AudiobookshelfLibraryService`); not archived;
     every track has duration > 0; summed track durations within 1 s of the item's `media.duration` when known. Reconcile
     is per `absItemID` across every row that carries it. Moments linked under another scope are left alone.
   - **Match:** server bookmarks pair **1:1** with unlinked moments, nearest first, within ≤ 1 s of the moment's global
     time (`AudiobookshelfLibraryService.globalTime`). Pairing stores the server's exact time and title.
   - **Pull:** an unmatched server bookmark becomes a new `Moment` (track/offset from global time, label = title,
     `createdAt` = server `createdAt`), `imported = true`. Bookmarks past the end are skipped.
   - **Push create:** an unlinked, non-detached moment with no match is POSTed with `time = floor(global)` and title =
     trimmed label or "Saved Moment" when empty, then linked to the time sent. A moment within 1 s of a bookmark that is
     already linked to another moment stays local-only (no POST, no link) — one bookmark per second.
   - **Rename:** local label ≠ synced title → PATCH with the stored exact time. Local label == synced title and server
     title differs → adopt the server title (server-side rename pull).
   - **Deletes go only through an explicit outbox.** The single user delete site (`AudiobookDetailView`) and any other
     user-initiated moment delete call `ABSBookmarkSync.shared.momentWillBeDeleted(_:)` before `modelContext.delete`,
     which queues `(scope, itemID, exactServerTime)` in a scoped, token-free UserDefaults outbox (like the progress
     outbox; cleared on disconnect/switch). A moment that is merely missing (Remove from Library, iCloud cascade, another
     device's cleanup) **never** causes a server call. The outbox is flushed before the next pull so a queued delete is
     never re-imported; a DELETE is skipped if another live moment still links the same time.
   - **Server-side delete:** a linked bookmark missing from the server deletes its moment only if it is imported and
     untouched (label == synced title; no notes, categories, quote, characters, mood, pin or transcript). Otherwise the
     moment is kept and marked detached (never pushed again).
   - **Deterministic dedupe:** among moments with the same scope and `_absBookmarkTime` on one item, the lowest
     `id.uuidString` keeps the link. A losing copy is deleted only if imported and untouched; otherwise its link is
     cleared and it is marked detached. Cleanup deletes never enter the outbox.
   - **Times:** PATCH/DELETE reuse the stored server value formatted as its shortest exact representation (`42`, `42.5`),
     never re-floored.
   - **Errors:** each pass reads `GET /api/me` once (shared across items in a batch); failure stops the pass with state
     unchanged; 404 on PATCH/DELETE drops that action (and DELETE outbox entry); 400 drops the action; 401 uses the
     existing refresh; offline/5xx stops and retries on the next trigger.
   - **Triggers:** `AudiobookDetailView` and `ABSBookDetailView` load for a library ABS book; after add/download;
     after moment creation at `PlayerViewModel.commitMoment`, `SaveMomentIntent`, `CarPlayCoordinator.saveCarPlayMoment`;
     after rename (`MomentRow`); the same foreground/connectivity/connect flush points as `ABSProgressReporter`
     (`reconcileAll`, debounced). One pass in flight per item. The service gets its `ModelContainer` from `AppDelegate`.
7. **Sync Bookmarks toggle: opt-in, default OFF**, stored per scope (server + user) next to the account, not one global
   key. In `ABSServerSettingsView` with a footer: moment titles on Audiobookshelf books are copied to your server and
   bookmarks there appear as moments; anyone who administers the server can read them; notes and transcripts are never
   sent. Turning it on runs `reconcileAll`. Off: no calls, no outbox recording; nothing deleted anywhere. A bookmark
   deleted locally while off may come back on re-enable (documented, accepted).
8. **Client endpoints:** `bookmarks(expectedAccount:) -> [ABSBookmark]` (`GET /api/me`, never cached), `createBookmark
   (itemID:time:title:expectedAccount:)`, `updateBookmark(itemID:time:title:expectedAccount:)`, `deleteBookmark(itemID:
   time:expectedAccount:)` with `time: Double`, all through the existing auth/refresh path; titles trimmed and
   non-empty.

### LibriVox

9. **Library-status badges.** One `@Query` of `Audiobook`s filtered **in memory** (`#Predicate` can't see private
   backing fields) to `isInActiveLibrary` rows with a `catalogId`, folded into `[catalogId: LibriVoxLibraryStatus]`
   keeping the max of finished > downloaded > inLibrary across duplicate rows. Used by browse rows, chart rows,
   collection rows and Saved for Later cards. Trailing glyph + accessibility label ("Finished", "Downloaded",
   "In Library").
10. **Sort.** `enum LibriVoxSort: String { case relevance, title, shortest, longest }`, stored in
    `@AppStorage("librivoxSort")` (relevance never stored; offered and default only while a text query is active).
    Sorting happens on the full matched set **before** `prefix(limit)` in `LibriVoxCatalogSync`, the merged live +
    cached list is sorted as one set, changing the sort reruns the query, `totalTimeSecs == 0` sorts last in both
    duration orders, and the partial-results notice stays. The Sort menu appears only with results.
11. **Clear Filters.** A "Clear" pill pinned at the leading edge of the filter row (outside the horizontal scroll)
    whenever language, genre or length is set; resets those three only and reruns the query.
12. **Wishlist ("Saved for Later").** Local-only, per device: ordered `[String]` of LibriVox ids in UserDefaults behind
    `LibriVoxWishlist` (`@Observable`, `static let shared`), newest first, capped at 200. No SwiftData, no CloudKit. A
    bookmark toolbar button on `LibriVoxBookDetailView` toggles it. A "Saved for Later" rail above Collections, hidden
    when empty, shows cards (status badge, `.dynamicTypeSize` capped like the other rails): cache first, missing ids
    fetched once per session and seeded like collections; ids that still can't be resolved show an "Unavailable" card
    the user can remove (never dropped silently). Adding to Library doesn't remove the save. `free-books.md` says it is
    per device and not restored by iCloud.

### Testing and fixtures

13. `e2e/support/fake-audiobookshelf.ts` behaves like the real server: items carry `series` (with ids) and
    `seriesName`; `GET /api/me` returns bookmarks; POST at an existing time overwrites the title; PATCH/DELETE on a
    missing time → 404; empty title → 400; exact time match; calls recorded for assertions. E2E: series link, progress on
    All Books, downloaded badge, sort, View in Library, toggle off sends nothing, pull → moment, create → POST, rename →
    PATCH, delete → DELETE, server delete keeps a touched moment, Remove from Library then re-add sends no DELETE, two
    moments in the same second; LibriVox status badge, duration sort, Clear pill, wishlist add/remove across relaunch.
14. Unit tests (written before the planner): series id decoding; planner cases — match within tolerance (no duplicate),
    1:1 nearest pairing, same-second second moment stays local, float server time preserved for PATCH/DELETE, missing
    moment never yields DELETE, outbox delete not re-imported, server delete deletes untouched imported / detaches
    touched, deterministic dedupe on both devices keeps exactly one, server rename adopted, ineligible rows (zero-duration
    track, duration mismatch, other scope) produce no actions.

### Public docs

15. `support.md`: ABS sort, series link, bookmark sync (opt-in) and that removing a book never deletes server bookmarks;
    LibriVox sort, Clear, Saved for Later (device-only). `privacy-policy.md`: with Sync Bookmarks on, moment titles on
    Audiobookshelf books go to the user's own server (admins can read them); the wishlist stays on the device. Update
    both Gists. `EULA.md` unchanged.

Decision 6 was not re-reviewed separately after amendment; the PR review rounds carry it.

## Cross-layer API (code against these names; the owning layer commits them)

ABS core (owner: core implementer):
- `ABSSeriesEntry.id: String?`, `ABSBookMetadata.seriesName: String?`
- `enum ABSBrowseSort` (above); `ABSBrowseViewModel.sort: ABSBrowseSort` (view writes it from `@AppStorage`);
  `allBooks` and `searchResults` apply it; `static func sorted(_ items:, by:) -> [ABSLibraryItem]`.
- `ABSBookmarkSync.shared`: `isEnabled: Bool` (get/set, current scope; observable), `reconcile(itemID: String) async`,
  `reconcileAll() async`, `momentWillBeDeleted(_ moment: Moment)`, `momentDidChange(_ moment: Moment)`.
- `AudiobookshelfLibraryService.isOnConnectedServer(_ book: Audiobook) -> Bool` (the origin check, extracted).

Accessibility identifiers (E2E codes against these): `abs.detail.series`, `abs.detail.viewInLibrary`,
`abs.browse.sort`, `abs.settings.syncBookmarks`; `librivox.row.status`, `librivox.sort`, `librivox.filters.clear`,
`librivox.detail.wishlist`, `librivox.savedForLater`, `librivox.savedForLater.card`.

## Core implementation

ABS core is built: series id and `seriesName`, `ABSBrowseSort` with the view-model sort and wider search,
progress on `ABSBookGroupViewModel` book lists (`progress(for:)`), `isOnConnectedServer`, the bookmark client
endpoints, five synced `Moment` fields, `ABSBookmarkPlanner` (pure) and `ABSBookmarkSync` (passes, outbox, toggle),
with hooks at every moment create, rename and delete site and at the foreground, connectivity and connect flush points.
`ABSBookDetailView` calls `reconcile(itemID:)` itself after load, add and download.

Gaps in the decisions, and how they were closed (fold into `audiobookshelf.md`):

- **User id vs. toggle.** The saved connection holds no user id. A link's scope is the hash of server origin + the
  `id` that the pass's own `GET /api/me` returns. The toggle must work offline, so it is keyed by hash of server URL +
  username; the last seen scope per account is remembered to filter queued deletes.
- **Imported ids sort last** (`FFFFFFFF-…`). "Lowest id keeps the link" would otherwise let another device's
  imported copy beat the moment it was copied from about half the time, leaving both on screen.
- **Detached moments** still pair with a bookmark that reappears at their place (so nothing is imported beside them),
  but never POST or PATCH, and are never removed automatically.
- **A link that appears mid-pass** (iCloud) is assumed to exist on the server; its absence from the older list is not
  a server delete.
- **Delete during an in-flight POST** is remembered and queued once the POST returns.
- **Eligibility:** one ineligible row (other server, archived, bad or differing track list) skips the whole item. The
  item is fetched for its live duration only when a first plan has something to do.
- **Bookmark decoding is strict** on item id and time: a silently skipped entry would read as a server delete.
- **Author sort** puts books with no author last, like missing dates and durations.
- A token refresh that finds the connection switched no longer retries the old request on the new one.

For E2E and docs:

- `E2EFixtures` reset should also remove `abs.bookmarkSync.enabled`, `abs.bookmarkSync.scopes` and
  `abs.bookmarkOutbox`.
- Sync needs `-e2e-online`. The fake `GET /api/me` needs `id` and `bookmarks[].{libraryItemId, time, title,
  createdAt}`, and an item's `media.duration` within 1 s of its tracks' sum.
- Isolated tests: `ABSBookmarkPlannerTests` (rules) and `ABSBookmarkSyncTests` (server errors, delete racing a create,
  mid-pass link, shared time, refused delete, disconnect, foreign row, payload), which E2E can't time or provoke. Sort
  and narrator/series search have no unit tests; E2E should assert them.
- Schema change: `Moment._absBookmarkTime/_absBookmarkTitle/_absBookmarkScope/_absBookmarkImported/
  _absBookmarkDetached`. Deploy the CloudKit schema to Production after merge.

## LibriVox

Decisions 9–12 are built across `LibriVoxCatalogSync.swift`, `LibriVoxWishlist.swift`, `BrowseLibriVoxViewModel.swift`, and `Views/FreeBooks/*`:

- **Library-status badges (Decision 9):** `LibriVoxLibraryStatus` + `LibriVoxStatusBadge` (`librivox.row.status`) in `LibriVoxBookRow.swift`. `BrowseLibriVoxView` and `LibriVoxCollectionView` each keep one `@Query` of `Audiobook`s filtered in memory to `isInActiveLibrary` with non-empty `catalogId`, folding duplicate rows to `max` priority (`finished` > `downloaded` > `inLibrary`). Shown trailing on browse/search rows, collection rows, and Saved for Later cards with accessibility labels `"Finished"`, `"Downloaded"`, and `"In Library"`. In `BrowseLibriVoxView.chartRow`, the badge sits beside the `NavigationLink` in the outer `HStack` so `librivox.row.status` remains directly queryable in accessibility trees.
- **Sort (Decision 10):** `LibriVoxSort` (`relevance`, `title`, `shortest`, `longest`) lives in `LibriVoxCatalogSync.swift` and persists non-relevance choices via `@AppStorage("librivoxSort")`. `.relevance` is never stored, is offered only when a text query is active, and is the default for each new text query (in-session overrides reset when the text query clears). `LibriVoxCatalogStore.search` sorts the full matched set before `prefix(limit)`; merged live + cached results in `BrowseLibriVoxViewModel.performSearch` sort as one set with the same comparator; `totalTimeSecs <= 0` sorts last in both `shortest` and `longest`; changing sort reruns the query immediately; partial-results notice stays; the Sort menu (`librivox.sort`) renders in `resultsHeader` only when results are non-empty.
- **Clear Filters (Decision 11):** `librivox.filters.clear` pill pinned at the leading edge of `filterRow` outside the horizontal `ScrollView` whenever language, genre, or length is set; resets only those three filters and reruns the query.
- **Saved for Later wishlist (Decision 12):** `LibriVoxWishlist.shared` (`@MainActor @Observable`, UserDefaults key `librivox.wishlistIDs`, newest first, deduplicated, capped at 200; no SwiftData, no CloudKit). Toolbar bookmark button (`librivox.detail.wishlist`) on `LibriVoxBookDetailView` toggles it; adding to Library keeps the save. `BrowseLibriVoxView` renders a `Saved for Later` rail (`librivox.savedForLater`, cards `librivox.savedForLater.card`) above Collections (hidden when empty), capped at `.dynamicTypeSize(...DynamicTypeSize.xxxLarge)`. `BrowseLibriVoxViewModel.loadWishlistBooks` resolves cache-first, fetches missing IDs at most once per session and seeds them via `LibriVoxCatalogSync.seed`, and unresolved IDs render an `"Unavailable"` card with an inline Remove button.

For E2E and docs:

- `E2EFixtures` reset should also remove `"librivoxSort"` and `LibriVoxWishlist.storageKey` (`"librivox.wishlistIDs"`) so E2E runs start clean.
- Fold into `docs/ios/free-books.md`: Saved for Later is per-device (`UserDefaults`) and not synced or restored by iCloud; sort order and zero-duration-last rule; leading Clear pill.
- Isolated unit tests: `LibriVoxSortTests` (4 tests: sort before limit cut, zero duration last, merged live+cached sorted as one set, relevance ranking) and `LibriVoxWishlistTests` (3 tests: newest-first + dedupe + blank ignore, 200 cap dropping oldest, toggle + persistence across instances). Updated `BrowseLibriVoxViewModelTests.genreFilterDuringSyncUsesLiveFeedMergedWithCache` for unified title sorting on merged results.

## ABS UI

Implemented across `ABSComponents.swift`, `ABSBrowseView.swift`, `ABSBookDetailView.swift`, `ABSBookGroupView.swift`, and `ABSServerSettingsView.swift`:

- **Series rows/link (`ABSBookDetailView`):** One row per `ABSSeriesEntry` under narrators (`ForEach` by offset), formatted `"Book <seq> · <name>"` or `<name>`. Pushes `ABSGroupRoute(libraryID:, kind: "series", title:, groupID:)` when `id` is non-empty and online; plain text otherwise. Identifier `abs.detail.series`.
- **Progress & downloaded badges (`ABSComponents`, `ABSBrowseView`, `ABSBookGroupView`):** Shared `ABSProgressDisplay` computes `barFraction(for:)` (`isFinished || progress > 0`), `accessibilityText(for:)`, and `downloadedItemIDs(in:)` (checking `isDownloaded` + `AudiobookshelfLibraryService.isOnConnectedServer(_:)`). All Books, Search Results, Recently Added, Continue Listening, and `ABSBookGroupView` book lists now pass progress + downloaded state. `ABSBookTile` overlays `arrow.down.circle.fill` on the cover and folds `"Downloaded"` into its combined `accessibilityLabel`; `ABSBookGroupView` shows the trailing glyph, progress bar, and passes `viewModel.progress(for:)` to `ABSBookDetailView`.
- **View in Library (`ABSBookDetailView`):** When `libraryBook != nil`, renders `NavigationLink(value: LibraryBookRoute(book:))` with `ABSSecondaryButtonStyle` and identifier `abs.detail.viewInLibrary`.
- **Sort & search prompt (`ABSBrowseView`):** Sort menu (`abs.browse.sort`) in the `All Books` / results section header bound to `@AppStorage("absBrowseSort")` → `viewModel.sort`, capped at `.xxxLarge` alongside `ABSSectionHeader` (which is also capped at `.xxxLarge` for AX3 legibility). Search prompt updated to `"Search titles, authors, narrators, or series…"`.
- **Bookmark sync UI & triggers (`ABSServerSettingsView`, `ABSBookDetailView`):** Added "Sync Bookmarks" `SettingsToggleRow` (`abs.settings.syncBookmarks`) bound to `ABSBookmarkSync.shared.isEnabled` (turning on triggers `reconcileAll()`) and the required `SettingsCardFooter`. `ABSBookDetailView` triggers `ABSBookmarkSync.shared.reconcile(itemID:)` on load when in library, and after add, download, and initial play.
- **Note for E2E:** `e2e/tests/audiobookshelf.e2e.ts` line 51 (`getByRole('button', 'Dune of Fixtures, by E2E Herbert, 40 percent listened')`) now matches 2 nodes (Continue Listening + All Books) because All Books tiles now show progress; E2E will need `.first()` there.
