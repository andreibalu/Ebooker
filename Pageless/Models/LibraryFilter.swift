//
//  LibraryFilter.swift
//  Pageless
//

import Foundation

enum AudiobookListeningStatus: Equatable {
    case notStarted
    case inProgress
    case finished
}

enum LibraryStatusFilter: String, CaseIterable, Identifiable {
    case all, inProgress, notStarted, finished

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .inProgress: "In Progress"
        case .notStarted: "Not Started"
        case .finished: "Finished"
        }
    }

    fileprivate func includes(_ status: AudiobookListeningStatus) -> Bool {
        switch self {
        case .all: true
        case .inProgress: status == .inProgress
        case .notStarted: status == .notStarted
        case .finished: status == .finished
        }
    }
}

enum LibraryAvailabilityFilter: String, CaseIterable, Identifiable {
    case all, downloaded, streaming

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .downloaded: "Downloaded"
        case .streaming: "Streaming"
        }
    }
}

enum LibrarySourceFilter: String, CaseIterable, Identifiable {
    case all, myFiles, librivox, audiobookshelf

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .myFiles: "My Files"
        case .librivox: "LibriVox"
        case .audiobookshelf: "Audiobookshelf"
        }
    }

    /// The source a book came from. Never `.all`.
    static func source(of book: Audiobook) -> LibrarySourceFilter {
        if book.isAudiobookshelfBook { return .audiobookshelf }
        if book.isFreeBook { return .librivox }
        return .myFiles
    }
}

/// What the Library tab's filter bar selects. Applied after the tab's visibility rules.
struct LibraryFilter: Equatable {
    var status: LibraryStatusFilter = .all
    var availability: LibraryAvailabilityFilter = .all
    var source: LibrarySourceFilter = .all
    /// A list name (Up Next included); nil is every book.
    var listName: String?
    /// Hides finished books while `status` is All; any other status already says which to show.
    var hideFinished = false

    /// Something narrows the grid, so the bar shows "Clear" and an empty result offers Clear Filters.
    var isActive: Bool {
        status != .all || availability != .all || source != .all || listName != nil || hideFinished
    }

    func matches(_ book: Audiobook) -> Bool {
        let listeningStatus = book.listeningStatus
        guard status.includes(listeningStatus) else { return false }
        if status == .all, hideFinished, listeningStatus == .finished { return false }
        switch availability {
        case .all: break
        case .downloaded: if !book.isDownloaded { return false }
        case .streaming: if !book.isStreamingOnly { return false }
        }
        if source != .all, LibrarySourceFilter.source(of: book) != source { return false }
        if let listName, !LibraryLists.contains(listName, in: book) { return false }
        return true
    }

    /// The sources `books` come from, never `.all`. The Source chip shows only when there is more than one.
    static func sources(in books: [Audiobook]) -> Set<LibrarySourceFilter> {
        Set(books.map(LibrarySourceFilter.source(of:)))
    }

    /// Source and List fall back to All when no visible book is left to choose (a book moved or a
    /// list emptied while the filter was set). A Source chip that is hidden (one source or none
    /// left) counts as All, so the stored choice resets too and can't return when a second source
    /// does. A List takes the spelling of the list that exists now (a rename, including a
    /// case-only one, keeps the filter on it).
    func resetting(availableSources: Set<LibrarySourceFilter>, availableLists: [String]) -> LibraryFilter {
        var result = self
        if source != .all, availableSources.count <= 1 || !availableSources.contains(source) {
            result.source = .all
        }
        if let listName {
            let key = MomentSearch.fold(listName.trimmingCharacters(in: .whitespacesAndNewlines))
            if LibraryLists.isUpNext(listName) {
                result.listName = LibraryLists.upNext
            } else if let existing = availableLists.first(where: { MomentSearch.fold($0) == key }) {
                result.listName = existing
            } else {
                result.listName = nil
            }
        }
        return result
    }
}
