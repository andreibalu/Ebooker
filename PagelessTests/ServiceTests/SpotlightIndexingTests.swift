//
//  SpotlightIndexingTests.swift
//  PagelessTests
//
//  Isolated on purpose (slice 10, decision 5). E2E can't read the Spotlight index, so two rules
//  live here: no private value reaches an indexed attribute, and a reconcile pass sends only what
//  changed and removes what left.
//

import CoreSpotlight
import Foundation
import SwiftData
import Testing
@testable import Pageless

@MainActor
struct SpotlightIndexingTests {
    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Audiobook.self, AudioTrack.self, Moment.self, ReadingSession.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    private let transcriptMarker = "Zanzibar-transcript-words"

    /// Fails when any attribute carries a transcript, an Audiobookshelf item id, a server or
    /// track URL, a token or a file path: the leak the privacy decision forbids.
    @Test func attributesCarryNoPrivateValues() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Audiobook(
            title: "The Long Voyage",
            author: "Ada Example",
            folderName: "Long Voyage Folder",
            coverArtData: Data(repeating: 1, count: 64),
            absItemID: "li_private_item_42",
            isDownloaded: false
        )
        book.seriesName = "Sea Tales"
        book.seriesSequence = "2"
        context.insert(book)
        let track = AudioTrack(title: "Part 1", originalFileName: "part1.m4b", storedFileName: "stored-part1.m4b",
                               orderIndex: 0, duration: 60, audiobook: book)
        track.remoteURLString = "http://abs.local:13378/api/items/li_private_item_42/file/1?token=secret-token"
        context.insert(track)
        let moment = Moment(trackIndex: 0, time: 12, label: "Storm warning", audiobook: book,
                            transcript: "\(transcriptMarker) about the storm", notes: "Read again")
        moment.quoteLine = "The sea was angry"
        context.insert(moment)
        try context.save()

        let entries = [SpotlightEntry.book(book), try #require(SpotlightEntry.moment(moment))]
        for entry in entries {
            let attributes = entry.attributeSet(thumbnailData: nil)
            #expect(attributes.contentURL == nil)
            #expect(attributes.url == nil)
            let values = entry.attributeValues + [attributes.title, attributes.displayName,
                                                  attributes.contentDescription].compactMap { $0 }
                + (attributes.keywords ?? []) + (attributes.authorNames ?? [])
            for value in values {
                let lowered = value.lowercased()
                #expect(!lowered.contains("http"), "\(value)")
                #expect(!lowered.contains("token"), "\(value)")
                #expect(!lowered.contains("li_private_item_42"), "\(value)")
                #expect(!value.contains(transcriptMarker), "\(value)")
                #expect(!value.contains("/"), "path-like value: \(value)")
                #expect(!value.contains("Long Voyage Folder") && !value.contains("stored-part1"), "\(value)")
            }
        }
        // What is meant to be there is there, so the check above isn't passing on empty entries.
        #expect(entries[1].contentDescription?.contains("The sea was angry") == true)
        #expect(entries[0].contentDescription?.contains("Sea Tales #2") == true)
    }

    /// Ids and domains match what the router parses back. A mismatch makes a Spotlight tap land
    /// on the Library instead of the item.
    @Test func identifiersRoundTripThroughTheRoute() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Audiobook(title: "Book", folderName: "f")
        context.insert(book)
        let moment = Moment(trackIndex: 0, time: 1, label: "M", audiobook: book)
        context.insert(moment)

