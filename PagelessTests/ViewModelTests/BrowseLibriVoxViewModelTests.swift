import Foundation
import SwiftData
import Testing
@testable import Pageless

@MainActor
struct BrowseLibriVoxViewModelTests {
    @Test func incompleteIndexSearchesLibriVoxAndPersistsResults() async throws {
        let container = try makeContainer()
        let remote = RemoteSearchStub(results: [makeAPIBook(id: "remote-1", title: "Remote Result")])
        let viewModel = BrowseLibriVoxViewModel(
            remoteSearch: remote,
            isLocalSearchReady: { false }
        )

        await viewModel.performSearch(query: "remote", modelContext: container.mainContext)

        #expect(remote.queries == ["remote"])
        #expect(viewModel.searchResults.map(\.id) == ["remote-1"])
        #expect(viewModel.searchSource == .librivox)
        #expect(try container.mainContext.fetchCount(FetchDescriptor<LibriVoxBook>()) == 1)
    }

    @Test func incompleteOfflineSearchFallsBackToSavedMatches() async throws {
        let container = try makeContainer()
        container.mainContext.insert(makeBook(id: "saved-1", title: "Saved Treasure"))
        try container.mainContext.save()
        let remote = RemoteSearchStub(error: URLError(.notConnectedToInternet))
        let viewModel = BrowseLibriVoxViewModel(
            remoteSearch: remote,
            isLocalSearchReady: { false }
        )

        await viewModel.performSearch(query: "Treasure", modelContext: container.mainContext)

        #expect(viewModel.searchResults.map(\.id) == ["saved-1"])
        #expect(viewModel.searchSource == .savedFallback)
    }

    @Test func staleOpenedBookRefreshesRelevantMetadata() async throws {
        let container = try makeContainer()
        let book = makeBook(id: "stale-1", title: "Old Title")
        book.lastSyncedAt = Date(timeIntervalSince1970: 0)
        container.mainContext.insert(book)
        try container.mainContext.save()
        let remote = RemoteSearchStub(
            refreshedBook: makeAPIBook(id: "stale-1", title: "Fresh Title")
        )
        let viewModel = BrowseLibriVoxViewModel(remoteSearch: remote)

        await viewModel.refreshBookIfStale(
            book,
            modelContext: container.mainContext,
            now: Date(timeIntervalSince1970: 100_000)
        )

        #expect(remote.fetchedIDs == ["stale-1"])
        #expect(book.title == "Fresh Title")
    }

    // MARK: Filters while the catalog is incomplete

