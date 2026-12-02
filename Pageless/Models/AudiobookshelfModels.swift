import Foundation

nonisolated struct ABSLibrary: Decodable, Equatable, Sendable {
    let id: String
    let name: String
    let mediaType: String
}

nonisolated struct ABSLibraryItem: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let libraryId: String
    let mediaType: String
    let media: ABSMedia
    /// Milliseconds since 1970. Drives the "Recently Added" rail.
    var addedAt: Double? = nil
    var sequence: String? = nil

    var addedDate: Date? { addedAt.map { Date(timeIntervalSince1970: $0 / 1000) } }
}

nonisolated struct ABSMedia: Decodable, Equatable, Sendable {
    let metadata: ABSBookMetadata
    let duration: Double?
    let audioTracks: [ABSAudioTrack]?
    let chapters: [ABSChapter]?
    /// `GET /api/items/<id>?expanded=1` returns the playable files as `tracks` (verified on ABS
    /// 2.36.1 — `audioTracks` is null there); a playback session returns `audioTracks`.
    var tracks: [ABSAudioTrack]? = nil
    var coverPath: String? = nil
    var numChapters: Int? = nil
    var numTracks: Int? = nil

    /// Playable files in play order, whichever key the endpoint used.
    var playableTracks: [ABSAudioTrack] {
        let source = (tracks?.isEmpty == false ? tracks : audioTracks) ?? []
        return source.sorted { $0.index < $1.index }
    }

    var hasCover: Bool { !(coverPath ?? "").isEmpty }

    /// Chapter count for display: real chapters when the server knows them, else one per file.
    var chapterCount: Int {
        if let chapters, !chapters.isEmpty { return chapters.count }
        if let numChapters, numChapters > 0 { return numChapters }
        if let numTracks, numTracks > 0 { return numTracks }
        return playableTracks.count
    }
}

