//
//  OtherFiles.swift
//  Pageless
//
//  Settings → Downloaded audio → Other files: what each entry no book claims is, and whether it
//  may be deleted or restored. The rules are pure (`OtherFilesRules`); `OtherFilesActions`
//  gathers the claims on the main actor right before it touches a file
//  (docs/ios/system-surfaces.md → Other files).
//

import AVFoundation
import Foundation
import SwiftData

/// Everything that still names an entry. An entry any of these name is never deleted.
nonisolated struct OtherFilesClaims: Sendable, Equatable {
    /// Every `Audiobook.folderName`, archived and cloud-only records included.
    var bookFolders: Set<String> = []
    /// Audiobookshelf manifest names (`<bookID>.json`) and job ids, failed jobs included.
    var absEntries: Set<String> = []
    /// `Audiobooks` folders a LibriVox or older free-book job will write into.
    var freeBookJobFolders: Set<String> = []
    /// Any LibriVox or older free-book job manifest exists.
    var hasFreeBookJobs = false
    /// The player's current book's folder.
    var currentBookFolder: String?
    /// `.transactions/<id>` ids still running in this launch.
    var runningTransactions: Set<String> = []
}

/// With sync on, deletes wait for a successful CloudKit import and a signed-in account: an account
/// change re-imports records in batches, and until then every book folder looks like a leftover.
nonisolated struct OtherFilesGate: Sendable, Equatable {
    var syncOn: Bool
    var importSucceeded: Bool
    var accountAvailable: Bool

    var isOpen: Bool { !syncOn || (importSucceeded && accountAvailable) }
}

/// A record a transaction backup can go back to: its folder is missing or empty.
nonisolated struct OtherFilesRestoreCandidate: Sendable, Equatable {
    let bookID: UUID
    let title: String
    let folderName: String
    /// The record's stored track file names (non-empty ones).
    let trackFileNames: Set<String>
    var isInActiveLibrary: Bool = true
}

nonisolated struct OtherFilesRestore: Sendable, Equatable, Hashable {
    let bookID: UUID
    let title: String
    let folderName: String
    /// The `backup*` folder inside the transaction that holds the book's files.
    let backupFolder: String
}

nonisolated enum OtherFileKind: Sendable, Equatable {
    case leftoverBook
    case transaction
    case audiobookshelfStaging
    case freeBookStaging
    case looseFile

    /// The kind's own name, used when the entry has no audio to name it by.
    var label: String? {
        switch self {
        case .leftoverBook, .looseFile: nil
        case .transaction: "Unfinished library change"
        case .audiobookshelfStaging: "Unfinished Audiobookshelf download"
        case .freeBookStaging: "Free book download in progress"
        }
    }
}

nonisolated enum OtherFileStatus: Sendable, Equatable {
    case deletable
    /// Claimed, running, or changed within the last day.
    case inUse
    /// Sync is on and CloudKit hasn't finished an import, or the account is away.
    case waitingForICloud
    /// A transaction backup that is a record's missing audio: restore it, never delete it.
    case belongsTo(OtherFilesRestore)

    var accessibilityValue: String? {
        switch self {
        case .deletable: nil
        case .inUse: "In use"
        case .waitingForICloud: "Waiting for iCloud"
        case .belongsTo(let restore): "Belongs to \(restore.title)"
        }
    }
}