    @Test func languageFilterWorksDuringSyncFromCachedSubset() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "de-1", title: "Die Verwandlung", language: "German"))
        context.insert(makeBook(id: "en-1", title: "Jane Eyre"))
        try context.save()
        let remote = RemoteSearchStub(results: [makeAPIBook(id: "remote-1", title: "Remote")])
        let viewModel = BrowseLibriVoxViewModel(remoteSearch: remote, isLocalSearchReady: { false })

        viewModel.selectedLanguage = "German"
        await viewModel.performSearch(query: "", modelContext: context)

        #expect(viewModel.searchResults.map(\.id) == ["de-1"])
        #expect(viewModel.searchSource == .partialCache)
        #expect(viewModel.isShowingPartialResults)
        #expect(remote.queries.isEmpty && remote.browsedGenres.isEmpty)
    }

    @Test func genreFilterDuringSyncUsesLiveFeedMergedWithCache() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "cached-1", title: "Cached Mystery", genres: ["Detective Fiction"]))
        context.insert(makeBook(id: "cached-2", title: "Cached Poems", genres: ["Poetry"]))
        try context.save()
        let remote = RemoteSearchStub(results: [
            makeAPIBook(id: "remote-1", title: "Remote Mystery", genres: ["Detective Fiction"]),
            makeAPIBook(id: "remote-2", title: "Long Remote Mystery", genres: ["Detective Fiction"], seconds: 40_000),
        ])
        let viewModel = BrowseLibriVoxViewModel(remoteSearch: remote, isLocalSearchReady: { false })

        viewModel.selectedGenre = "Detective Fiction"
        viewModel.selectedDuration = .medium
        await viewModel.performSearch(query: "", modelContext: context)

        #expect(remote.browsedGenres == ["Detective Fiction"])
        #expect(viewModel.searchResults.map(\.id) == ["cached-1", "remote-1"])
        #expect(viewModel.searchSource == .librivox)
        #expect(!viewModel.isShowingPartialResults)
    }

    @Test func textSearchDuringSyncAppliesFiltersToLiveResults() async throws {
        let container = try makeContainer()
        let remote = RemoteSearchStub(results: [
            makeAPIBook(id: "en", title: "Faust"),
            makeAPIBook(id: "de", title: "Faust", language: "German"),
        ])
        let viewModel = BrowseLibriVoxViewModel(remoteSearch: remote, isLocalSearchReady: { false })

        viewModel.selectedLanguage = "German"
        await viewModel.performSearch(query: "Faust", modelContext: container.mainContext)

        #expect(viewModel.searchResults.map(\.id) == ["de"])
    }

    @Test func offlineGenreFilterFallsBackToPartialCache() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "cached-1", title: "Cached Mystery", genres: ["Detective Fiction"]))
        context.insert(makeBook(id: "cached-2", title: "Cached Poems", genres: ["Poetry"]))
        try context.save()
        let remote = RemoteSearchStub(error: URLError(.notConnectedToInternet))
        let viewModel = BrowseLibriVoxViewModel(remoteSearch: remote, isLocalSearchReady: { false })

        viewModel.selectedGenre = "Detective Fiction"
        await viewModel.performSearch(query: "", modelContext: context)

        #expect(viewModel.searchResults.map(\.id) == ["cached-1"])
        #expect(viewModel.searchSource == .savedFallback)
        #expect(viewModel.isShowingPartialResults)
    }

    // MARK: Saved for Later

    /// Catches a saved book shown as "Unavailable", with Remove under it, while it is still
    /// loading, including after a change to the saved list cancelled the load that was fetching it.
    @Test func savedBookIsUnavailableOnlyOnceItsFetchHasFailed() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "cached", title: "Cached"))
        try context.save()
        let gate = FetchGate()
        let viewModel = BrowseLibriVoxViewModel(isConnected: { true }, savedBooksFetch: gate.fetch)

        let first = Task { await viewModel.loadWishlistBooks(ids: ["slow", "gone"], modelContext: context) }
        try await waitUntil { gate.isWaiting }
        #expect(viewModel.unavailableWishlistIDs.isEmpty)

        // Saving another book cancels the view's load and starts a new one.
        first.cancel()
        await viewModel.loadWishlistBooks(ids: ["cached", "slow", "gone"], modelContext: context)
        #expect(viewModel.unavailableWishlistIDs.isEmpty)

        gate.finish([makeAPIBook(id: "slow", title: "Slow")])
        await first.value
        #expect(viewModel.unavailableWishlistIDs == ["gone"])
        #expect(Set(viewModel.wishlistBooksByID.keys) == ["cached", "slow"])
        #expect(gate.requests == [["slow", "gone"]])
    }

    /// Catches a placeholder that never ends offline, and an "Unavailable" card that stays up
    /// while a reconnect fetches the book.
    @Test func uncachedSavedBookIsUnavailableOfflineAndLoadsOnReconnect() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "cached", title: "Cached"))
        try context.save()
        let gate = FetchGate()
        var connected = false
        let viewModel = BrowseLibriVoxViewModel(isConnected: { connected }, savedBooksFetch: gate.fetch)

        await viewModel.loadWishlistBooks(ids: ["cached", "later"], modelContext: context)
        #expect(viewModel.unavailableWishlistIDs == ["later"])
        #expect(gate.requests.isEmpty)

        connected = true
        let reload = Task { await viewModel.loadWishlistBooks(ids: ["cached", "later"], modelContext: context) }
        try await waitUntil { gate.isWaiting }
        #expect(viewModel.unavailableWishlistIDs.isEmpty)
        gate.finish([makeAPIBook(id: "later", title: "Later")])
        await reload.value
        #expect(viewModel.unavailableWishlistIDs.isEmpty)
        #expect(viewModel.wishlistBooksByID["later"]?.title == "Later")
    }

    // MARK: Sync lifecycle

    @Test func pageArrivalUpdatesActivePartialFilterBeforeSyncFinishes() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insertCuratedClassics(into: context)
        let gate = SyncGate()
        let viewModel = BrowseLibriVoxViewModel(
            isLocalSearchReady: { false }, isSyncDue: { true }, isConnected: { true },
            syncRunner: gate.runner
        )
        viewModel.selectedLanguage = "German"
        await viewModel.performSearch(query: "", modelContext: context)
        #expect(viewModel.searchResults.isEmpty)
        viewModel.triggerSyncIfNeeded(modelContext: context)
        try await gate.waitForRuns(1)

        let store = await viewModel.catalogStore(for: context)
        let count = try await store.upsert([
            makeAPIBook(id: "new-de", title: "Neue Geschichte", language: "German"),
            makeAPIBook(id: "new-la", title: "Fabula", language: "Latin")
        ])
        gate.reportProgress(savedCount: count)
        try await waitUntil { viewModel.searchResults.map(\.id) == ["new-de"] }
        #expect(viewModel.isSyncInFlight)
        #expect(viewModel.languageOptions.contains("Latin"))
        gate.finish(.completed(processed: 2))
        try await waitUntil { !viewModel.isSyncInFlight }
    }

    @Test func repeatedTriggersAndForegroundsStartOnlyOneSync() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insertCuratedClassics(into: context)
        let gate = SyncGate()
        let viewModel = BrowseLibriVoxViewModel(
            isLocalSearchReady: { false },
            isSyncDue: { true },
            isConnected: { true },
            syncRunner: gate.runner
        )

        viewModel.triggerSyncIfNeeded(modelContext: context)
        viewModel.triggerSyncIfNeeded(modelContext: context)
        viewModel.appWillEnterForeground()
        viewModel.forceRefresh(modelContext: context)
        try await gate.waitForRuns(1)
        viewModel.triggerSyncIfNeeded(modelContext: context)
        viewModel.appWillEnterForeground()

        #expect(viewModel.syncRunsStarted == 1)
        #expect(gate.runs == 1)
        gate.finish(.completed(processed: 0))
        try await waitUntil { !viewModel.isSyncInFlight }
        #expect(viewModel.syncState == .done)
        #expect(gate.runs == 1)
    }

    @Test func backgroundPausesAndForegroundResumesExactlyOnce() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insertCuratedClassics(into: context)
        let gate = SyncGate()
        let viewModel = BrowseLibriVoxViewModel(
            isLocalSearchReady: { false },
            isSyncDue: { true },
            isConnected: { true },
            syncRunner: gate.runner
        )

        viewModel.triggerSyncIfNeeded(modelContext: context)
        try await gate.waitForRuns(1)

        viewModel.appDidEnterBackground()
        #expect(gate.lastFlag?.isRaised == true)
        // Coming back while the paused pass winds down must not start a second one...
        viewModel.appWillEnterForeground()
        viewModel.appWillEnterForeground()
        #expect(viewModel.syncRunsStarted == 1)

        // ...but once it stops, exactly one pass resumes (from the persisted cursor).
        gate.finish(.paused)
        try await gate.waitForRuns(2)
        #expect(viewModel.syncRunsStarted == 2)
        #expect(gate.lastFlag?.isRaised == false)
        gate.finish(.completed(processed: 0))
        try await waitUntil { !viewModel.isSyncInFlight }
        #expect(gate.runs == 2)
    }

    @Test func pausedInBackgroundStaysPausedUntilForeground() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        try insertCuratedClassics(into: context)
        let gate = SyncGate()
        let viewModel = BrowseLibriVoxViewModel(
            isLocalSearchReady: { false },
            isSyncDue: { true },
            isConnected: { true },
            syncRunner: gate.runner
        )

        viewModel.triggerSyncIfNeeded(modelContext: context)
        try await gate.waitForRuns(1)
        viewModel.appDidEnterBackground()
        gate.finish(.paused)
        try await waitUntil { !viewModel.isSyncInFlight }
        #expect(viewModel.syncState == .paused(saved: LibriVoxCatalogSync.syncedBookCount))
        viewModel.triggerSyncIfNeeded(modelContext: context) // e.g. a view appearing in background
        #expect(gate.runs == 1)

        viewModel.appWillEnterForeground()
        try await gate.waitForRuns(2)
        gate.finish(.completed(processed: 0))
        try await waitUntil { !viewModel.isSyncInFlight }
    }

    private func insertCuratedClassics(into context: ModelContext) throws {
        for id in BrowseLibriVoxViewModel.curatedClassicIDs {
            context.insert(makeBook(id: id, title: "Classic \(id)"))
        }
        try context.save()
    }

    private func waitUntil(
        timeout: Duration = .seconds(5),
        _ condition: @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while !condition() {
            guard clock.now < deadline else {
                Issue.record("Timed out waiting for condition")
                return
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([LibriVoxBook.self])
        let configuration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: schema, configurations: [configuration])
    }

    private func makeBook(
        id: String,
        title: String = "Local Book",
        language: String = "English",
        genres: [String] = []
    ) -> LibriVoxBook {
        LibriVoxBook(
            id: id,
            title: title,
            authorDisplay: "Local Author",
            bookDescription: "Description",
            language: language,
            totalTimeSecs: 3_600,
            genres: genres
        )
    }

    private func makeAPIBook(
        id: String,
        title: String,
        language: String = "English",
        genres: [String] = [],
        seconds: Int = 3_600
    ) -> LibriVoxAPIBook {
        LibriVoxAPIBook(
            id: id,
            title: title,
            description: "Description",
            totalTimeSecs: seconds,
            authors: [LibriVoxAPIAuthor(firstName: "Remote", lastName: "Author")],
            language: language,
            urlLibrivox: nil,
            urlIarchive: nil,
            urlRss: nil,
            coverartThumbnail: nil,
            genres: genres.enumerated().map { LibriVoxAPIGenre(id: "\($0.offset)", name: $0.element) }
        )
    }
}