nonisolated struct ABSBookMetadata: Decodable, Equatable, Sendable {
    let title: String
    let authorName: String?
    let narratorName: String?
    let description: String?
    var subtitle: String? = nil
    var authors: [ABSPerson]? = nil
    var narrators: [String]? = nil
    /// The series the book is in. Present on `items/<id>?expanded=1` as an array and, on a list
    /// filtered by `series.<id>`, as one object; absent from other list responses (they carry only
    /// the `seriesName` string). Decoding never fails the page (`ABSSeriesList`).
    var series: ABSSeriesList? = nil
    /// The server's display string ("Name #1, Other"), which minified list responses send instead
    /// of `series`. Only searched as plain text, never parsed.
    var seriesName: String? = nil

    /// The first series, the one Unpaged fills a library row with.
    var firstSeries: ABSSeriesEntry? { series?.entries.first }

    var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled" : trimmed
    }

    var displayAuthor: String { knownAuthor ?? "Unknown author" }

    /// Nil when the server knows no author, so a sort can put the book last.
    var knownAuthor: String? {
        let trimmed = (authorName ?? authors?.map(\.name).joined(separator: ", ") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Nil when the server stores an empty narrator (it sends `""`, not null).
    var displayNarrator: String? {
        let trimmed = (narratorName ?? narrators?.joined(separator: ", ") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

nonisolated struct ABSSeriesEntry: Equatable, Sendable {
    let name: String
    /// Text, because servers store "2.5" or "Prequel"; nil when the server has none.
    let sequence: String?
    /// The server's series id, which opens the series screen; nil when the server sent none.
    var id: String? = nil
}

/// Lenient `series`: an array of `{id?, name, sequence?}`, a single such object, or nothing usable.
/// Its `init(from:)` never throws, so an odd shape cannot fail the page that carries it, and an
/// element that isn't a usable object is skipped without stopping the array.
nonisolated struct ABSSeriesList: Decodable, Equatable, Sendable {
    let entries: [ABSSeriesEntry]

    init(entries: [ABSSeriesEntry]) { self.entries = entries }

    init(from decoder: Decoder) throws {
        if var array = try? decoder.unkeyedContainer() {
            var found: [ABSSeriesEntry] = []
            while !array.isAtEnd {
                // `Element.init` never throws, so the container always advances.
                guard let element = try? array.decode(Element.self) else { break }
                if let entry = element.entry { found.append(entry) }
            }
            entries = found
        } else {
            entries = (try? Element(from: decoder))?.entry.map { [$0] } ?? []
        }
    }

    private struct Element: Decodable {
        let entry: ABSSeriesEntry?

        enum Keys: String, CodingKey { case id, name, sequence }

        init(from decoder: Decoder) throws {
            guard let keyed = try? decoder.container(keyedBy: Keys.self),
                  let name = try? keyed.decode(String.self, forKey: .name)
            else { entry = nil; return }
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else { entry = nil; return }
            var sequence: String?
            if let text = try? keyed.decode(String.self, forKey: .sequence) {
                sequence = text
            } else if let number = try? keyed.decode(Double.self, forKey: .sequence), abs(number) < 1e12 {
                sequence = number == number.rounded() ? String(Int(number)) : String(number)
            }
            let trimmedSequence = sequence?.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = (try? keyed.decode(String.self, forKey: .id))?.trimmingCharacters(in: .whitespacesAndNewlines)
            entry = ABSSeriesEntry(name: trimmedName, sequence: (trimmedSequence ?? "").isEmpty ? nil : trimmedSequence,
                                   id: (id ?? "").isEmpty ? nil : id)
        }
    }
}

nonisolated struct ABSAudioTrack: Decodable, Equatable, Sendable {
    let index: Int
    let startOffset: Double?
    let duration: Double
    let title: String
    let contentUrl: String
    let mimeType: String?
    var metaTags: MetaTags? = nil

    nonisolated struct MetaTags: Decodable, Equatable, Sendable {
        var tagTitle: String? = nil
    }

    /// ABS names a track after its file ("chapter-01.mp3"); prefer the embedded title tag and
    /// otherwise drop the extension so the player never shows a filename.
    var displayTitle: String {
        if let tag = metaTags?.tagTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            return tag
        }
        let name = (title as NSString).deletingPathExtension.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "Track \(index)" : name
    }
}

nonisolated struct ABSChapter: Decodable, Equatable, Sendable {
    let id: Int?
    let start: Double
    let end: Double
    let title: String
}

nonisolated struct ABSPlaybackSession: Decodable, Equatable, Sendable {
    let id: String
    let libraryItemId: String
    let audioTracks: [ABSAudioTrack]
    let chapters: [ABSChapter]?
    let currentTime: Double?
}

nonisolated struct ABSMediaProgress: Decodable, Equatable, Sendable {
    let libraryItemId: String
    let duration: Double
    let progress: Double
    let currentTime: Double
    let isFinished: Bool
    var hideFromContinueListening: Bool? = nil
    /// Milliseconds since 1970.
    var lastUpdate: Double? = nil

    /// Worth a "Continue Listening" card: started, not finished, not hidden by the user.
    var isInProgress: Bool {
        !isFinished && hideFromContinueListening != true && (currentTime > 0 || progress > 0)
    }
}

/// One bookmark of the signed-in user, as `GET /api/me` lists it.
nonisolated struct ABSBookmark: Decodable, Equatable, Sendable {
    let libraryItemId: String
    let title: String
    /// Seconds into the whole book. The server matches it exactly on PATCH and DELETE.
    let time: Double
    /// Milliseconds since 1970.
    var createdAt: Double? = nil

    var createdDate: Date? { createdAt.map { Date(timeIntervalSince1970: $0 / 1000) } }

    init(libraryItemId: String, title: String, time: Double, createdAt: Double? = nil) {
        self.libraryItemId = libraryItemId
        self.title = title
        self.time = time
        self.createdAt = createdAt
    }

    private enum Keys: String, CodingKey { case libraryItemId, title, time, createdAt }

    /// The item and the time are required: a bookmark silently dropped from the list would read as
    /// deleted on the server, so a bad one fails the whole response instead.
    init(from decoder: Decoder) throws {
        let keyed = try decoder.container(keyedBy: Keys.self)
        libraryItemId = try keyed.decode(String.self, forKey: .libraryItemId)
        time = try keyed.decode(Double.self, forKey: .time)
        title = (try? keyed.decode(String.self, forKey: .title)) ?? ""
        createdAt = try? keyed.decode(Double.self, forKey: .createdAt)
    }
}

/// The parts of `GET /api/me` bookmark sync reads.
nonisolated struct ABSUserBookmarks: Decodable, Sendable {
    let id: String
    let bookmarks: [ABSBookmark]
}

nonisolated struct ABSProgressUpdate: Encodable, Sendable {
    let duration: Double
    let progress: Double
    let currentTime: Double
    let isFinished: Bool

    init(duration: Double, currentTime: Double, isFinished: Bool) {
        self.duration = duration
        self.progress = isFinished ? 1 : (duration > 0 ? min(max(currentTime / duration, 0), 1) : 0)
        self.currentTime = currentTime
        self.isFinished = isFinished
    }
}

nonisolated struct ABSPage: Decodable, Sendable {
    let results: [ABSLibraryItem]
    let total: Int
    let limit: Int
    let page: Int
}

nonisolated struct ABSPerson: Decodable, Equatable, Sendable, Identifiable {
    let id: String
    let name: String
}

nonisolated struct ABSBookGroup: Decodable, Sendable, Identifiable {
    let id: String
    let name: String
    let books: [ABSLibraryItem]

    var readingOrder: [ABSLibraryItem] {
        books.sorted { lhs, rhs in
            let order = SeriesSequence.compare(lhs.sequence, rhs.sequence)
            if order != .orderedSame { return order == .orderedAscending }
            let comparison = lhs.media.metadata.displayTitle.localizedStandardCompare(rhs.media.metadata.displayTitle)
            return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
        }
    }
}

nonisolated struct ABSGroupPage: Decodable, Sendable {
    let results: [ABSBookGroup]
    let total: Int
    let limit: Int
    let page: Int
}