        let bookEntry = SpotlightEntry.book(book)
        let momentEntry = try #require(SpotlightEntry.moment(moment))
        #expect(UnpagedRoute(spotlightIdentifier: bookEntry.uniqueIdentifier) == .book(book.id))
        #expect(UnpagedRoute(spotlightIdentifier: momentEntry.uniqueIdentifier) == .moment(moment.id))
        #expect(bookEntry.domainIdentifier == "books")
        #expect(momentEntry.domainIdentifier == "moments.\(book.id.uuidString)")
    }

    private func entry(_ id: String, title: String, kind: SpotlightEntry.Kind = .book) -> SpotlightEntry {
        SpotlightEntry(kind: kind, uniqueIdentifier: id, domainIdentifier: "books", title: title,
                       contentDescription: nil, authorNames: [], keywords: [], coverFingerprint: nil,
                       coverTitle: title)
    }

    /// Fails if an unchanged library is re-sent on every pass (each save would rewrite the whole
    /// index), or if a changed item is skipped.
    @Test func reconcileSendsOnlyNewAndChangedItems() {
        let bookA = UUID(), bookB = UUID()
        let a = entry("book.\(bookA.uuidString)", title: "A")
        let b = entry("book.\(bookB.uuidString)", title: "B")
        let first = SpotlightReconcilePlan.make(current: [a, b], stored: [:])
        #expect(first.index == [a, b])
        #expect(first.deleteIdentifiers.isEmpty)

        let unchanged = SpotlightReconcilePlan.make(current: [a, b], stored: first.newState)
        #expect(unchanged.isEmpty)

        let renamed = entry(b.uniqueIdentifier, title: "B, renamed")
        let changed = SpotlightReconcilePlan.make(current: [a, renamed], stored: first.newState)
        #expect(changed.index == [renamed])
        #expect(changed.deleteIdentifiers.isEmpty)
    }

    /// Fails if an archived or deleted book, or its moments, stays findable in Spotlight.
    @Test func reconcileDeletesStaleBooksAndTheirMomentDomain() {
        let bookA = UUID(), bookB = UUID(), momentB = UUID()
        let a = entry("book.\(bookA.uuidString)", title: "A")
        let b = entry("book.\(bookB.uuidString)", title: "B")
        let m = entry("moment.\(momentB.uuidString)", title: "M", kind: .moment(bookID: bookB))
        let stored = SpotlightReconcilePlan.make(current: [a, b, m], stored: [:]).newState

        let plan = SpotlightReconcilePlan.make(current: [a], stored: stored)
        #expect(plan.index.isEmpty)
        #expect(Set(plan.deleteIdentifiers) == [b.uniqueIdentifier, m.uniqueIdentifier])
        #expect(plan.deleteDomains == ["moments.\(bookB.uuidString)"])
        #expect(plan.newState.keys.sorted() == [a.uniqueIdentifier])
    }

    /// Fails if a new build wipes the index (a window with nothing findable while thumbnails
    /// re-render) instead of re-sending over the same ids, or if the ids that left the library
    /// since the old build then linger in Spotlight.
    @Test func newBuildResendsEverythingWithoutDroppingTheRemovals() {
        let bookA = UUID(), bookB = UUID()
        let a = entry("book.\(bookA.uuidString)", title: "A")
        let b = entry("book.\(bookB.uuidString)", title: "B")
        let stored = SpotlightReconcilePlan.make(current: [a, b], stored: [:]).newState

        let plan = SpotlightReconcilePlan.make(current: [a], stored: stored, resendAll: true)
        #expect(plan.index == [a])
        #expect(plan.deleteIdentifiers == [b.uniqueIdentifier])
        #expect(plan.deleteDomains == ["moments.\(bookB.uuidString)"])
    }

    // MARK: Save filter (F2)

    private func lastSave(of context: ModelContext, _ change: () throws -> Void) throws -> Notification {
        var captured: Notification?
        let token = NotificationCenter.default.addObserver(
            forName: ModelContext.didSave, object: context, queue: nil
        ) { captured = $0 }
        defer { NotificationCenter.default.removeObserver(token) }
        try change()
        try context.save()
        return try #require(captured)
    }

    private func knownRecord(for books: [Audiobook]) -> [String: String] {
        var entries: [SpotlightEntry] = []
        for book in books where SpotlightSaveFilter.isVisible(book) {
            entries.append(SpotlightEntry.book(book))
            entries += book.moments.compactMap(SpotlightEntry.moment)
        }
        return SpotlightReconcilePlan.make(current: entries, stored: [:]).newState
    }

    /// Fails if a progress-only save (playback writes one every 5 s) schedules a pass, which would
    /// fetch every book and fault every moment on the main actor throughout a listening session,
    /// and fails if a change the index shows (rename, archive, new moment, deletion) is ignored.
    @Test func saveFilterIgnoresProgressAndCatchesIndexedChanges() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Audiobook(title: "Book", author: "Author", folderName: "f", isDownloaded: true)
        context.insert(book)
        let moment = Moment(trackIndex: 0, time: 5, label: "Mark", audiobook: book)
        context.insert(moment)
        try context.save()
        let known = knownRecord(for: [book])
        #expect(known.count == 2)

        // Playback: progress, last played, a reading session. None changes what is indexed.
        let progress = try lastSave(of: context) {
            book.progressTime = 120
            book.lastPlayedAt = .now
            context.insert(ReadingSession(date: .now, dayKey: "2026-12-03", hour: 9, minutes: 1,
                                          bookID: book.id, bookTitle: "Book", bookAuthor: "Author",
                                          isFreeBook: false))
        }
        #expect(!SpotlightSaveFilter.shouldReconcile(for: progress, known: known, mainContext: context))

        let renamed = try lastSave(of: context) { book.title = "Book, renamed" }
        #expect(SpotlightSaveFilter.shouldReconcile(for: renamed, known: known, mainContext: context))

        let momentRenamed = try lastSave(of: context) { moment.label = "New mark" }
        #expect(SpotlightSaveFilter.shouldReconcile(for: momentRenamed, known: known, mainContext: context))

        let inserted = try lastSave(of: context) {
            context.insert(Moment(trackIndex: 0, time: 9, label: "Second", audiobook: book))
        }
        #expect(SpotlightSaveFilter.shouldReconcile(for: inserted, known: known, mainContext: context))

        let archived = try lastSave(of: context) { book.isArchived = true }
        #expect(SpotlightSaveFilter.shouldReconcile(for: archived, known: known, mainContext: context))

        let deleted = try lastSave(of: context) { context.delete(moment) }
        #expect(SpotlightSaveFilter.shouldReconcile(for: deleted, known: known, mainContext: context))
    }

    /// Fails if a hidden book's progress saves (an archived or cloud-only book) are treated as
    /// index changes, or if a book that becomes visible again is missed.
    @Test func saveFilterTracksVisibilityOfUpdatedBooks() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let hidden = Audiobook(title: "Hidden", folderName: "h", isDownloaded: true)
        hidden.isArchived = true
        context.insert(hidden)
        try context.save()
        let known = knownRecord(for: [hidden])
        #expect(known.isEmpty)

        let progress = try lastSave(of: context) { hidden.progressTime = 3 }
        #expect(!SpotlightSaveFilter.shouldReconcile(for: progress, known: known, mainContext: context))

        let restored = try lastSave(of: context) { hidden.isArchived = false }
        #expect(SpotlightSaveFilter.shouldReconcile(for: restored, known: known, mainContext: context))
    }

    /// Fails if the filter resolves a save from a context other than the main one: the
    /// fingerprint backfill saves tracks from a detached context, and reading its models from the
    /// main thread is a Core Data threading violation. Such a save must count as relevant unread.
    @Test func saveFilterNeverReadsAnotherContextsModels() throws {
        let container = try makeContainer()
        let main = container.mainContext
        let book = Audiobook(title: "Book", author: "Author", folderName: "f", isDownloaded: true)
        main.insert(book)
        try main.save()
        let known = knownRecord(for: [book])

        let background = ModelContext(container)
        let backgroundBook = try #require(background.model(for: book.persistentModelID) as? Audiobook)
        // Progress only: resolved through the main context this would be ignored.
        let progress = try lastSave(of: background) { backgroundBook.progressTime = 42 }
        #expect(SpotlightSaveFilter.shouldReconcile(for: progress, known: known, mainContext: main))
        #expect(!SpotlightSaveFilter.shouldReconcile(for: progress, known: known, mainContext: background))
    }

    /// Fails if a track-only update from another context (the fingerprint backfill, every 5
    /// tracks) counts as relevant: each would start a full main-actor pass that finds nothing.
    @Test func saveFilterIgnoresTrackUpdatesFromOtherContexts() throws {
        let container = try makeContainer()
        let main = container.mainContext
        let book = Audiobook(title: "Book", author: "Author", folderName: "f", isDownloaded: true)
        main.insert(book)
        let track = AudioTrack(title: "One", originalFileName: "1.mp3", storedFileName: "1.mp3",
                               orderIndex: 0, duration: 10, audiobook: book)
        main.insert(track)
        try main.save()
        let known = knownRecord(for: [book])

        let background = ModelContext(container)
        let backgroundTrack = try #require(background.model(for: track.persistentModelID) as? AudioTrack)
        let fingerprint = try lastSave(of: background) { backgroundTrack.contentFingerprint = "abc" }
        #expect(!SpotlightSaveFilter.shouldReconcile(for: fingerprint, known: known, mainContext: main))
    }
}