@MainActor
private final class RemoteSearchStub: LibriVoxRemoteSearching {
    private(set) var queries: [String] = []
    private(set) var fetchedIDs: [String] = []
    private(set) var browsedGenres: [String] = []
    private let results: [LibriVoxAPIBook]
    private let refreshedBook: LibriVoxAPIBook?
    private let error: Error?

    init(
        results: [LibriVoxAPIBook] = [],
        refreshedBook: LibriVoxAPIBook? = nil,
        error: Error? = nil
    ) {
        self.results = results
        self.refreshedBook = refreshedBook
        self.error = error
    }

    func search(query: String) async throws -> [LibriVoxAPIBook] {
        queries.append(query)
        if let error { throw error }
        return results
    }

    func browse(genre: String) async throws -> [LibriVoxAPIBook] {
        browsedGenres.append(genre)
        if let error { throw error }
        return results
    }

    func fetchBook(id: String) async throws -> LibriVoxAPIBook? {
        fetchedIDs.append(id)
        if let error { throw error }
        return refreshedBook ?? results.first { $0.id == id }
    }
}

/// A fetch of saved books the test finishes by hand. Like the real client, it returns nothing
/// useful to a cancelled task.
@MainActor
private final class FetchGate {
    private(set) var requests: [[String]] = []
    private var pending: CheckedContinuation<[LibriVoxAPIBook], Never>?

