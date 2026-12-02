import Foundation
import SwiftData
import Testing
@testable import Pageless

@MainActor
struct LibriVoxSortTests {
    // Catches: sorting after `prefix(limit)` would drop shorter/longer books that appear later alphabetically.
    @Test func storeSearchSortsFullMatchedSetBeforeApplyingLimit() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        // Alphabetically Z comes last, but it is the shortest book.
        context.insert(makeBook(id: "a", title: "Alpha", seconds: 10_000))
        context.insert(makeBook(id: "b", title: "Beta", seconds: 8_000))
        context.insert(makeBook(id: "c", title: "Gamma", seconds: 6_000))
        context.insert(makeBook(id: "z", title: "Zeta", seconds: 1_200))
        try context.save()

        let store = await LibriVoxCatalogStore.make(container: container)
        let shortest = try await store.search(LibriVoxCatalogQuery(sort: .shortest), limit: 2)
        let longest = try await store.search(LibriVoxCatalogQuery(sort: .longest), limit: 2)

        #expect(shortest == ["z", "c"])
        #expect(longest == ["a", "b"])
    }

    // Catches: zero-duration books sorting first in Shortest or polluting Longest order.
    @Test func zeroDurationSortsLastInBothDurationOrders() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "zero-a", title: "Alpha Unknown", seconds: 0))
        context.insert(makeBook(id: "short", title: "Short Book", seconds: 1_800))
        context.insert(makeBook(id: "long", title: "Long Book", seconds: 36_000))
        context.insert(makeBook(id: "zero-b", title: "Zeta Unknown", seconds: 0))
        try context.save()

        let store = await LibriVoxCatalogStore.make(container: container)
        let shortest = try await store.search(LibriVoxCatalogQuery(sort: .shortest))
        let longest = try await store.search(LibriVoxCatalogQuery(sort: .longest))

        #expect(shortest == ["short", "long", "zero-a", "zero-b"])
        #expect(longest == ["long", "short", "zero-a", "zero-b"])
    }

    // Catches: live API results and cached results concatenated without sorting as one set.
    @Test func mergedLiveAndCachedResultsSortAsOneSet() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "cached-short", title: "Cached Short", seconds: 1_800, genres: ["Detective Fiction"]))
        context.insert(makeBook(id: "cached-zero", title: "Cached Unknown", seconds: 0, genres: ["Detective Fiction"]))
        try context.save()

        let remote = SortRemoteSearchStub(results: [
            makeAPIBook(id: "remote-long", title: "Remote Long", seconds: 20_000, genres: ["Detective Fiction"]),
            makeAPIBook(id: "remote-mid", title: "Remote Mid", seconds: 5_400, genres: ["Detective Fiction"]),
        ])
        let viewModel = BrowseLibriVoxViewModel(remoteSearch: remote, isLocalSearchReady: { false })
        viewModel.selectedGenre = "Detective Fiction"
        viewModel.storedSort = .shortest

        await viewModel.performSearch(query: "", modelContext: context)
        #expect(viewModel.searchResults.map(\.id) == ["cached-short", "remote-mid", "remote-long", "cached-zero"])

        viewModel.storedSort = .longest
        await viewModel.performSearch(query: "", modelContext: context)
        #expect(viewModel.searchResults.map(\.id) == ["remote-long", "remote-mid", "cached-short", "cached-zero"])
    }

    // Catches: relevance leaking into non-text queries or failing to rank title prefix ahead of author match.
    @Test func relevanceRanksTitlePrefixBeforeContainsBeforeAuthor() async throws {
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(makeBook(id: "author-hit", title: "Collected Essays", author: "Holmes", seconds: 3_600))
        context.insert(makeBook(id: "contains-hit", title: "Adventures of Holmes", author: "Doyle", seconds: 7_200))
        context.insert(makeBook(id: "prefix-hit", title: "Holmes Returns", author: "Doyle", seconds: 9_000))
        try context.save()

        let store = await LibriVoxCatalogStore.make(container: container)
        let byRelevance = try await store.search(LibriVoxCatalogQuery(text: "holmes", sort: .relevance))
        let byTitle = try await store.search(LibriVoxCatalogQuery(text: "holmes", sort: .title))

        #expect(byRelevance == ["prefix-hit", "contains-hit", "author-hit"])
        #expect(byTitle == ["contains-hit", "author-hit", "prefix-hit"])
    }

    // MARK: - Helpers

    private func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: LibriVoxBook.self, configurations: config)
    }

    private func makeBook(
        id: String,
        title: String,
        author: String = "Author",
        seconds: Int,
        genres: [String] = []
    ) -> LibriVoxBook {
        LibriVoxBook(
            id: id,
            title: title,
            authorDisplay: author,
            bookDescription: "",
            language: "English",
            totalTimeSecs: seconds,
            genres: genres
        )
    }

    private func makeAPIBook(
        id: String,
        title: String,
        seconds: Int,
        genres: [String] = []
    ) -> LibriVoxAPIBook {
        LibriVoxAPIBook(
            id: id,
            title: title,
            description: "",
            totalTimeSecs: seconds,
            authors: [LibriVoxAPIAuthor(firstName: "Test", lastName: "Author")],
            language: "English",
            urlLibrivox: nil,
            urlIarchive: nil,
            urlRss: nil,
            coverartThumbnail: nil,
            genres: genres.map { LibriVoxAPIGenre(id: "1", name: $0) }
        )
    }
}

private final class SortRemoteSearchStub: LibriVoxRemoteSearching, @unchecked Sendable {
    var results: [LibriVoxAPIBook]

    init(results: [LibriVoxAPIBook]) {
        self.results = results
    }

    func search(query: String) async throws -> [LibriVoxAPIBook] { results }
    func browse(genre: String) async throws -> [LibriVoxAPIBook] { results }
    func fetchBook(id: String) async throws -> LibriVoxAPIBook? { nil }
}
