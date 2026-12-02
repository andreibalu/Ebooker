# Audiobookshelf

Read this before changing the Audiobookshelf (ABS) source: the user's own server, offered in Shelves beside LibriVox. UI lives in `Views/Shelves/Audiobookshelf/`, view models in `ViewModels/ABSViewModels.swift`, the client in `Services/AudiobookshelfClient.swift`, and downloads in `Downloads/ABSDownloadManager.swift`. The [ABS API docs](https://api.audiobookshelf.org/) describe the server side.

## Source and account

- `BookSourceRegistry.sources` always lists ABS. Choosing it before connecting opens `ABSConnectView`. `isConfigured` follows `ABSAccount.shared`, and `ShelvesSourcePreference` falls back to LibriVox while ABS isn't connected.
- `AudiobookshelfClient` is an actor. Login sends `x-return-tokens`; API keys go as Bearer. A 401 on a login session triggers one refresh, shared by concurrent callers. Connecting with an API-key-shaped JWT that gets a 401 maps to `.inactiveAPIKey`.

## Tokens

Tokens live only in the Keychain (`ABSKeychainCredentialStore`).

- `AudioTrack.remoteURLString` for an ABS book is the token-less `storedStreamURL`. `AudioPlayerManager` adds `?token=` at play time through `playbackURL(forStoredURL:)`, which refreshes a login session close to expiry. It re-reads the connection after any await before appending the token, so a token never lands on another server's URL.
- `AudiobookshelfLibraryService.addToLibrary` refuses credential-bearing URLs; download manifests, the progress outbox and the response cache are token-free too. Anything new that stores an ABS URL stores it token-less.

## Item decoding

- `ABSMedia.playableTracks` prefers `tracks` and falls back to `audioTracks`. `expanded=1` item responses carry `tracks` with `audioTracks` null, while playback sessions carry `audioTracks`; reading only one key empties the list and add and download fail.
- The server sends empty strings where it means "none" (narrator, for example); the model treats `""` as nil.
- Series order comes from each book's top-level `sequence`, through `SeriesSequence.compare`. Numeric sequences sort numerically (parsed as `Decimal` in the POSIX locale, so 2.5 falls between 2 and 3 and "10" follows "9"); other text compares with `.numeric, .caseInsensitive`; a book with no sequence follows those that have one, and callers break the remaining ties (group pages by title, Author sort by title then id). `ABSGroupRoute` screens and the Library tab's Author sort both call that one comparator, so a series reads in the same order everywhere. Collections keep server order.
- **Series on a book.** `ABSBookMetadata.series` decodes leniently (`ABSSeriesEntry` also decodes `id: String?`, blank → nil) and never fails the page it arrives in: an array of `{id?, name, sequence?}`, a single object, or nothing usable (missing, null, a string) all decode, and `sequence` may be a string, a number or null (a number is kept as text). The shapes differ per endpoint, which is why: `items/<id>?expanded=1` carries an array; the minified items list has no `series` key at all (only a `seriesName` string, which is decoded for local search and never parsed into numbers, since "Name #1" strings are ambiguous); a list filtered by `series.<id>` carries a single object; the series group page (`series?minified=0`) puts the number on each book's top-level `sequence`. Verified against server 2.36.1; check them again when the minimum server version moves.
- **Series link.** `ABSBookDetailView` renders one row per `ABSSeriesEntry` under narrators (`ForEach` by offset), formatted `"Book <seq> · <name>"` or `<name>`. When `id` is non-empty and the server is online, the row is a view-destination `NavigationLink` to that series' `ABSBookGroupView`, like the author and narrator links; without an id or while offline, it stays plain text. It must not push `ABSGroupRoute` by value (Browse cache and offline below says why).
- **Filling the row.** When `AudiobookshelfLibraryService` creates a book it takes the item's first series, falling back to the group item's `sequence` for the number, and loading an item's expanded detail backfills a library row that has no series yet. An existing series (the user's edit, or an earlier fill) is never overwritten, so an edited series stays; clearing it in Edit Book Details leaves the row with none, and the server's series fills back in the next time the row is added or its detail loads. The group item's `sequence` is the book's number in *that group's* series, so it fills the number only when the group's name matches the series being filled (a book in two series opened from the second must not take its number there). Where the series is shown and edited: `library.md` → Series.
- Person pages page through library items with `filter=authors.<id>` or `narrators.<name>`, base64-encoded with the URL-safe alphabet (a raw `+` would arrive as a space), scoped to the current library.

