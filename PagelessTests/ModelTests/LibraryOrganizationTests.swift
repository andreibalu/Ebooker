//
//  LibraryOrganizationTests.swift
//  PagelessTests
//
//  Slice 07: listening status, filters, sorts, book search, lists and the details edit.
//

import Foundation
import SwiftData
import Testing
@testable import Pageless

@MainActor
struct LibraryOrganizationTests {
    private func makeContext() throws -> (ModelContainer, ModelContext) {
        let schema = Schema([Audiobook.self, AudioTrack.self, Moment.self, ReadingSession.self])
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [configuration])
        return (container, container.mainContext)
    }

    private func book(
        _ title: String,
        author: String = "",
        total: Double = 0,
        rate: Double = 1,
        finished: Bool = false,
        downloaded: Bool = true,
        free: Bool = false,
        abs: String? = nil,
        series: String? = nil,
        sequence: String? = nil,
        lists: [String] = [],
        lastPlayed: Date? = nil,
        created: Date = Date(timeIntervalSince1970: 1_000)
    ) -> Audiobook {
        let result = Audiobook(
            title: title,
            author: author,
            folderName: UUID().uuidString,
            createdAt: created,
            lastPlayedAt: lastPlayed,
            totalDuration: total,
            playbackRate: rate,
            isFinished: finished,
            isFreeBook: free,
            absItemID: abs,
            isDownloaded: downloaded
        )
        result.seriesName = series
        result.seriesSequence = sequence
        result.listNames = lists
        return result
    }

    private func titles(_ books: [Audiobook]) -> [String] { books.map(\.title) }

    // MARK: - Listening status

    /// Catches status diverging by call site: progress shown as a percent but filed as Not Started.
    @Test func listeningStatusCountsListenedTimeOrAProgressMarker() throws {
        let (container, context) = try makeContext()
        defer { _ = container }
        let untouched = book("Untouched", total: 100)
        let finished = book("Done", total: 100, finished: true)
        let marker = book("Marker", total: 100)
        marker.progressTrackIndex = 0
        marker.progressTime = 0
        // Listened time with no progress marker: a track and a current time.
        let listened = book("Listened", total: 100)
        let track = AudioTrack(title: "t", originalFileName: "t.mp3", storedFileName: "t.mp3", orderIndex: 0, duration: 100, audiobook: listened)
        listened.tracks.append(track)
        listened.currentTime = 30
        for item in [untouched, finished, marker, listened] { context.insert(item) }
        context.insert(track)

        #expect(untouched.listeningStatus == .notStarted)
        #expect(finished.listeningStatus == .finished)
        #expect(marker.listeningStatus == .inProgress)
        #expect(listened.progressTime == nil)
        #expect(listened.listeningStatus == .inProgress)
    }

    // MARK: - Filter

    /// Catches Hide Finished leaking into a Status choice (Finished + Hide Finished would show nothing).
    @Test func hideFinishedAppliesOnlyWhileStatusIsAll() {
        let done = book("Done", finished: true)
        let open = book("Open")
        var filter = LibraryFilter(hideFinished: true)
        #expect(filter.matches(open) && !filter.matches(done))
        filter.status = .finished
        #expect(filter.matches(done) && !filter.matches(open))
    }

    /// Catches the filters OR-ing instead of AND-ing, and the source / list rules.
    @Test func filtersCombine() {
        let mine = book("Mine", downloaded: true, lists: ["Up Next"])
        let stream = book("Stream", downloaded: false, free: true, lists: ["Sci-fi"])
        let server = book("Server", downloaded: false, abs: "item-1", lists: ["sci-fi", "Up Next"])
        let all = [mine, stream, server]

        #expect(titles(all.filter(LibraryFilter(availability: .downloaded).matches)) == ["Mine"])
        #expect(titles(all.filter(LibraryFilter(availability: .streaming).matches)) == ["Stream", "Server"])
        #expect(titles(all.filter(LibraryFilter(source: .librivox).matches)) == ["Stream"])
        #expect(titles(all.filter(LibraryFilter(source: .audiobookshelf).matches)) == ["Server"])
        #expect(titles(all.filter(LibraryFilter(listName: "SCI-FI").matches)) == ["Stream", "Server"])
        #expect(titles(all.filter(LibraryFilter(availability: .streaming, listName: "Up Next").matches)) == ["Server"])
        #expect(LibraryFilter.sources(in: all) == [.myFiles, .librivox, .audiobookshelf])
        #expect(LibraryFilter.sources(in: [mine]) == [.myFiles])
    }

    /// Catches Clear showing for a default filter, or Hide Finished (stored) not counting as active.
    @Test func isActiveReflectsAnyNarrowing() {
        #expect(!LibraryFilter().isActive)
        #expect(LibraryFilter(status: .inProgress).isActive)
        #expect(LibraryFilter(listName: "Up Next").isActive)
        #expect(LibraryFilter(hideFinished: true).isActive)
    }

    /// Catches a stale Source or List choice emptying the grid with no chip left to clear it.
    @Test func unavailableSourceAndListResetToAll() {
        let filter = LibraryFilter(source: .librivox, listName: "Gone")
        let reset = filter.resetting(availableSources: [.myFiles, .audiobookshelf], availableLists: ["Up Next"])
        #expect(reset.source == .all && reset.listName == nil)
        let kept = LibraryFilter(source: .myFiles, listName: "Up Next")
            .resetting(availableSources: [.myFiles, .librivox], availableLists: ["Up Next"])
        #expect(kept.source == .myFiles && kept.listName == "Up Next")
    }

    /// Catches a hidden Source chip (one source left) keeping its choice: Clear would show with
    /// nothing filled, and the choice would come back silently when a second source returns.
    @Test func sourceResetsToAllWhileOnlyOneSourceIsLeft() {
        let filter = LibraryFilter(source: .myFiles)
        let single = filter.resetting(availableSources: [.myFiles], availableLists: ["Up Next"])
        #expect(single.source == .all && !single.isActive)
        #expect(filter.resetting(availableSources: [], availableLists: ["Up Next"]).source == .all)
        let backAgain = single.resetting(availableSources: [.myFiles, .librivox], availableLists: ["Up Next"])
        #expect(backAgain.source == .all)
    }

    /// Catches the List filter keeping the old spelling after a case-only rename (or Up Next typed
    /// in another case), which would keep the chip label stale.
    @Test func listFilterTakesTheSpellingOfTheExistingList() {
        let renamed = LibraryFilter(listName: "road trip")
            .resetting(availableSources: [.myFiles, .librivox], availableLists: ["Up Next", "Road Trip"])
        #expect(renamed.listName == "Road Trip")
        let upNext = LibraryFilter(listName: "up next")
            .resetting(availableSources: [.myFiles, .librivox], availableLists: ["Up Next"])
        #expect(upNext.listName == "Up Next")
    }

    // MARK: - Sorts

    /// Catches finished or zero-length books sorting among the rest, and Reverse moving them to the front.
    @Test func remainingTimeSortKeepsFinishedAndZeroDurationLast() {
        let long = book("Long", total: 1000)
        let short = book("Short", total: 100)
        let done = book("Done", total: 50, finished: true)
        let empty = book("Empty", total: 0)
        let vm = LibraryViewModel()
        let all = [done, long, empty, short]

        #expect(titles(vm.sorted(all, by: LibrarySortOption.remainingTime.rawValue)) == ["Short", "Long", "Done", "Empty"])
        #expect(titles(vm.sorted(all, by: LibrarySortOption.remainingTime.rawValue, reversed: true)) == ["Long", "Short", "Done", "Empty"])
    }

    /// Catches playback speed being ignored: at 2x a long book can finish sooner than a short one.
    @Test func remainingTimeUsesPlaybackSpeed() {
        let fast = book("Fast", total: 1000, rate: 4)
        let slow = book("Slow", total: 400, rate: 1)
        #expect(titles(LibraryViewModel().sorted([slow, fast], by: "remainingTime")) == ["Fast", "Slow"])
    }

    /// Catches Reverse reordering equal keys (the grid would shuffle on each toggle).
    @Test func reversingKeepsTiesInIDOrder() {
        let books = (0..<6).map { book("Same \($0)", total: 500) }
        let vm = LibraryViewModel()
        let forward = vm.sorted(books, by: "duration").map(\.id)
        let backward = vm.sorted(books, by: "duration", reversed: true).map(\.id)
        #expect(forward == backward)
        #expect(forward == books.map(\.id).sorted { $0.uuidString < $1.uuidString })
    }

    /// Catches Reverse not flipping the key.
    @Test func reverseFlipsTheKey() {
        let a = book("Alpha"), b = book("Bravo")
        let vm = LibraryViewModel()
        #expect(titles(vm.sorted([b, a], by: "title")) == ["Alpha", "Bravo"])
        #expect(titles(vm.sorted([a, b], by: "title", reversed: true)) == ["Bravo", "Alpha"])
    }

    /// Catches Author sort scattering a series: volumes sit together under their author in book order,
    /// standalone books after them, and Title sort staying literal.
    @Test func authorSortGroupsSeriesInOrder() {
        let two = book("B: Second", author: "Ann", series: "Saga", sequence: "2")
        let ten = book("C: Tenth", author: "Ann", series: "Saga", sequence: "10")
        let one = book("A: First", author: "Ann", series: "Saga", sequence: "1")
        let alone = book("Aardvark", author: "Ann")
        let other = book("Zed", author: "Bob")
        let vm = LibraryViewModel()
        #expect(titles(vm.sorted([other, alone, ten, two, one], by: "author"))
                == ["A: First", "B: Second", "C: Tenth", "Aardvark", "Zed"])
        #expect(titles(vm.sorted([ten, two, one], by: "title")) == ["A: First", "B: Second", "C: Tenth"])
    }

    // MARK: - Search

    /// Catches missing folding (case, accents), words matching across fields, and series and list hits.
    @Test func searchFoldsAndMatchesEveryWordInAnyField() {
        let dune = book("Dune", author: "Frank Herbert", series: "Dune Chronicles", lists: ["Beach"])
        let cafe = book("Café Society", author: "Ana")
        let other = book("Other", author: "Someone")
        let all = [dune, cafe, other]
        #expect(titles(LibrarySearch.results(query: "CAFE", in: all)) == ["Café Society"])
        #expect(titles(LibrarySearch.results(query: "herbert dune", in: all)) == ["Dune"])
        #expect(titles(LibrarySearch.results(query: "chronicles", in: all)) == ["Dune"])
        #expect(titles(LibrarySearch.results(query: "beach", in: all)) == ["Dune"])
        #expect(LibrarySearch.results(query: "herbert missing", in: all).isEmpty)
    }

    /// Catches a title prefix hit ranking below an author-only hit, and unstable ties.
    @Test func searchRanksTitlePrefixThenTitleContainsThenRest() {
        let now = Date(timeIntervalSince1970: 10_000)
        let rest = book("Zeta", author: "Tom Reader", lastPlayed: now)
        let contains = book("The Reader", author: "X", lastPlayed: now.addingTimeInterval(-10))
        let prefixOld = book("Reader's Notes", author: "Y", lastPlayed: now.addingTimeInterval(-100))
        let prefixNew = book("Reading Room", author: "Z", lastPlayed: now.addingTimeInterval(-5))
        #expect(titles(LibrarySearch.results(query: "read", in: [rest, contains, prefixOld, prefixNew]))
                == ["Reading Room", "Reader's Notes", "The Reader", "Zeta"])
    }

    /// Catches an empty query listing the whole library instead of up to 20 recents.
    @Test func emptyQueryReturnsUpToTwentyRecent() {
        let books = (0..<25).map { book("Book \($0)", lastPlayed: Date(timeIntervalSince1970: Double($0))) }
        let results = LibrarySearch.results(query: "  ", in: books)
        #expect(results.count == 20)
        #expect(results.first?.title == "Book 24")
        #expect(results.last?.title == "Book 5")
    }

    // MARK: - Lists

    /// Catches duplicate, blank, over-long and differently cased names reaching storage.
    @Test func listNamesNormalizeOnStore() {
        let target = book("T")
        target.listNames = ["  Road Trip ", "road trip", "", "up next", "UP NEXT", String(repeating: "x", count: 60)]
        #expect(target.listNames == ["Road Trip", "Up Next", String(repeating: "x", count: 40)])
        target.listNames = []
        #expect(target.listNames.isEmpty)
    }

    /// Catches the picker listing names only archived or cloud-only rows hold, or Up Next missing.
    @Test func existingNamesAreUpNextThenAlphabeticalFromVisibleBooks() {
        let first = book("1", lists: ["zebra", "Alpha"])
        let second = book("2", lists: ["ALPHA", "mid"])
        #expect(LibraryLists.existingNames(in: [first, second]) == ["Up Next", "Alpha", "mid", "zebra"])
        #expect(LibraryLists.existingNames(in: []) == ["Up Next"])
    }

    /// Catches toggle adding twice or removing the wrong spelling.
    @Test func toggleAddsAndRemovesCaseInsensitively() {
        let target = book("T", lists: ["Road Trip"])
        #expect(LibraryLists.toggle("road trip", in: target) == false)
        #expect(target.listNames.isEmpty)
        #expect(LibraryLists.toggle("Up Next", in: target) == true)
        LibraryLists.add("up next", to: target)
        #expect(target.listNames == ["Up Next"])
    }

    /// Catches rename missing archived rows (the old name would survive on one device) and a merge
    /// that duplicates a name on a book carrying both.
    @Test func renameRewritesEveryRowAndMergesOntoAnExistingName() throws {
        let (container, context) = try makeContext()
        let visible = book("Visible", lists: ["Old"])
        let archived = book("Archived", free: true, lists: ["old", "Keep"])
        archived.isArchived = true
        let both = book("Both", lists: ["Old", "New"])
        let unrelated = book("Unrelated", lists: ["Other"])
        for item in [visible, archived, both, unrelated] { context.insert(item) }
        try context.save()

        try LibraryLists.rename("Old", to: "New", context: context)

        #expect(visible.listNames == ["New"])
        #expect(archived.listNames == ["New", "Keep"])
        #expect(both.listNames == ["New"])
        #expect(unrelated.listNames == ["Other"])
        _ = container
    }

    /// A case-only rename is a rename, not a merge into itself.
    @Test func caseOnlyRenameChangesTheSpelling() throws {
        let (container, context) = try makeContext()
        let target = book("T", lists: ["road trip"])
        context.insert(target)
        try context.save()
        let stored = try LibraryLists.rename("road trip", to: "Road Trip", context: context)
        #expect(target.listNames == ["Road Trip"])
        #expect(stored == "Road Trip")
        _ = container
    }

    /// Renaming onto an existing list that folds the same but is spelled differently keeps the
    /// existing spelling on every row, and reports it. Catches two spellings of one list surviving
    /// a merge (the typed one on the renamed rows, the old one on the rest).
    @Test func renameOntoAnExistingListKeepsItsSpelling() throws {
        let (container, context) = try makeContext()
        let renamed = book("Renamed", lists: ["Old"])
        let existing = book("Existing", lists: ["Road Trip"])
        let archived = book("Archived", free: true, lists: ["Road Trip", "old"])
        archived.isArchived = true
        for item in [renamed, existing, archived] { context.insert(item) }
        try context.save()

        let stored = try LibraryLists.rename("Old", to: "ROAD trip", context: context)

        #expect(stored == "Road Trip")
        #expect(renamed.listNames == ["Road Trip"])
        #expect(existing.listNames == ["Road Trip"])
        #expect(archived.listNames == ["Road Trip"])
        _ = container
    }

    /// Catches Up Next being renamed or deleted, and an empty new name wiping a list.
    @Test func upNextIsReservedAndBlankNamesAreRejected() throws {
        let (container, context) = try makeContext()
        let target = book("T", lists: ["Up Next", "Mine"])
        context.insert(target)
        try context.save()
        #expect(throws: LibraryListError.reservedName) { try LibraryLists.rename("up next", to: "Soon", context: context) }
        #expect(throws: LibraryListError.reservedName) { try LibraryLists.delete("Up Next", context: context) }
        #expect(throws: LibraryListError.emptyName) { try LibraryLists.rename("Mine", to: "  ", context: context) }
        #expect(target.listNames == ["Up Next", "Mine"])
        _ = container
    }

    /// Catches the blank-name alert reading "Pageless.LibraryListError error 0".
    @Test func listErrorsReadAsSentences() {
        for error in [LibraryListError.emptyName, .reservedName] {
            let text = error.localizedDescription
            #expect(!text.contains("LibraryListError") && !text.contains("error 0") && !text.contains("error 1"))
        }
    }

    /// Delete removes the name from every row and leaves the books.
    @Test func deleteRemovesTheNameEverywhere() throws {
        let (container, context) = try makeContext()
        let one = book("One", lists: ["Gone", "Stay"])
        let two = book("Two", lists: ["gone"])
        for item in [one, two] { context.insert(item) }
        try context.save()
        try LibraryLists.delete("Gone", context: context)
        #expect(one.listNames == ["Stay"])
        #expect(two.listNames.isEmpty)
        #expect(try context.fetch(FetchDescriptor<Audiobook>()).count == 2)
        _ = container
    }

    // MARK: - Union on a row-deleting path

    /// Catches a merge that drops the deleted row's lists, or lets its series replace a series the
    /// survivor already has, or pairs a sequence with another series.
    @Test func absorbUnionsListsAndFillsOnlyEmptySeriesFields() {
        let survivor = book("S", series: "Mine", lists: ["A"])
        let deleted = book("D", series: "Theirs", sequence: "3", lists: ["B", "a"])
        LibraryLists.absorb(deleted, into: survivor)
        #expect(survivor.listNames == ["A", "B"])
        #expect(survivor.seriesName == "Mine")
        #expect(survivor.seriesSequence == nil)

        let bare = book("Bare")
        LibraryLists.absorb(deleted, into: bare)
        #expect(bare.seriesName == "Theirs" && bare.seriesSequence == "3")

        let sameSeries = book("Same", series: "theirs")
        LibraryLists.absorb(deleted, into: sameSeries)
        #expect(sameSeries.seriesName == "theirs" && sameSeries.seriesSequence == "3")
    }

    // MARK: - Details edit

    /// Catches a failed save leaving any of the four fields edited.
    @Test func applyReturnsASnapshotThatRestoresAllFourFields() {
        let target = book("Old Title", author: "Old Author", series: "Old Series", sequence: "1")
        let edit = BookDetailsEdit(title: "New Title", author: " New Author ", seriesName: "New Series", seriesSequence: "2.5")
        let previous = edit.apply(to: target)
        #expect(target.title == "New Title" && target.author == "New Author")
        #expect(target.seriesName == "New Series" && target.seriesSequence == "2.5")
        previous.restore(to: target)
        #expect(target.title == "Old Title" && target.author == "Old Author")
        #expect(target.seriesName == "Old Series" && target.seriesSequence == "1")
    }

    /// An empty title keeps the old one; an empty series name clears the series and its number.
    @Test func emptyTitleIsIgnoredAndEmptySeriesClearsTheNumber() {
        let target = book("Keep", series: "S", sequence: "4")
        BookDetailsEdit(title: "  ", author: "", seriesName: " ", seriesSequence: "4").apply(to: target)
        #expect(target.title == "Keep")
        #expect(target.seriesName == nil && target.seriesSequence == nil)
    }
}
