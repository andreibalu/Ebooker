//
//  PlayAudiobookIntent.swift
//  Pageless
//
//  App-only. "Play <book> in Unpaged" for Siri, Spotlight and Shortcuts. The entity lists the books
//  the Library tab shows (`LibraryBookVisibility`) and exposes only title and author.
//

import AppIntents
import SwiftData
import UIKit

struct AudiobookEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Audiobook")
    static let defaultQuery = AudiobookEntityQuery()

    let id: UUID

    @Property(title: "Title")
    var title: String

    @Property(title: "Author")
    var author: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: "\(title)",
            subtitle: author.isEmpty ? nil : "\(author)"
        )
    }

    init(id: UUID, title: String, author: String) {
        self.id = id
        self.title = title
        self.author = author
    }

    @MainActor
    init(_ book: Audiobook) {
        self.init(id: book.id, title: book.title, author: book.author)
    }
}

struct AudiobookEntityQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [AudiobookEntity] {
        await MainActor.run {
            AudiobookEntityLookup.visibleBooks().filter { identifiers.contains($0.id) }.map { AudiobookEntity($0) }
        }
    }

    func entities(matching string: String) async throws -> [AudiobookEntity] {
        await MainActor.run {
            LibrarySearch.results(query: string, in: AudiobookEntityLookup.visibleBooks())
                .prefix(10)
                .map { AudiobookEntity($0) }
        }
    }

    func suggestedEntities() async throws -> [AudiobookEntity] {
        await MainActor.run {
            AudiobookEntityLookup.visibleBooks()
                .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
                .prefix(10)
                .map { AudiobookEntity($0) }
        }
    }
}

@MainActor
enum AudiobookEntityLookup {
    static func visibleBooks() -> [Audiobook] {
        guard let delegate = AppDelegate.shared, UIApplication.shared.isProtectedDataAvailable,
              let books = try? delegate.modelContainer.mainContext.fetch(FetchDescriptor<Audiobook>())
        else { return [] }
        return LibraryBookVisibility.visibleBooks(in: books, downloadEntry: delegate.libraryDownloadEntry)
    }
}

struct PlayAudiobookIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Audiobook"
    static let description = IntentDescription("Plays a book from your Unpaged library.")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "Book")
    var book: AudiobookEntity

    static var parameterSummary: some ParameterSummary {
        Summary("Play \(\.$book)")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let delegate = AppDelegate.shared else { return .result() }
        try PlayLatestBookEngine.requireUnlocked()
        guard let chosen = AudiobookEntityLookup.visibleBooks().first(where: { $0.id == book.id }) else {
            throw PlaybackIntentError.unavailable(reason: "That book isn't in your Unpaged library.")
        }
        try await PlayLatestBookEngine.play(
            chosen,
            player: delegate.audioPlayer,
            isConnected: NetworkMonitor.shared.isConnected
        )
        return .result()
    }
}
