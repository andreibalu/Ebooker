//
//  SpotlightIndexingService.swift
//  Pageless
//

import CoreData
import CoreSpotlight
import ImageIO
import OSLog
import SwiftData
import UIKit
import UniformTypeIdentifiers

/// Keeps the on-device Spotlight index equal to the Library-visible books and their moments
/// (slice 10, decision 5). It reconciles rather than rebuilds: each pass builds the current set,
/// sends only new or changed items and deletes ids that left. What it last sent is recorded in a
/// Caches file on this device (never in the synced store), so a restore or a purge simply
/// re-indexes everything.
@MainActor
final class SpotlightIndexingService {
    static let shared = SpotlightIndexingService()

    private static let logger = Logger(subsystem: "andreibaludev.Pageless", category: "Spotlight")
    /// Saves arrive in bursts (an import writes many times), so a pass waits for them to settle.
    nonisolated private static let debounce: Duration = .seconds(2)
    /// Becoming active only re-checks when no pass ran this recently.
    private static let activeThrottle: TimeInterval = 60
    private static let thumbnailSide: CGFloat = 180

    private let index: CSSearchableIndex
    private let stateURL: URL
    private var container: ModelContainer?
    private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?
    private var isReconciling = false
    private var needsAnotherPass = false
    private var lastPassAt: Date?

    /// A named index, not `.default()`: only a named index supports batches (`beginIndexBatch`
    /// on the default one raises "Batching not supported" and kills the app).
    nonisolated static func makeIndex() -> CSSearchableIndex {
        CSSearchableIndex(name: "Unpaged")
    }

    init(
        index: CSSearchableIndex = SpotlightIndexingService.makeIndex(),
        stateURL: URL = SpotlightIndexingService.defaultStateURL()
    ) {
        self.index = index
        self.stateURL = stateURL
    }

