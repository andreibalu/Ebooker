# Slice 09 notes: Audiobookshelf & LibriVox Discovery Polish

Temporary. Fold durable rules into `docs/ios/audiobookshelf.md` and `docs/ios/free-books.md` before merge, then delete.

## Already shipped (slice 07), so out of scope here

`ABSBookMetadata.series` lenient decoding (array / object / junk, string or number `sequence`) and filling
`Audiobook.seriesName`/`seriesSequence` on add and on detail load (`docs/ios/audiobookshelf.md` → Item decoding).
This slice only adds the series **id** and the series link on the detail screen.

## Proposed decisions (before decision review)

### ABS

1. **Series link.** `ABSSeriesEntry` gains an optional `id` (decoded leniently like the rest). `ABSBookDetailView`
   shows one row per series ("Book 2 of The Expanse", or the name alone without a sequence) under the narrators. With an
   id it pushes `ABSGroupRoute(libraryID:, kind: "series", title: name, groupID: id)`; without one it renders as plain
   text. No "next in series" button this slice.
2. **Progress and downloaded badges.** `ABSBrowseView` All Books tiles and search results pass
   `viewModel.progress(for:)?.progress`. `ABSBookGroupView` loads `allMediaProgress()` alongside its items (same cache
   rules) and passes progress to rows and to `ABSBookDetailView`. A downloaded badge (small `arrow.down.circle.fill`
   glyph, accessibility label "Downloaded") shows on any ABS tile/row whose `absItemID` matches a library row with
   `isDownloaded == true`, from one `@Query` of ABS books turned into a `Set<String>` at the screen level.