## Library rows

- ABS books have `isFreeBook == false` and keep `Audiobook.absItemID`, downloaded or not.
- **Remove Download** deletes local audio only. The row keeps progress, moments and EQ and returns to streaming.
- **Remove from Library** deletes the row, local progress included. Neither touches server content; the client has no DELETE call.
- Unload the book from the player before its files go.
- `OrphanDetectionService` checks every track file of a downloaded ABS book. A missing file (for instance a row synced from another device) returns the book to streaming; ABS books never become cloud-only orphans.
- Cloud Library files downloaded ABS books under On this iPhone and the rest under Streaming.

## Downloads

`ABSDownloadManager` runs its own background `URLSession`, separate from LibriVox's, with durable token-less JSON manifests.

- One track is in flight per job; progress and index matching depend on it.
- Partial audio stages in `Application Support/ABSDownloads/<job>/`. Finalize moves the folder to `Application Support/Audiobooks/<UUID>/` and promotes the existing row in place, so local playback and AI read the same paths as imported books.
- `didFinishDownloadingTo` moves the file synchronously, before returning; the system deletes it afterwards. The background completion handler runs (through `AppDelegate`) only after the file move and manifest write.
- The event drain type, `BackgroundEventDrain`, lives in `LibriVoxBackgroundDownloadCoordinator.swift`; both download systems depend on it.
- Cancel removes partial files and the manifest without promoting.
- `ABSDownloadsSection`, pinned at the top of the Library tab above the LibriVox downloads, shows in-flight and failed ABS jobs; a finished book moves to the grid. ABS downloads have no Live Activity.
- Settings (`ABSServerSettingsView`) shows downloaded size, removes all downloads, and on disconnect offers to keep or remove audio.

## Browse cache and offline

- Browse GETs are cached under Caches, scoped by server and username, with credential fields and URL tokens stripped. Caching is an allowlist of path prefixes inside `AudiobookshelfClient.request`; a new browse endpoint joins that list. Covers and streams bypass it.
- Only offline, unreachable and 5xx failures fall back to a saved response.
- Each screen load binds its own `ABSCacheUse` task local, which records whether any of its requests (`async let` children included) came from cache. Overlapping loads never share one. One cached response marks the whole screen offline.
- Offline screens show a banner and disable server actions; downloaded audio stays playable.
- Series and collection screens push `ABSGroupRoute` values whose destination is registered on `ContentView`'s `NavigationStack`. A destination declared inside the paged tab content never registers, and a view-destination link there loses its screen when the pager reloads. `ABSBookDetailView` is the exception, and stays one: it is itself pushed by a view-destination link, and a value push from it lands underneath it. So its series rows and **View in Library** (shown when `libraryBook != nil`) are view-destination links, not `ABSGroupRoute` or `LibraryBookRoute` values.
- **Progress and downloaded badges.** All Books tiles, Search Results, Recently Added, Continue Listening, and `ABSBookGroupView` book lists pass `progress(for:)` (`ABSProgressDisplay`: the bar renders when `isFinished || progress > 0`) and downloaded status (`isDownloaded` and `AudiobookshelfLibraryService.isOnConnectedServer(_:)`). `ABSBookTile` overlays `arrow.down.circle.fill` on the cover and folds `"Downloaded"` into its combined `accessibilityLabel`; `ABSBookGroupView` also passes `viewModel.progress(for:)` to `ABSBookDetailView`.
- **Sort and search.** `ABSBrowseSort` (`title`, `recentlyAdded`, `author`, `duration`) is stored in `@AppStorage("absBrowseSort")` and applied to All Books and search results. Title is the default; Recently Added sorts `addedAt` descending; Author sorts `knownAuthor` ascending; Duration sorts shortest first. Missing `addedAt`, author, or duration sort last, and ties break by title then item id. The Sort menu lives in the All Books / results section header (not the control row, to hold 320 pt + Button Shapes). Local search matches title, subtitle, author, narrator, decoded series names, and `seriesName` as plain text, case- and diacritic-insensitive.