    nonisolated static func defaultStateURL() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return caches.appendingPathComponent("Spotlight", isDirectory: true)
            .appendingPathComponent("index-state.json")
    }

    /// Starts indexing: one pass now, then after saves, CloudKit imports and returning to the
    /// foreground. Calling it again is a no-op.
    func start(container: ModelContainer) {
        guard self.container == nil else { return }
        self.container = container
        guard CSSearchableIndex.isIndexingAvailable() else { return }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SpotlightIndexingService.shared.scheduleReconcile() }
        })
        observers.append(center.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification,
            object: nil,
            queue: .main
        ) { notification in
            guard let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event,
                  event.type == .import, event.endDate != nil
            else { return }
            MainActor.assumeIsolated { SpotlightIndexingService.shared.scheduleReconcile() }
        })
        observers.append(center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { SpotlightIndexingService.shared.applicationDidBecomeActive() }
        })
        scheduleReconcile(after: .zero)
    }

    private func applicationDidBecomeActive() {
        if let lastPassAt, Date().timeIntervalSince(lastPassAt) < Self.activeThrottle { return }
        scheduleReconcile()
    }

    func scheduleReconcile(after delay: Duration = SpotlightIndexingService.debounce) {
        guard container != nil else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            await self?.reconcile()
        }
    }

    /// One pass. A save during a pass queues exactly one more.
    func reconcile() async {
        guard let container else { return }
        if isReconciling {
            needsAnotherPass = true
            return
        }
        // The store sits behind data protection; a locked device reads nothing useful.
        guard UIApplication.shared.isProtectedDataAvailable else { return }
        isReconciling = true
        defer { isReconciling = false }
        repeat {
            needsAnotherPass = false
            await reconcileOnce(context: container.mainContext)
            lastPassAt = Date()
        } while needsAnotherPass
    }

    private func reconcileOnce(context: ModelContext) async {
        let books: [Audiobook]
        do {
            books = try context.fetch(FetchDescriptor<Audiobook>())
        } catch {
            Self.logger.error("Spotlight fetch failed: \(error.localizedDescription, privacy: .public)")
            return
        }
        let visible = LibraryBookVisibility.visibleBooks(in: books) { _ in nil }
        var current: [SpotlightEntry] = []
        var coverSources: [String: Audiobook] = [:]
        for book in visible {
            let entry = SpotlightEntry.book(book)
            current.append(entry)
            coverSources[entry.uniqueIdentifier] = book
            for moment in book.moments {
                guard let momentEntry = SpotlightEntry.moment(moment) else { continue }
                current.append(momentEntry)
                coverSources[momentEntry.uniqueIdentifier] = book
            }
        }

        let stored = loadState()
        let plan = SpotlightReconcilePlan.make(current: current, stored: stored ?? [:])
        if stored != nil, plan.isEmpty { return }

        var thumbnails: [String: Data] = [:]
        let items = plan.index.map { entry -> CSSearchableItem in
            let key = entry.coverTitle + "|" + String(entry.coverFingerprint ?? -1)
            if thumbnails[key] == nil, let book = coverSources[entry.uniqueIdentifier] {
                thumbnails[key] = Self.thumbnail(for: book)
            }
            return entry.searchableItem(thumbnailData: thumbnails[key])
        }

        do {
            // No record (first run, purged Caches, new build): clear whatever an earlier pass or
            // install left, so nothing stale survives. Otherwise one batch carries the whole diff.
            if stored == nil {
                try await index.deleteAllSearchableItems()
            }
            Self.queueBatch(on: index, plan: plan, items: items, hasRecord: stored != nil)
            try await index.endBatch(withClientState: Data(plan.newState.count.description.utf8))
            saveState(plan.newState)
            Self.logger.info(
                "Spotlight reconciled: \(items.count) indexed, \(plan.deleteIdentifiers.count) removed"
            )
        } catch {
            // Forget the record so the next pass starts clean.
            try? FileManager.default.removeItem(at: stateURL)
            Self.logger.error("Spotlight indexing failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Queues the diff inside a batch. Synchronous on purpose: inside a batch the per-call
    /// completions only arrive with `endBatch`, so awaiting them here would never return.
    private static func queueBatch(
        on index: CSSearchableIndex,
        plan: SpotlightReconcilePlan,
        items: [CSSearchableItem],
        hasRecord: Bool
    ) {
        index.beginBatch()
        if hasRecord {
            if !plan.deleteDomains.isEmpty {
                index.deleteSearchableItems(withDomainIdentifiers: plan.deleteDomains, completionHandler: nil)
            }
            if !plan.deleteIdentifiers.isEmpty {
                index.deleteSearchableItems(withIdentifiers: plan.deleteIdentifiers, completionHandler: nil)
            }
        }
        if !items.isEmpty {
            index.indexSearchableItems(items, completionHandler: nil)
        }
    }

    // MARK: - Thumbnails

    private static func thumbnail(for book: Audiobook) -> Data? {
        if let data = book.coverArtData, let scaled = downscaled(data) { return scaled }
        return GeneratedCoverView.renderImage(title: book.title, side: thumbnailSide / UIScreen.main.scale)?
            .jpegData(compressionQuality: 0.8)
    }

    private static func downscaled(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: thumbnailSide,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.8)
    }

    // MARK: - Local record

    private struct State: Codable {
        var build: String
        var hashes: [String: String]
    }

    private static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    /// Nil when there is no usable record. A new build starts over, in case the system dropped
    /// the index during the update.
    private func loadState() -> [String: String]? {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(State.self, from: data),
              state.build == Self.currentBuild
        else { return nil }
        return state.hashes
    }

    private func saveState(_ hashes: [String: String]) {
        do {
            try FileManager.default.createDirectory(
                at: stateURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let data = try JSONEncoder().encode(State(build: Self.currentBuild, hashes: hashes))
            try data.write(to: stateURL, options: .atomic)
        } catch {
            Self.logger.error("Spotlight record not saved: \(error.localizedDescription, privacy: .public)")
        }
    }
}