    var isWaiting: Bool { pending != nil }

    var fetch: BrowseLibriVoxViewModel.SavedBooksFetch {
        { [unowned self] ids in
            self.requests.append(ids)
            let books = await withCheckedContinuation { self.pending = $0 }
            try Task.checkCancellation()
            return books
        }
    }

    func finish(_ books: [LibriVoxAPIBook]) {
        pending?.resume(returning: books)
        pending = nil
    }
}

/// A sync runner the test finishes by hand, so overlapping triggers can be observed
/// while a pass is genuinely in flight.
@MainActor
private final class SyncGate {
    private(set) var runs = 0
    private(set) var lastFlag: LibriVoxSyncPauseFlag?
    private var pending: CheckedContinuation<LibriVoxSyncOutcome, Never>?
    private var onProgress: (@MainActor @Sendable (LibriVoxSyncProgress) -> Void)?

    var runner: BrowseLibriVoxViewModel.SyncRunner {
        { [unowned self] _, flag, onProgress in
            self.runs += 1
            self.lastFlag = flag
            self.onProgress = onProgress
            return await withCheckedContinuation { self.pending = $0 }
        }
    }

    func reportProgress(savedCount: Int) {
        onProgress?(LibriVoxSyncProgress(savedCount: savedCount, processedThisRun: 2))
    }

    func finish(_ outcome: LibriVoxSyncOutcome) {
        pending?.resume(returning: outcome)
        pending = nil
    }

    func waitForRuns(_ count: Int) async throws {
        for _ in 0..<500 where runs < count || pending == nil {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(runs == count)
    }
}
