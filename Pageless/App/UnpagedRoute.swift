//
//  UnpagedRoute.swift
//  Pageless
//

import CoreSpotlight
import Foundation
import Observation
import SwiftData

enum UnpagedRoute: Equatable, Sendable {
    case downloads
    case resume
    case library
    /// `unpaged://book/<uuid>`: that book's detail screen. Never starts playback.
    case book(UUID)
    /// `unpaged://moment/<uuid>`: the moment's book with the moment highlighted. Never starts playback.
    case moment(UUID)

    init?(url: URL) {
        guard url.scheme?.lowercased() == "unpaged" else { return nil }
        let host = url.host?.lowercased()
        if host == "book" || host == "moment" {
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count == 1, let id = UUID(uuidString: parts[0]) else { return nil }
            self = host == "book" ? .book(id) : .moment(id)
            return
        }
        if url.host?.lowercased() == "resume", url.path.isEmpty || url.path == "/" {
            self = .resume
            return
        }
        if url.host?.lowercased() == "library", url.path.isEmpty || url.path == "/" {
            self = .library
            return
        }
        guard url.host?.lowercased() == "library",
              url.pathComponents == ["/", "downloads"]
        else { return nil }
        self = .downloads
    }

    /// A Spotlight result tap. The searchable item's unique id is `book.<uuid>` or `moment.<uuid>`
    /// (`SpotlightIndexingService`); anything else is not ours.
    init?(userActivity: NSUserActivity) {
        guard userActivity.activityType == CSSearchableItemActionType,
              let identifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String
        else { return nil }
        self.init(spotlightIdentifier: identifier)
    }

    init?(spotlightIdentifier identifier: String) {
        guard let dot = identifier.firstIndex(of: ".") else { return nil }
        let kind = identifier[..<dot]
        guard let id = UUID(uuidString: String(identifier[identifier.index(after: dot)...])) else { return nil }
        switch kind {
        case "book": self = .book(id)
        case "moment": self = .moment(id)
        default: return nil
        }
    }

    /// The `unpaged://` link for a book or moment route; nil for the other routes.
    var url: URL? {
        switch self {
        case .book(let id): URL(string: "unpaged://book/\(id.uuidString)")
        case .moment(let id): URL(string: "unpaged://moment/\(id.uuidString)")
        default: nil
        }
    }
}

@MainActor
@Observable
final class UnpagedRouter {
    var pendingRoute: UnpagedRoute?

    /// Files received through Open In, share sheet or AirDrop, waiting for `ContentView` to drain
    /// them. Kept out of `UnpagedRoute` because that enum is `Equatable` and holds no security scope.
    private(set) var pendingImportHandoff: ImportHandoff?

    @ObservationIgnored private var buildingHandoff = UnpagedRouter.emptyHandoff
    @ObservationIgnored private var debounceTask: Task<Void, Never>?
    @ObservationIgnored private let importDebounce: Duration
    @ObservationIgnored private let startAccess: (URL) -> Bool
    @ObservationIgnored private let isAppOwnedInboxFile: (URL) -> Bool

    init(
        importDebounce: Duration = .milliseconds(400),
        startAccess: @escaping (URL) -> Bool = { $0.startAccessingSecurityScopedResource() },
        isAppOwnedInboxFile: @escaping (URL) -> Bool = { AppInbox.isAppOwned($0) }
    ) {
        self.importDebounce = importDebounce
        self.startAccess = startAccess
        self.isAppOwnedInboxFile = isAppOwnedInboxFile
    }

    private static var emptyHandoff: ImportHandoff {
        ImportHandoff(urls: [], accessedURLs: [], inboxURLs: [])
    }

    func open(_ url: URL) {
        pendingRoute = UnpagedRoute(url: url)
    }

    /// Spotlight taps. Held in `pendingRoute` like a link, so a cold launch keeps it until
    /// `ContentView` can show it.
    func open(userActivity: NSUserActivity) {
        guard let route = UnpagedRoute(userActivity: userActivity) else { return }
        pendingRoute = route
    }

