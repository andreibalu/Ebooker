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
    nonisolated private static let thumbnailSide: CGFloat = 180
    /// The launch pass waits, so the first seconds after opening the app go to the UI.
    private static let launchDelay: Duration = .seconds(5)
    /// Generated covers render on the main actor (`ImageRenderer`), so they go a few at a time.
    private static let generatedCoverChunk = 6

    private let index: CSSearchableIndex
    private let stateURL: URL
    private var container: ModelContainer?
    private var observers: [NSObjectProtocol] = []
    private var pending: Task<Void, Never>?
    private var isReconciling = false
    private var needsAnotherPass = false
    private var lastPassAt: Date?
    /// True from `start` until the launch pass begins, so a save during the delay doesn't pull it forward.
    private var isLaunchPassPending = false
    /// The id → hash record of what Spotlight holds, for judging whether a save changed anything.
    private var knownHashes: [String: String]?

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
        observers.append(center.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { notification in
            MainActor.assumeIsolated { SpotlightIndexingService.shared.contextDidSave(notification) }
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
        knownHashes = loadRecord().hashes
        isLaunchPassPending = true
        scheduleReconcile(after: Self.launchDelay)
    }

    /// Only a save that touched a book or moment, in a way the index shows, earns a pass. Playback
    /// saves progress every few seconds and must not.
    private func contextDidSave(_ notification: Notification) {
        guard SpotlightSaveFilter.shouldReconcile(
            for: notification,
            // Mid-pass the record is about to change, so an edit that reverts to it would
            // compare equal and be dropped: any indexed save then earns the follow-up pass.
            known: isReconciling ? nil : knownHashes,
            mainContext: container?.mainContext
        ) else { return }
        scheduleReconcile()
    }

    private func applicationDidBecomeActive() {
        if let lastPassAt, Date().timeIntervalSince(lastPassAt) < Self.activeThrottle { return }
        scheduleReconcile()
    }

    func scheduleReconcile(after delay: Duration = SpotlightIndexingService.debounce) {
        guard container != nil else { return }
        // The launch pass already covers anything saved while it waits.
        if isLaunchPassPending, delay == Self.debounce { return }
        pending?.cancel()
        pending = Task { [weak self] in
            if delay > .zero {
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
            }
            self?.isLaunchPassPending = false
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

        let record = loadRecord()
        let plan = SpotlightReconcilePlan.make(
            current: current,
            stored: record.hashes ?? [:],
            resendAll: record.isFromOtherBuild
        )
        if record.hashes != nil, plan.isEmpty {
            knownHashes = plan.newState
            return
        }

        // Cover bytes are captured here (model access is main-actor) and decoded and re-encoded
        // off it; only generated covers, which need `ImageRenderer`, render on the main actor.
        var coverData: [String: Data] = [:]
        var coverTitles: [String: String] = [:]
        for entry in plan.index {
            let key = Self.thumbnailKey(entry)
            guard coverData[key] == nil, coverTitles[key] == nil, let book = coverSources[entry.uniqueIdentifier]
            else { continue }
            if let data = book.coverArtData { coverData[key] = data }
            coverTitles[key] = book.title
        }
        var thumbnails = await Self.downscaledThumbnails(coverData)
        let missing = coverTitles.filter { thumbnails[$0.key] == nil }
        var rendered = 0
        for (key, title) in missing {
            thumbnails[key] = Self.generatedThumbnail(title: title)
            rendered += 1
            if rendered % Self.generatedCoverChunk == 0 { await Task.yield() }
        }
        let items = plan.index.map { $0.searchableItem(thumbnailData: thumbnails[Self.thumbnailKey($0)]) }

        do {
            // No record at all (first run, purged Caches): clear whatever an earlier install left, so
            // nothing stale survives. A record from an older build re-sends over the same ids and
            // deletes only the ids that left. Otherwise one batch carries the whole diff.
            if record.hashes == nil {
                try await index.deleteAllSearchableItems()
            }
            Self.queueBatch(on: index, plan: plan, items: items, hasRecord: record.hashes != nil)
            try await index.endBatch(withClientState: Data(plan.newState.count.description.utf8))
            saveState(plan.newState)
            knownHashes = plan.newState
            Self.logger.info(
                "Spotlight reconciled: \(items.count) indexed, \(plan.deleteIdentifiers.count) removed"
            )
        } catch {
            // Forget the stored record so the next pass starts clean, but keep the in-memory
            // hashes: dropped, every save (playback progress every 5 s) would count as relevant
            // and wipe and re-send the whole index each time.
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

    private static func thumbnailKey(_ entry: SpotlightEntry) -> String {
        entry.coverTitle + "|" + String(entry.coverFingerprint ?? -1)
    }

    /// Decodes and re-encodes each cover off the main actor. A cover that can't be decoded is left
    /// out, and the caller falls back to a generated one.
    @concurrent
    private static func downscaledThumbnails(_ covers: [String: Data]) async -> [String: Data] {
        var result: [String: Data] = [:]
        for (key, data) in covers {
            if let scaled = downscaled(data) { result[key] = scaled }
        }
        return result
    }

    private static func generatedThumbnail(title: String) -> Data? {
        GeneratedCoverView.renderImage(title: title, side: thumbnailSide / UIScreen.main.scale)?
            .jpegData(compressionQuality: 0.8)
    }

    nonisolated private static func downscaled(_ data: Data) -> Data? {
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

    /// What this device last sent. `hashes` is nil when there is no usable record (first run, purged
    /// Caches). A record from an older build keeps its hashes, to know which ids left, but is
    /// flagged so every item is re-sent in case the system dropped the index during the update.
    private struct Record {
        var hashes: [String: String]?
        var isFromOtherBuild = false
    }

    private func loadRecord() -> Record {
        guard let data = try? Data(contentsOf: stateURL),
              let state = try? JSONDecoder().decode(State.self, from: data)
        else { return Record(hashes: nil) }
        return Record(hashes: state.hashes, isFromOtherBuild: state.build != Self.currentBuild)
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
