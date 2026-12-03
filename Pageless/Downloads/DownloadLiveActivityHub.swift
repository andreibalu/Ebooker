//
//  DownloadLiveActivityHub.swift
//  Pageless
//

import Foundation
import UIKit

enum DownloadActivitySource: Hashable, Sendable {
    case librivox
    case audiobookshelf
}

/// Single `@MainActor` owner of the download Live Activity across all download sources.
@MainActor
final class DownloadLiveActivityHub {
    static let shared = DownloadLiveActivityHub()

    private var controller: DownloadLiveActivityControlling
    private var isAppActive: @MainActor () -> Bool
    private var entriesBySource: [DownloadActivitySource: [any DownloadActivityEntry]] = [:]

    init(
        controller: DownloadLiveActivityControlling? = nil,
        isAppActive: @escaping @MainActor () -> Bool = { UIApplication.shared.applicationState == .active }
    ) {
        self.controller = controller ?? DownloadLiveActivityController()
        self.isAppActive = isAppActive
    }

    func configure(
        controller: DownloadLiveActivityControlling,
        isAppActive: @escaping @MainActor () -> Bool
    ) {
        self.controller = controller
        self.isAppActive = isAppActive
    }

    func update(source: DownloadActivitySource, entries: [any DownloadActivityEntry]) {
        let snapshot = applyUpdate(source: source, entries: entries)
        let active = isAppActive()
        Task {
            await controller.synchronize(snapshot: snapshot, appIsActive: active)
        }
    }

    func updateAndSynchronize(source: DownloadActivitySource, entries: [any DownloadActivityEntry]) async {
        let snapshot = applyUpdate(source: source, entries: entries)
        await controller.synchronize(snapshot: snapshot, appIsActive: isAppActive())
    }

    private func applyUpdate(
        source: DownloadActivitySource,
        entries: [any DownloadActivityEntry]
    ) -> DownloadActivitySnapshot? {
        if entries.isEmpty {
            entriesBySource.removeValue(forKey: source)
        } else {
            entriesBySource[source] = entries
        }
        let allEntries = entriesBySource.values.flatMap { $0 }
        return DownloadActivitySnapshot.aggregateAny(allEntries)
    }
}