    func consume(_ route: UnpagedRoute) {
        if pendingRoute == route { pendingRoute = nil }
    }

    /// Takes one file the system handed over. Access starts now, because the grant can lapse
    /// before the sheet needs it, and is recorded only when it started so release stays balanced.
    /// A trailing debounce, restarted per file, closes the batch: a share sheet delivers several
    /// files as separate calls.
    func receiveFile(_ url: URL) {
        let alreadyHeld = buildingHandoff.urls.contains(url)
            || pendingImportHandoff?.urls.contains(url) == true
        guard !alreadyHeld else { return }
        buildingHandoff.urls.append(url)
        if startAccess(url) { buildingHandoff.accessedURLs.append(url) }
        if isAppOwnedInboxFile(url) {
            buildingHandoff.inboxURLs.append(url)
            // Held from now until an import flow ends, so a sweep never takes it, however old it looks.
            AppInbox.protect([url])
        }

        debounceTask?.cancel()
        debounceTask = Task { [weak self, importDebounce] in
            try? await Task.sleep(for: importDebounce)
            guard !Task.isCancelled else { return }
            self?.publishBuildingHandoff()
        }
    }

    /// Returns the published handoff and clears it. The caller owns the access and Inbox files.
    func takeImportHandoff() -> ImportHandoff? {
        defer { pendingImportHandoff = nil }
        return pendingImportHandoff
    }

    private func publishBuildingHandoff() {
        let batch = buildingHandoff
        buildingHandoff = Self.emptyHandoff
        guard !batch.urls.isEmpty else { return }
        if var pending = pendingImportHandoff {
            pending.urls += batch.urls
            pending.accessedURLs += batch.accessedURLs
            pending.inboxURLs += batch.inboxURLs
            pendingImportHandoff = pending
        } else {
            pendingImportHandoff = batch
        }
    }

    /// Sweeps old Inbox leftovers once per launch. It deletes only entries more than ten minutes old
    /// and never a file a flow holds (`AppInbox.sweep`), so it needs no wait for a cold-launch file to
    /// arrive: that file is fresh.
    func sweepLeftoverInboxFiles() {
        AppInbox.sweep()
    }
}

/// Where a book or moment route lands (slice 10, decision 6). Lookups go by the model's UUID and
/// skip a row already marked deleted, so a link to a book iCloud just removed lands on the Library
/// instead of trapping on a dead model.
enum UnpagedRouteDestination: Equatable {
    /// The book's detail screen, with an optional moment to highlight.
    case bookDetail(Audiobook, highlightMomentID: UUID?)
    /// The search sheet's Moments scope showing this one moment: its book is not in the Library.
    case momentSearch(UUID)
    /// Unknown, deleted or hidden: the Library tab, no error.
    case library

    @MainActor
    static func resolve(
        _ route: UnpagedRoute,
        in context: ModelContext,
        downloadEntry: (Audiobook) -> LibriVoxDownloadManager.Entry? = { _ in nil }
    ) -> UnpagedRouteDestination? {
        func isVisible(_ book: Audiobook) -> Bool {
            LibraryBookVisibility.includes(book, tab: .allBooks, downloadEntry: downloadEntry(book))
        }
        switch route {
        case .book(let id):
            var descriptor = FetchDescriptor<Audiobook>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let book = (try? context.fetch(descriptor))?.first, !book.isDeleted, isVisible(book)
            else { return .library }
            return .bookDetail(book, highlightMomentID: nil)
        case .moment(let id):
            var descriptor = FetchDescriptor<Moment>(predicate: #Predicate { $0.id == id })
            descriptor.fetchLimit = 1
            guard let moment = (try? context.fetch(descriptor))?.first, !moment.isDeleted,
                  let book = moment.audiobook, !book.isDeleted
            else { return .library }
            return isVisible(book) ? .bookDetail(book, highlightMomentID: id) : .momentSearch(id)
        case .downloads, .resume, .library:
            return nil
        }
    }
}