## Bookmark sync

`ABSBookmarkSync` (`@MainActor`, `static let shared`) keeps moments on Audiobookshelf books in two-way sync with server bookmarks, planned by the pure `ABSBookmarkPlanner.plan(...)`.

- **Opt-in per-scope toggle.** Sync Bookmarks (`abs.settings.syncBookmarks` in `ABSServerSettingsView`) is off by default. Because the toggle must work offline while the saved connection holds no user id, it is keyed in `UserDefaults` by a token-free SHA-256 hash of server URL + username (`abs.bookmarkSync.enabled`); `abs.bookmarkSync.scopes` remembers the last seen scope per account key so offline delete filtering still works. Turning it on schedules `reconcileAll()`; when off, no requests are sent and no deletes are recorded, so a bookmark deleted locally while off may return if sync is re-enabled.
- **Only titles sent.** Only trimmed moment titles (defaulting to `ABSBookmarkPlanner.untitled` when empty) are sent to the server. Notes, quotes, characters, mood, categories, and transcripts never leave the device.
- **Link lives on the synced `Moment`.** Five optional CloudKit-shaped backing fields (`_absBookmarkTime`, `_absBookmarkTitle`, `_absBookmarkScope`, `_absBookmarkImported`, `_absBookmarkDetached`) record the exact server time, last synced title, scope (token-free hash of server origin + user `id` from `GET /api/me`), import flag, and detach flag. Keeping them on `Moment` makes linking, detachment, and dedupe identical across devices and survive reinstall/reconnect. Moments linked under another scope are left alone.
- **Eligibility.** An item is skipped completely if the toggle is off for the current scope, or if any library row carrying its `absItemID` is archived, fails `AudiobookshelfLibraryService.isStored(_:onServer:)`, has a track with duration `<= 0`, disagrees with `media.duration` beyond `ABSBookmarkPlanner.durationTolerance`, or disagrees with duplicate rows on track count or track durations. The live item is fetched for its duration only when an initial plan has actions to run.
- **Match, pull, and push create.** Each pass reads `GET /api/me` once (`userBookmarks`, never cached; strict decoding on item id and time so a skipped entry cannot look like a server delete). Unlinked moments and server bookmarks pair 1:1, nearest first, within `ABSBookmarkPlanner.matchTolerance`. Unmatched server bookmarks within the item's duration become imported `Moment`s (`createdAt` from server, `isABSBookmarkImported = true`). Unlinked, non-detached moments with no match are `POST`ed at `floor(globalTime)` and linked to the time sent; a moment within `matchTolerance` of an already-linked bookmark stays local-only (one bookmark per second).
- **Exact server times and renames.** Server times are stored and reused as their exact `Double` values (formatted with `AudiobookshelfClient.pathTime`, never re-floored) for `PATCH` and `DELETE`. A local label edit `PATCH`es the server; a server title change is adopted when the local label still matches `absBookmarkTitle`.
- **Deletes go only through the explicit outbox.** User-initiated deletes call `ABSBookmarkSync.shared.momentWillBeDeleted(_:)` before `modelContext.delete`, queueing `(server, username, scope, itemID, time)` in a token-free `UserDefaults` outbox (`abs.bookmarkOutbox`, cleared on disconnect or account switch, and also queued if a delete races an in-flight `POST`). A moment that is merely missing (Remove from Library, iCloud cascade, another device's cleanup) **never** deletes a server bookmark. The outbox flushes before pulls so a deleted bookmark isn't re-imported, and skips `DELETE` if another live moment still links that time.
- **Server-side delete and detachment.** A linked bookmark missing from the server (excluding links that appeared mid-pass via iCloud) deletes its moment only if it is an untouched import (label matches synced title and no notes, categories, quote, characters, mood, pin, or transcript). Renaming an import makes it the user's: once the rename reaches the server the moment stops counting as imported, so the synced title alone can't make it untouched again. Otherwise the link is cleared and `isABSBookmarkDetached` is set so it is never pushed again, though it can still pair if a bookmark reappears at its place.
- **Deterministic dedupe.** Among moments with the same scope and `_absBookmarkTime` on one item, the lowest `id.uuidString` keeps the link. Imported moments use IDs starting with `FFFFFFFF-…` (`ABSBookmarkPlanner.importedMomentID()`) so they sort after locally created moments and never win over the user's own moment. Losing copies are deleted if untouched imports, or detached otherwise; cleanup deletes never enter the outbox.
- **Triggers and errors.** Reconcile runs on `AudiobookDetailView` and `ABSBookDetailView` load, add/download/initial play, moment create/rename/delete hooks, and the foreground/connectivity/connect flush points (`scheduleReconcileAll`, debounced). One pass runs at a time per item. A 400 or 404 drops the action (and any outbox delete); 401 refreshes; offline or 5xx stops the pass and retries on the next trigger.

## Progress sync

- `ABSProgressReporter` keeps the latest token-free, book-global position per item in a UserDefaults outbox. It flushes on connectivity, foreground, connect or refresh, and each new report.
- Before sending an entry it reads the server position and drops the entry when the server's `lastUpdate` is newer. A failed read keeps it queued; a permanent 4xx on send drops it. Disconnecting, or switching server or user, clears the outbox.
- Resume adopts the server position only when its `lastUpdate` is newer than both `Audiobook.absProgressWrittenAt` (or `lastPlayedAt` for rows saved before that field existed) and any pending report, and differs by more than a threshold. The check runs on a fresh load, or on resume after a long pause, with a short timeout and no token refresh; any failure counts as "nothing newer". Thresholds live in `AudiobookshelfLibraryService` and `AudioPlayerManager`.
- **Welcome-back card can be stale.** The card shows the local saved position and never waits on the network. Resume goes through the reconcile above, which can adopt a newer server position, so a book played on another client may start somewhere other than the card said. Accepted: the card is orientation, and reconcile stays the single place that decides the position. The card hides for a streaming-only book whenever the detail view counts the server as unreachable (`isABSOffline` or no connection), so with an unreachable server it can show briefly until the item fetch fails.
- Re-adding a book that was removed creates a new row seeded from server progress.
- Local writes stamp the nullable `_absProgressWrittenAt` backing field, so a deliberate rewind wins by timestamp. A Smart Rewind on resume is reported as progress like any other play/pause position; only a rewind larger than the adoption threshold (>30 s) changes what other devices adopt. Finish reports send `isFinished`.

## Plain-http servers

- `Info.plist` sets `NSAllowsArbitraryLoads` with `NSLocalNetworkUsageDescription`, so self-hosted servers work over LAN and VPNs such as Tailscale. iOS ignores `NSAllowsArbitraryLoads` when `NSAllowsLocalNetworking`, `NSAllowsArbitraryLoadsForMedia` or `NSAllowsArbitraryLoadsInWebContent` is also present; keep it the only ATS key.
- `AudiobookshelfClient.isPrivateNetworkHost` classifies private hosts (LAN, loopback, link-local, CGNAT, ULA, `.local`, unqualified names, `*.ts.net`). Plain http to any other host shows a one-time "isn't using HTTPS" confirmation in `ABSConnectView` before credentials are sent (`needsInsecureConnectionWarning`); the already-connected server skips it.
- An unreachable server maps to `.unreachableServer`, with a VPN/Tailscale hint for Tailscale hosts.