3. **View in Library.** `ABSBookDetailView` shows a "View in Library" button (same look as LibriVox's) when
   `libraryBook != nil`, pushing `AudiobookDetailView`.
4. **Sort.** All Books gets a sort menu: Title (default), Recently Added (`addedAt` desc), Author (`displayAuthor`
   then title), Duration (shortest first). Stored in `@AppStorage("absBrowseSort")`, raw-value enum in
   `PlaybackSettings.swift`. Applies to All Books and to search results. Ties break by title, then id.
5. **Search.** Local search matches title, subtitle, author, narrator and the series names present on the item
   (diacritic- and case-insensitive). The minified list response carries only the `seriesName` string, so search
   also matches that string as plain text (it is matched, never parsed).
6. **Bookmark sync: state-diff reconcile, not per-call hooks.** A new `ABSBookmarkSync` service reconciles one ABS
   book at a time by comparing three things: the book's local `Moment`s, the server's bookmarks for that item
   (`GET /api/me` → `bookmarks`, filtered by `libraryItemId`), and a per-device **link map** in UserDefaults
   (scoped by server + user, token-free, cleared on disconnect or server/user switch like the progress outbox):
   `[absItemID: [momentID: Link(serverTime: Double, lastSyncedTitle: String, origin: .local | .imported, state: .linked | .serverDeleted)]]`.
   Reconcile rules, in order:
   - **Match.** Global time for a moment = `AudiobookshelfLibraryService.globalTime(trackIndex:timeInTrack:trackDurations:)`.
     A server bookmark matches an unlinked moment when `|global − time| ≤ 1 s`; the pair becomes linked. No new moment.
   - **Pull.** A server bookmark that matches nothing and is not a pending delete becomes a new `Moment` (track index and
     offset from the global time; label = server title; `createdAt` = server `createdAt`), linked with origin `.imported`.
     Bookmarks past the book's end are skipped.
   - **Push create.** An unlinked local moment with no server match is POSTed (`{time: floor(global), title: label}`)
     and linked with the time actually sent. Before POSTing, the reconcile has just read the server list, so a moment
     another device already pushed links instead of duplicating.
   - **Push edit.** A linked moment whose label differs from `lastSyncedTitle` is PATCHed (`{time, title}`).
     Moment time never changes after creation, so no time edits.
   - **Push delete.** A link whose moment no longer exists **while the book row still exists** sends
     `DELETE /api/me/item/<id>/bookmark/<time>`, then drops the link. When the book row itself is gone (Remove from
     Library), its links are dropped with no server call: removing a book never deletes server bookmarks.
   - **Server delete.** A linked bookmark missing from the server keeps the local moment (never lose a local Moment)
     and marks the link `.serverDeleted`, so the moment is not pushed back. A later label edit does not resurrect it.
   - **Duplicate cleanup (iCloud race).** If an `.imported` moment this device created and never renamed lies within
     1 s of another moment on the same book, the imported one is deleted and the other inherits its link. Only
     imported-and-unedited moments are ever deleted by sync.
   Failures leave the state as it was; the next reconcile retries (that is the offline queue). 4xx on a single
   bookmark drops that action; 401 goes through the existing refresh; offline/5xx stops the pass.
   **Triggers:** detail screen load for a library ABS book, after add/download, after `commitMoment`/
   `SaveMomentIntent` and moment delete/rename on an ABS book (fire-and-forget), and on the same foreground/
   connectivity flush points as `ABSProgressReporter`. One pass in flight per item.
   **Only this device's view of authorship matters:** any device may push any unlinked moment, because the pre-read
   makes it idempotent within the 1 s tolerance.
7. **Bookmark sync toggle.** `ABSServerSettingsView` gets "Sync Bookmarks" (default on, `@AppStorage`). Off: no
   reconciles; nothing is deleted anywhere. Turning it on runs a reconcile for every library ABS book.
   Only the moment label is sent (never notes, transcripts, quotes, categories).
8. **Client endpoints.** `AudiobookshelfClient.bookmarks()` (`GET /api/me`, not cached),
   `createBookmark(itemID:time:title:)` (POST), `updateBookmark(itemID:time:title:)` (PATCH),
   `deleteBookmark(itemID:time:)` (DELETE `/api/me/item/<id>/bookmark/<time>`), all through the existing auth/refresh
   path, with an `expectedAccount` guard like `updateProgress`. Time is sent as an integer number of seconds.

### LibriVox

9. **Library-status badges.** `BrowseLibriVoxView`, `LibriVoxCollectionView` and the Saved for Later section build one
   `LibriVoxLibraryStatus` lookup (`[catalogId: .inLibrary | .downloaded | .finished]`) from a single `@Query` of
   free books with a `catalogId`, considering only `isInActiveLibrary` rows. Priority: finished > downloaded > in
   library. Rows show a small trailing glyph with an accessibility label ("Finished", "Downloaded", "In Library").
10. **Sort.** `LibriVoxSort`: Title, Shortest, Longest, and Relevance (offered and default only while a text query is
    active; the existing rank order). Applied in `LibriVoxCatalogSync` local queries and to merged live-feed results.
    Stored in `@AppStorage("librivoxSort")` (Relevance is never stored; with no query it falls back to the stored one).
11. **Clear Filters.** A "Clear" pill appears in the filter row whenever language, genre or length is set; it resets
    all three (not the search text, not the sort) and reruns the query.
12. **Wishlist ("Saved for Later").** Local-only, per device: an ordered `[String]` of LibriVox ids in UserDefaults
    behind `LibriVoxWishlist` (`@Observable`, `static let shared`), newest first, capped at 200. No SwiftData model,
    no CloudKit, no schema change. A bookmark toolbar button on `LibriVoxBookDetailView` toggles it. A horizontal
    "Saved for Later" rail in `BrowseLibriVoxView` above Collections shows saved books (cache first, missing ids fetched
    and seeded like collections, cached subset offline) and hides when empty. Adding a book to the Library does not
    remove it from the wishlist; its row shows the status badge and the user removes it.

### Testing and fixtures

13. `e2e/support/fake-audiobookshelf.ts` gains series ids on items, `GET /api/me` with bookmarks, and
    POST/PATCH/DELETE bookmark routes that record calls for assertions. E2E covers: series link opens the series
    screen, progress on All Books, downloaded badge, sort, View in Library, bookmark pull → moment, moment create →
    POST, rename → PATCH, delete → DELETE, server-deleted bookmark keeps the moment; LibriVox status badge,
    duration sort, Clear pill, wishlist add/remove across relaunch.
14. Isolated unit tests only for the reconcile planner (pure function: moments + server bookmarks + links → actions)
    and series id decoding. Concrete failures: duplicate moment on match within tolerance, resurrection after server
    delete, server delete on book removal, deleting a user-edited moment in duplicate cleanup.

### Public docs

15. `support.md`: ABS sort, series link, bookmark sync and its toggle; LibriVox sort, Clear, Saved for Later.
    `privacy-policy.md`: moment labels on Audiobookshelf books are sent to the user's own ABS server (toggle to stop);
    the wishlist stays on the device. `EULA.md` unchanged.