nonisolated enum OtherFilesRules {
    /// An entry touched more recently than this is left alone. A backstop behind the claims.
    static let recencyWindow: TimeInterval = 24 * 60 * 60

    static func kind(of entry: DownloadedAudioUsage.Entry) -> OtherFileKind {
        switch entry.root {
        case .audiobooks:
            if entry.name.hasPrefix(".transactions") { return .transaction }
            return entry.isDirectory ? .leftoverBook : .looseFile
        case .absDownloads:
            if entry.isDirectory || entry.name.hasSuffix(".json") { return .audiobookshelfStaging }
            return .looseFile
        case .libriVoxJobs, .legacyFreeBookJobs:
            return .freeBookStaging
        }
    }

    /// `.transactions/<id>` → `<id>`.
    static func transactionID(of entry: DownloadedAudioUsage.Entry) -> String? {
        guard entry.root == .audiobooks, entry.name.hasPrefix(".transactions/") else { return nil }
        return String(entry.name.dropFirst(".transactions/".count))
    }

    /// The first record whose stored track names are all in one `backup*` folder and whose own
    /// folder is missing or empty (`occupiedFolders` holds the non-empty ones). Ties go to the
    /// book in the active library, then the lower id, so the answer is stable.
    static func restoreMatch(
        for entry: DownloadedAudioUsage.Entry,
        candidates: [OtherFilesRestoreCandidate],
        occupiedFolders: Set<String>
    ) -> OtherFilesRestore? {
        guard transactionID(of: entry) != nil, !entry.backupFiles.isEmpty else { return nil }
        let ordered = candidates.sorted { lhs, rhs in
            if lhs.isInActiveLibrary != rhs.isInActiveLibrary { return lhs.isInActiveLibrary }
            return lhs.bookID.uuidString < rhs.bookID.uuidString
        }
        for backup in entry.backupFiles.keys.sorted() {
            let files = entry.backupFiles[backup] ?? []
            for candidate in ordered
            where !candidate.trackFileNames.isEmpty
                && !candidate.folderName.isEmpty
                && !occupiedFolders.contains(candidate.folderName)
                && candidate.trackFileNames.isSubset(of: files) {
                return OtherFilesRestore(
                    bookID: candidate.bookID,
                    title: candidate.title,
                    folderName: candidate.folderName,
                    backupFolder: backup
                )
            }
        }
        return nil
    }

    /// Claims first, then a backup's owner, then the iCloud gate, then the recency backstop.
    static func status(
        of entry: DownloadedAudioUsage.Entry,
        claims: OtherFilesClaims,
        gate: OtherFilesGate,
        restore: OtherFilesRestore?,
        now: Date
    ) -> OtherFileStatus {
        if isClaimed(entry, claims: claims) { return .inUse }
        if let restore { return .belongsTo(restore) }
        if !gate.isOpen { return .waitingForICloud }
        // No date read means nothing proves the entry is old.
        guard let newest = entry.newestDate, now.timeIntervalSince(newest) >= recencyWindow else { return .inUse }
        return .deletable
    }

    static func isClaimed(_ entry: DownloadedAudioUsage.Entry, claims: OtherFilesClaims) -> Bool {
        switch entry.root {
        case .audiobooks:
            if entry.name == ".transactions" { return true }
            if let id = transactionID(of: entry) { return claims.runningTransactions.contains(id) }
            return claims.bookFolders.contains(entry.name)
                || claims.freeBookJobFolders.contains(entry.name)
                || claims.currentBookFolder == entry.name
        case .absDownloads:
            return claims.absEntries.contains(entry.name)
        case .libriVoxJobs, .legacyFreeBookJobs:
            return claims.hasFreeBookJobs
        }
    }

    // MARK: - Names

    /// "001-Chapter_One.mp3" → "Chapter One": the import prefixes an order number and swaps
    /// spaces for underscores (`LibraryImportService.sanitizedFileName`).
    static func readableStoredName(_ path: String) -> String? {
        let file = (path as NSString).lastPathComponent
        var stem = (file as NSString).deletingPathExtension
        if let range = stem.range(of: #"^\d+[-_ .]+"#, options: .regularExpression) {
            stem.removeSubrange(range)
        }
        stem = stem.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return stem.isEmpty ? nil : stem
    }

    struct Tags: Sendable, Equatable {
        var album: String?
        var title: String?
        var artist: String?
    }

    /// Album name, then title, from the first audio file's tags; else its stored name; else the
    /// kind's label or "Unknown audio". Loose files go by their own name.
    static func displayName(entry: DownloadedAudioUsage.Entry, kind: OtherFileKind, tags: Tags?) -> String {
        if kind == .looseFile { return (entry.name as NSString).lastPathComponent }
        if let name = nonEmpty(tags?.album) ?? nonEmpty(tags?.title) { return name }
        if let first = entry.audioFiles.first, let name = readableStoredName(first) { return name }
        return kind.label ?? "Unknown audio"
    }

    /// "Unfinished library change · Artist · 12 files · 3 days ago". The kind leads unless it is
    /// already the name.
    static func detail(
        entry: DownloadedAudioUsage.Entry,
        kind: OtherFileKind,
        name: String,
        tags: Tags?,
        now: Date
    ) -> String {
        var parts: [String] = []
        if let label = kind.label, label != name { parts.append(label) }
        if let artist = nonEmpty(tags?.artist) { parts.append(artist) }
        parts.append(entry.fileCount == 1 ? "1 file" : "\(entry.fileCount) files")
        if let date = entry.newestDate {
            let formatter = RelativeDateTimeFormatter()
            formatter.unitsStyle = .full
            parts.append(formatter.localizedString(for: date, relativeTo: now))
        }
        return parts.joined(separator: " · ")
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Reads the common tags of one audio file, off the main actor.
    @concurrent
    static func readTags(_ url: URL) async -> Tags? {
        let asset = AVURLAsset(url: url)
        guard let items = try? await asset.load(.commonMetadata) else { return nil }
        var tags = Tags()
        for item in items {
            guard let key = item.commonKey,
                  let value = try? await item.load(.stringValue) else { continue }
            switch key {
            case .commonKeyAlbumName: tags.album = tags.album ?? value
            case .commonKeyTitle: tags.title = tags.title ?? value
            case .commonKeyArtist: tags.artist = tags.artist ?? value
            default: break
            }
        }
        return tags
    }
}

/// One row of the Other files page.
nonisolated struct OtherFileItem: Sendable, Equatable, Identifiable {
    let entry: DownloadedAudioUsage.Entry
    let kind: OtherFileKind
    let displayName: String
    let detail: String
    var status: OtherFileStatus

    var id: String { entry.id }
    var bytes: Int64 { entry.bytes }
}

@MainActor
enum OtherFilesActions {
    /// Every claim, read now: records, manifests on disk, the player and running transactions.
    static func claims(
        modelContext: ModelContext,
        currentBook: Audiobook?,
        libriVoxJobs: URL = DownloadedAudioStorage.libriVoxJobsDirectory,
        legacyJobs: URL = DownloadedAudioStorage.legacyFreeBookJobsDirectory,
        absDownloads: URL = DownloadedAudioStorage.absDownloadsDirectory
    ) -> OtherFilesClaims {
        var claims = OtherFilesClaims()
        let books = (try? modelContext.fetch(FetchDescriptor<Audiobook>())) ?? []
        claims.bookFolders = Set(books.map(\.folderName).filter { !$0.isEmpty })
        if let currentBook, !currentBook.isDeleted { claims.currentBookFolder = currentBook.folderName }
        claims.runningTransactions = LibraryMutationTransaction.runningIDs

        let fileManager = FileManager.default
        for manifest in (try? fileManager.contentsOfDirectory(at: absDownloads, includingPropertiesForKeys: nil)) ?? []
        where manifest.pathExtension == "json" {
            claims.absEntries.insert(manifest.lastPathComponent)
            if let data = try? Data(contentsOf: manifest),
               let job = try? JSONDecoder().decode(ABSDownloadJob.self, from: data) {
                claims.absEntries.insert(job.id.uuidString)
            }
        }
        for job in ABSDownloadManager.shared.jobs.values {
            claims.absEntries.insert(job.id.uuidString)
            claims.absEntries.insert("\(job.bookID.uuidString).json")
        }

        let libriVoxManifests = manifests(in: libriVoxJobs)
        for url in libriVoxManifests {
            guard let data = try? Data(contentsOf: url),
                  let job = try? JSONDecoder().decode(LibriVoxDownloadJob.self, from: data) else { continue }
            if let destination = job.destinationFolderName { claims.freeBookJobFolders.insert(destination) }
            if case .existing(let id) = job.target, let book = books.first(where: { $0.id == id }) {
                claims.freeBookJobFolders.insert(book.folderName)
            }
        }
        let legacyManifests = manifests(in: legacyJobs)
        for url in legacyManifests {
            guard let data = try? Data(contentsOf: url),
                  let job = try? JSONDecoder().decode(LegacyFreeBookDownloadJob.self, from: data) else { continue }
            claims.freeBookJobFolders.insert(job.folderName)
        }
        // An unreadable manifest still counts: its job may be mid-write.
        claims.hasFreeBookJobs = !libriVoxManifests.isEmpty || !legacyManifests.isEmpty
        return claims
    }

    private static func manifests(in root: URL) -> [URL] {
        let folder = root.appendingPathComponent("Manifests", isDirectory: true)
        return ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
    }

    static func gate() -> OtherFilesGate {
        OtherFilesGate(
            syncOn: IcloudSyncGate.isEnabled(),
            importSucceeded: CloudKitImportStatus.shared.importSucceededThisLaunch,
            accountAvailable: CloudKitImportStatus.shared.isAccountAvailable
        )
    }

    /// Records whose folder is missing or empty, the only ones a backup may go back to.
    static func restoreCandidates(modelContext: ModelContext, root: URL = DownloadedAudioStorage.audiobooksDirectory)
        -> (candidates: [OtherFilesRestoreCandidate], occupied: Set<String>) {
        let books = (try? modelContext.fetch(FetchDescriptor<Audiobook>())) ?? []
        var candidates: [OtherFilesRestoreCandidate] = []
        var occupied: Set<String> = []
        for book in books where !book.folderName.isEmpty {
            let names = Set(book.tracks.map(\.storedFileName).filter { !$0.isEmpty })
            guard !names.isEmpty else { continue }
            if folderHasFiles(book.folderName, root: root) { occupied.insert(book.folderName); continue }
            candidates.append(.init(
                bookID: book.id,
                title: book.title,
                folderName: book.folderName,
                trackFileNames: names,
                isInActiveLibrary: book.isInActiveLibrary
            ))
        }
        return (candidates, occupied)
    }

    private static func folderHasFiles(_ folderName: String, root: URL) -> Bool {
        guard let folder = try? LibraryMutationTransaction.folderURL(for: folderName, rootURL: root) else { return false }
        return !((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).isEmpty
    }

    /// Classifies entries with claims read now.
    static func statuses(
        for entries: [DownloadedAudioUsage.Entry],
        modelContext: ModelContext,
        currentBook: Audiobook?,
        now: Date = .now
    ) -> [String: OtherFileStatus] {
        let claims = claims(modelContext: modelContext, currentBook: currentBook)
        let gate = gate()
        let restore = restoreCandidates(modelContext: modelContext)
        var result: [String: OtherFileStatus] = [:]
        for entry in entries {
            let match = OtherFilesRules.restoreMatch(
                for: entry, candidates: restore.candidates, occupiedFolders: restore.occupied
            )
            result[entry.id] = OtherFilesRules.status(of: entry, claims: claims, gate: gate, restore: match, now: now)
        }
        return result
    }

    /// Deletes the entries that are still deletable: each is walked again off the main actor for
    /// fresh dates, then judged on the main actor with claims read right then, then removed.
    /// Returns how many went.
    @discardableResult
    static func delete(
        _ entries: [DownloadedAudioUsage.Entry],
        modelContext: ModelContext,
        currentBook: Audiobook?
    ) async -> Int {
        var fresh: [DownloadedAudioUsage.Entry] = []
        for entry in entries { fresh.append(await DownloadedAudioStorage.rescan(entry)) }
        let statuses = statuses(for: fresh, modelContext: modelContext, currentBook: currentBook)
        var removed = 0
        for entry in fresh where statuses[entry.id] == .deletable {
            guard let url = url(of: entry) else { continue }
            do {
                try FileManager.default.removeItem(at: url)
                removed += 1
            } catch {
                continue
            }
        }
        return removed
    }

    enum RestoreError: LocalizedError {
        case notRestorable
        case folderInUse

        var errorDescription: String? {
            switch self {
            case .notRestorable: "These files can't be restored right now."
            case .folderInUse: "The book already has files on this iPhone."
            }
        }
    }

    /// Moves a backup back to its book's folder (only when that folder is absent or empty), lets
    /// the book's download state follow its files, and drops the transaction once no backup is
    /// left in it.
    static func restore(
        _ entry: DownloadedAudioUsage.Entry,
        modelContext: ModelContext,
        currentBook: Audiobook?
    ) async throws {
        let fresh = await DownloadedAudioStorage.rescan(entry)
        guard case .belongsTo(let restore)? = statuses(
            for: [fresh], modelContext: modelContext, currentBook: currentBook
        )[fresh.id], let transactionURL = url(of: fresh) else { throw RestoreError.notRestorable }

        let root = DownloadedAudioStorage.audiobooksDirectory
        let destination = try LibraryMutationTransaction.folderURL(for: restore.folderName, rootURL: root)
        let source = transactionURL.appendingPathComponent(restore.backupFolder, isDirectory: true)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destination.path) {
            guard ((try? fileManager.contentsOfDirectory(atPath: destination.path)) ?? []).isEmpty else {
                throw RestoreError.folderInUse
            }
            try fileManager.removeItem(at: destination)
        }
        try fileManager.moveItem(at: source, to: destination)

        let id = restore.bookID
        if let book = try? modelContext.fetch(FetchDescriptor<Audiobook>(predicate: #Predicate { $0.id == id })).first {
            book.isDownloaded = book.hasLocalAudio(root: root)
        }
        let left = (try? fileManager.contentsOfDirectory(atPath: transactionURL.path)) ?? []
        if !left.contains(where: { $0.hasPrefix("backup") }) {
            try? fileManager.removeItem(at: transactionURL)
        }
    }

    /// The entry's URL, checked to sit inside its root.
    static func url(of entry: DownloadedAudioUsage.Entry) -> URL? {
        let parts = entry.name.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 2,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let root = DownloadedAudioStorage.directory(for: entry.root).standardizedFileURL
        let url = root.appendingPathComponent(entry.name).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { return nil }
        return url
    }
}
