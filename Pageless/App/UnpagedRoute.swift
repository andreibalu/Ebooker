//
//  UnpagedRoute.swift
//  Pageless
//

import Foundation
import Observation

enum UnpagedRoute: Equatable, Sendable {
    case downloads
    case resume
    case library

    init?(url: URL) {
        guard url.scheme?.lowercased() == "unpaged" else { return nil }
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
    /// Whether this launch has delivered a file. The leftover-Inbox sweep skips such a launch,
    /// because a cold-launch file already sits in the Inbox when the app starts.
    @ObservationIgnored private(set) var hasReceivedFile = false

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

    func consume(_ route: UnpagedRoute) {
        if pendingRoute == route { pendingRoute = nil }
    }

    /// Takes one file the system handed over. Access starts now, because the grant can lapse
    /// before the sheet needs it, and is recorded only when it started so release stays balanced.
    /// A trailing debounce, restarted per file, closes the batch: a share sheet delivers several
    /// files as separate calls.
    func receiveFile(_ url: URL) {
        hasReceivedFile = true
        let alreadyHeld = buildingHandoff.urls.contains(url)
            || pendingImportHandoff?.urls.contains(url) == true
        guard !alreadyHeld else { return }
        buildingHandoff.urls.append(url)
        if startAccess(url) { buildingHandoff.accessedURLs.append(url) }
        if isAppOwnedInboxFile(url) { buildingHandoff.inboxURLs.append(url) }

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

    /// Sweeps Inbox leftovers once per launch, after the system has had time to deliver a
    /// cold-launch file. Skipped when this launch received one, so a file in flight survives.
    func sweepLeftoverInboxFiles(afterGrace grace: Duration = .seconds(2)) async {
        try? await Task.sleep(for: grace)
        guard !hasReceivedFile, !Task.isCancelled else { return }
        AppInbox.sweep()
    }
}
