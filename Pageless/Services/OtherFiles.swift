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
    /// An Audiobookshelf manifest couldn't be read or decoded, so which staging it names is
    /// unknown: every `ABSDownloads` entry is claimed.
    var allABSEntries = false
    /// A free-book manifest couldn't be read or decoded, or one appeared after the evidence was
    /// gathered, so which folders the jobs name is unknown: every `Audiobooks` leftover folder is
    /// claimed (and `hasFreeBookJobs` is set).
    var freeBookEvidenceIncomplete = false
    /// The player's current book's folder.
    var currentBookFolder: String?
    /// `.transactions/<id>` ids still running in this launch.
    var runningTransactions: Set<String> = []
    /// Trash folders (`OtherFilesRules.trashPrefix…`) whose purge is still running in this launch.
    var runningTrash: Set<String> = []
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

    /// Delete moves each entry into `Audiobooks/<trashPrefix><uuid>/` in one quick step, then
    /// removes that folder off the main actor. A crash in between leaves the folder in the scan as
    /// an Other files entry, so no bytes go missing from the page.
    static let trashPrefix = ".other-files-trash-"

    /// A trash folder only ever holds entries that were already judged deletable.
    static func isTrash(_ entry: DownloadedAudioUsage.Entry) -> Bool {
        entry.root == .audiobooks && entry.isDirectory && entry.name.hasPrefix(trashPrefix)
    }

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
        // Left by a delete that was cut short: its contents were judged deletable already, and the
        // folder itself is new, so the recency backstop would only hide it for a day.
        if isTrash(entry) { return .deletable }
        // No date read means nothing proves the entry is old.
        guard let newest = entry.newestDate, now.timeIntervalSince(newest) >= recencyWindow else { return .inUse }
        return .deletable
    }

    static func isClaimed(_ entry: DownloadedAudioUsage.Entry, claims: OtherFilesClaims) -> Bool {
        switch entry.root {
        case .audiobooks:
            if entry.name == ".transactions" { return true }
            if claims.runningTrash.contains(entry.name) { return true }
            if let id = transactionID(of: entry) { return claims.runningTransactions.contains(id) }
            if claims.freeBookEvidenceIncomplete, entry.isDirectory, !isTrash(entry) { return true }
            return claims.bookFolders.contains(entry.name)
                || claims.freeBookJobFolders.contains(entry.name)
                || claims.currentBookFolder == entry.name
        case .absDownloads:
            return claims.allABSEntries || claims.absEntries.contains(entry.name)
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
        // Audiobookshelf stages its tracks as "0.mp3", "1.mp3": a bare number names nothing.
        if let first = entry.audioFiles.first, let name = readableStoredName(first),
           !name.allSatisfy(\.isNumber) { return name }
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

/// The four scanned roots. Tests point them at a temp folder.
nonisolated struct OtherFilesLocations: Sendable, Equatable {
    var audiobooks: URL
    var absDownloads: URL
    var libriVoxJobs: URL
    var legacyFreeBookJobs: URL

    static var live: OtherFilesLocations {
        OtherFilesLocations(
            audiobooks: DownloadedAudioStorage.audiobooksDirectory,
            absDownloads: DownloadedAudioStorage.absDownloadsDirectory,
            libriVoxJobs: DownloadedAudioStorage.libriVoxJobsDirectory,
            legacyFreeBookJobs: DownloadedAudioStorage.legacyFreeBookJobsDirectory
        )
    }

    func directory(for root: DownloadedAudioUsage.Root) -> URL {
        switch root {
        case .audiobooks: audiobooks
        case .absDownloads: absDownloads
        case .libriVoxJobs: libriVoxJobs
        case .legacyFreeBookJobs: legacyFreeBookJobs
        }
    }
}

/// What the job manifests on disk name, read off the main actor. The LibriVox and older free-book
/// manifests stay raw bytes (their job types live on the main actor), decoded where the claims
/// are built.
nonisolated struct OtherFilesJobFiles: Sendable, Equatable {
    /// Audiobookshelf manifest names (`<bookID>.json`) and the job ids inside them.
    var absEntries: Set<String> = []
    /// An Audiobookshelf manifest that couldn't be read or decoded: its job id is unknown.
    var absUnreadable = false
    /// One element per LibriVox manifest; nil when its bytes couldn't be read. Still a job.
    var libriVoxManifests: [Data?] = []
    var legacyManifests: [Data?] = []
    /// The manifest file names seen, so a later listing can tell a job that started since.
    var libriVoxManifestNames: Set<String> = []
    var legacyManifestNames: Set<String> = []
}

/// What is read off the main actor before a decision, so the decision itself stays quick.
nonisolated struct OtherFilesEvidence: Sendable, Equatable {
    var jobFiles = OtherFilesJobFiles()
    /// Record folders that were looked at and are missing or empty. A folder not in here, or one
    /// that couldn't be read, is never a restore target.
    var emptyFolders: Set<String> = []
    /// Every record folder `emptyFolders` was computed over. A record that arrived later has a
    /// folder nobody looked at, which the decision step checks itself.
    var checkedFolders: Set<String> = []
}

/// File-system reads and moves. Nothing here touches the model, so all of it may run off the main
/// actor, and every read that can fail says so instead of reading as "nothing there".
nonisolated enum OtherFilesFiles {
    enum Occupancy: Equatable {
        case absent
        case emptyDirectory
        /// Files inside, a regular file or link in its place, or a path that can't be listed.
        case occupied
    }

    /// `absent` only when nothing is at the path. Anything unreadable or not a plain directory is
    /// occupied: it must never be treated as empty and removed.
    static func occupancy(of url: URL) -> Occupancy {
        let fileManager = FileManager.default
        if let type = (try? fileManager.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType {
            guard type == .typeDirectory else { return .occupied }
            guard let contents = try? fileManager.contentsOfDirectory(atPath: url.path) else { return .occupied }
            return contents.isEmpty ? .emptyDirectory : .occupied
        }
        // No attributes: nothing there, or something that can't be read.
        return fileManager.fileExists(atPath: url.path) ? .occupied : .absent
    }

    /// True when the folder holds files or can't be shown to be empty.
    static func folderHasFiles(_ folderName: String, root: URL) -> Bool {
        guard let folder = try? LibraryMutationTransaction.folderURL(for: folderName, rootURL: root) else { return true }
        return occupancy(of: folder) == .occupied
    }

    /// A folder's children. A folder that isn't there lists as empty; one that is there and
    /// can't be read throws, so a caller never mistakes it for empty.
    static func listing(of directory: URL) throws -> [URL] {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        return try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    }

    private static func manifestURLs(in root: URL) throws -> [URL] {
        try listing(of: root.appendingPathComponent("Manifests", isDirectory: true))
            .filter { $0.pathExtension == "json" }
    }

    /// The LibriVox and older free-book manifest file names right now, names only. Nil when a
    /// folder can't be listed. Cheap enough for the main actor's decision step.
    static func freeBookManifestNames(_ locations: OtherFilesLocations) -> (libriVox: Set<String>, legacy: Set<String>)? {
        guard let libriVox = try? manifestURLs(in: locations.libriVoxJobs),
              let legacy = try? manifestURLs(in: locations.legacyFreeBookJobs) else { return nil }
        return (Set(libriVox.map(\.lastPathComponent)), Set(legacy.map(\.lastPathComponent)))
    }

    @concurrent
    static func readJobFiles(_ locations: OtherFilesLocations) async throws -> OtherFilesJobFiles {
        var files = OtherFilesJobFiles()
        for manifest in try listing(of: locations.absDownloads) where manifest.pathExtension == "json" {
            files.absEntries.insert(manifest.lastPathComponent)
            if let data = try? Data(contentsOf: manifest),
               let job = try? JSONDecoder().decode(ABSDownloadJob.self, from: data) {
                files.absEntries.insert(job.id.uuidString)
            } else {
                // The job id inside is unknown, so any staging folder might be this job's.
                files.absUnreadable = true
            }
        }
        let libriVox = try manifestURLs(in: locations.libriVoxJobs)
        files.libriVoxManifests = libriVox.map { try? Data(contentsOf: $0) }
        files.libriVoxManifestNames = Set(libriVox.map(\.lastPathComponent))
        let legacy = try manifestURLs(in: locations.legacyFreeBookJobs)
        files.legacyManifests = legacy.map { try? Data(contentsOf: $0) }
        files.legacyManifestNames = Set(legacy.map(\.lastPathComponent))
        return files
    }

    /// The names (of `folderNames`) whose folder exists in the Audiobooks root as nothing or an
    /// empty directory. Per-book listings can be many, so they run off the main actor.
    @concurrent
    static func emptyFolders(_ folderNames: Set<String>, root: URL) async -> Set<String> {
        var empty: Set<String> = []
        for name in folderNames {
            guard let folder = try? LibraryMutationTransaction.folderURL(for: name, rootURL: root) else { continue }
            if occupancy(of: folder) != .occupied { empty.insert(name) }
        }
        return empty
    }

    /// Removes a folder of entries that were already moved out of the library.
    @concurrent
    static func purge(_ folder: URL) async {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A transaction folder can go once it lists and holds no `backup*` folder. A listing that
    /// fails keeps it, since a backup may still be inside.
    static func transactionHoldsNoBackup(_ transaction: URL) -> Bool {
        guard let contents = try? FileManager.default.contentsOfDirectory(atPath: transaction.path) else { return false }
        return !contents.contains { $0.hasPrefix("backup") }
    }
}

@MainActor
enum OtherFilesActions {
    typealias BookFetch = (ModelContext) throws -> [Audiobook]

    /// Every record, archived and cloud-only ones too.
    static let liveFetch: BookFetch = { try $0.fetch(FetchDescriptor<Audiobook>()) }

    enum ActionError: LocalizedError {
        /// The records (or the job manifests) couldn't be read, so nothing proves a folder is a
        /// leftover. Every action stops, and nothing is deletable.
        case unreadable

        var errorDescription: String? {
            "Couldn't check what your library still uses, so nothing was changed. Try again."
        }
    }

    /// Fail closed: a fetch that throws must never read as "no books".
    private static func books(_ modelContext: ModelContext, _ fetch: BookFetch) throws -> [Audiobook] {
        do { return try fetch(modelContext) } catch { throw ActionError.unreadable }
    }

    /// Trash folders from this launch whose purge hasn't finished.
    private(set) static var runningTrash: Set<String> = []

    // MARK: - Evidence and status

    /// The reads that touch the disk, done off the main actor, before the decision.
    static func gather(
        for entries: [DownloadedAudioUsage.Entry],
        modelContext: ModelContext,
        locations: OtherFilesLocations = .live,
        fetchBooks: BookFetch = liveFetch
    ) async throws -> OtherFilesEvidence {
        let folders = Set(try books(modelContext, fetchBooks).map(\.folderName).filter { !$0.isEmpty })
        var evidence = OtherFilesEvidence()
        do { evidence.jobFiles = try await OtherFilesFiles.readJobFiles(locations) } catch { throw ActionError.unreadable }
        if entries.contains(where: { !$0.backupFiles.isEmpty }) {
            evidence.emptyFolders = await OtherFilesFiles.emptyFolders(folders, root: locations.audiobooks)
            evidence.checkedFolders = folders
        }
        return evidence
    }

    /// Every claim, from records read now, the evidence's manifests, the player and running work.
    static func claims(
        books: [Audiobook],
        jobFiles: OtherFilesJobFiles,
        currentBook: Audiobook?,
        freeBookEvidenceStale: Bool = false
    ) -> OtherFilesClaims {
        var claims = OtherFilesClaims()
        claims.bookFolders = Set(books.map(\.folderName).filter { !$0.isEmpty })
        if let currentBook, !currentBook.isDeleted { claims.currentBookFolder = currentBook.folderName }
        claims.runningTransactions = LibraryMutationTransaction.runningIDs
        claims.runningTrash = runningTrash

        claims.absEntries = jobFiles.absEntries
        claims.allABSEntries = jobFiles.absUnreadable
        for job in ABSDownloadManager.shared.jobs.values {
            claims.absEntries.insert(job.id.uuidString)
            claims.absEntries.insert("\(job.bookID.uuidString).json")
        }

        for data in jobFiles.libriVoxManifests {
            guard let data, let job = try? JSONDecoder().decode(LibriVoxDownloadJob.self, from: data) else {
                // A job that can't be read names a folder nobody knows: keep every leftover folder.
                claims.freeBookEvidenceIncomplete = true
                continue
            }
            if let destination = job.destinationFolderName { claims.freeBookJobFolders.insert(destination) }
            if case .existing(let id) = job.target, let book = books.first(where: { $0.id == id }) {
                claims.freeBookJobFolders.insert(book.folderName)
            }
        }
        for data in jobFiles.legacyManifests {
            guard let data, let job = try? JSONDecoder().decode(LegacyFreeBookDownloadJob.self, from: data) else {
                claims.freeBookEvidenceIncomplete = true
                continue
            }
            claims.freeBookJobFolders.insert(job.folderName)
        }
        // A manifest that appeared after the evidence was read names a folder we never saw.
        if freeBookEvidenceStale { claims.freeBookEvidenceIncomplete = true }
        // An unreadable manifest still counts: its job may be mid-write.
        claims.hasFreeBookJobs = !jobFiles.libriVoxManifests.isEmpty || !jobFiles.legacyManifests.isEmpty
            || claims.freeBookEvidenceIncomplete
        return claims
    }

    static func gate() -> OtherFilesGate {
        OtherFilesGate(
            syncOn: IcloudSyncGate.isEnabled(),
            importSucceeded: CloudKitImportStatus.shared.importSucceededThisLaunch,
            accountAvailable: CloudKitImportStatus.shared.isAccountAvailable
        )
    }

    /// Records whose folder was seen missing or empty, the only ones a backup may go back to. A
    /// record whose folder the evidence never looked at (it arrived while the evidence was being
    /// gathered) has its one folder checked here, synchronously: it must not read as occupied just
    /// because nobody looked, or a backup holding its only audio would become deletable.
    static func restoreCandidates(
        books: [Audiobook],
        evidence: OtherFilesEvidence,
        audiobooksRoot: URL
    ) -> (candidates: [OtherFilesRestoreCandidate], occupied: Set<String>) {
        var candidates: [OtherFilesRestoreCandidate] = []
        var occupied: Set<String> = []
        for book in books where !book.folderName.isEmpty {
            let names = Set(book.tracks.map(\.storedFileName).filter { !$0.isEmpty })
            guard !names.isEmpty else { continue }
            let isEmpty = evidence.checkedFolders.contains(book.folderName)
                ? evidence.emptyFolders.contains(book.folderName)
                : !OtherFilesFiles.folderHasFiles(book.folderName, root: audiobooksRoot)
            guard isEmpty else { occupied.insert(book.folderName); continue }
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

    /// The decision, synchronous: no suspension point between reading the records and the caller
    /// acting on the answer. What can change while the evidence is gathered is re-read here: the
    /// player's book (`currentBook` runs now), the free-book manifest names (a job that started
    /// since protects every leftover folder) and the folder of a record that arrived since.
    static func evaluate(
        _ entries: [DownloadedAudioUsage.Entry],
        books: [Audiobook],
        evidence: OtherFilesEvidence,
        currentBook: () -> Audiobook?,
        locations: OtherFilesLocations = .live,
        now: Date = .now
    ) -> [String: OtherFileStatus] {
        let manifests = OtherFilesFiles.freeBookManifestNames(locations)
        let stale = manifests.map {
            !$0.libriVox.isSubset(of: evidence.jobFiles.libriVoxManifestNames)
                || !$0.legacy.isSubset(of: evidence.jobFiles.legacyManifestNames)
        } ?? true
        let claims = claims(
            books: books, jobFiles: evidence.jobFiles, currentBook: currentBook(), freeBookEvidenceStale: stale
        )
        let gate = gate()
        // Only a transaction backup can be restored, so no record's folder needs a look otherwise.
        let restore = entries.contains(where: { !$0.backupFiles.isEmpty })
            ? restoreCandidates(books: books, evidence: evidence, audiobooksRoot: locations.audiobooks)
            : (candidates: [], occupied: [])
        var result: [String: OtherFileStatus] = [:]
        for entry in entries {
            let match = OtherFilesRules.restoreMatch(
                for: entry, candidates: restore.candidates, occupiedFolders: restore.occupied
            )
            result[entry.id] = OtherFilesRules.status(of: entry, claims: claims, gate: gate, restore: match, now: now)
        }
        return result
    }

    /// Classifies entries with claims read now. Throws when the records can't be read.
    static func statuses(
        for entries: [DownloadedAudioUsage.Entry],
        modelContext: ModelContext,
        currentBook: () -> Audiobook?,
        locations: OtherFilesLocations = .live,
        fetchBooks: BookFetch = liveFetch,
        now: Date = .now
    ) async throws -> [String: OtherFileStatus] {
        let evidence = try await gather(for: entries, modelContext: modelContext, locations: locations, fetchBooks: fetchBooks)
        let books = try books(modelContext, fetchBooks)
        return evaluate(entries, books: books, evidence: evidence, currentBook: currentBook, locations: locations, now: now)
    }

    // MARK: - Delete

    /// Moves each URL into a new trash folder beside the books, a rename on the same volume, so it
    /// is quick enough for the main actor. The caller purges the folder afterwards.
    static func moveToTrash(_ urls: [URL], in audiobooks: URL) -> (trash: URL, moved: Int)? {
        guard !urls.isEmpty else { return nil }
        let fileManager = FileManager.default
        let name = "\(OtherFilesRules.trashPrefix)\(UUID().uuidString)"
        let trash = audiobooks.appendingPathComponent(name, isDirectory: true)
        do { try fileManager.createDirectory(at: trash, withIntermediateDirectories: true) } catch { return nil }
        runningTrash.insert(name)
        var moved = 0
        for (index, url) in urls.enumerated() {
            do {
                try fileManager.moveItem(at: url, to: trash.appendingPathComponent("\(index)"))
                moved += 1
            } catch { continue }
        }
        return (trash, moved)
    }

    /// Removes the trash folders in a scan that hold nothing and aren't this launch's own running
    /// purge. A non-empty one stays a row, deletable at once. The scan ran off the main actor, so
    /// a trash another delete just made is already in `runningTrash` by the time this runs.
    static func purgeEmptyTrash(in usage: DownloadedAudioUsage, locations: OtherFilesLocations = .live) async {
        for entry in usage.entries
        where OtherFilesRules.isTrash(entry) && entry.fileCount == 0 && !runningTrash.contains(entry.name) {
            guard let url = url(of: entry, in: locations) else { continue }
            await OtherFilesFiles.purge(url)
        }
    }

    /// Removes a trash folder off the main actor, then stops claiming it.
    static func purgeTrash(_ trash: URL) async {
        await OtherFilesFiles.purge(trash)
        runningTrash.remove(trash.lastPathComponent)
    }

    /// Deletes the entries that are still deletable. Each is walked again off the main actor for
    /// fresh dates and the manifests are read off it; then, in one main-actor step with no
    /// suspension, the records are read, each entry is judged and the deletable ones are renamed
    /// into a trash folder. The bytes are removed afterwards, off the main actor. Throws, deleting
    /// nothing, when the records can't be read. Returns how many entries went.
    @discardableResult
    static func delete(
        _ entries: [DownloadedAudioUsage.Entry],
        modelContext: ModelContext,
        currentBook: () -> Audiobook?,
        locations: OtherFilesLocations = .live,
        fetchBooks: BookFetch = liveFetch,
        now: Date = .now
    ) async throws -> Int {
        var fresh: [DownloadedAudioUsage.Entry] = []
        for entry in entries { fresh.append(await DownloadedAudioStorage.rescan(entry, in: locations)) }
        let evidence = try await gather(for: fresh, modelContext: modelContext, locations: locations, fetchBooks: fetchBooks)

        // From here to the moves there is no `await`.
        let books = try books(modelContext, fetchBooks)
        let statuses = evaluate(
            fresh, books: books, evidence: evidence, currentBook: currentBook, locations: locations, now: now
        )
        let urls = fresh
            .filter { statuses[$0.id] == .deletable }
            .compactMap { url(of: $0, in: locations) }
        guard let result = moveToTrash(urls, in: locations.audiobooks) else { return 0 }
        await purgeTrash(result.trash)
        return result.moved
    }

    // MARK: - Restore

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

    /// Moves `source` to `destination` only when nothing is at the destination or an empty,
    /// listable directory is. A regular file, a link, a folder with files or one that can't be
    /// listed throws `folderInUse` and is left as it was.
    static func placeBackup(from source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        switch OtherFilesFiles.occupancy(of: destination) {
        case .absent: break
        case .emptyDirectory: try fileManager.removeItem(at: destination)
        case .occupied: throw RestoreError.folderInUse
        }
        try fileManager.moveItem(at: source, to: destination)
    }

    /// Moves a backup back to its book's folder (only when that folder is absent or empty), lets
    /// the book's download state follow its files, and drops the transaction once no backup is
    /// left in it.
    static func restore(
        _ entry: DownloadedAudioUsage.Entry,
        modelContext: ModelContext,
        currentBook: () -> Audiobook?,
        locations: OtherFilesLocations = .live,
        fetchBooks: BookFetch = liveFetch
    ) async throws {
        let fresh = await DownloadedAudioStorage.rescan(entry, in: locations)
        let evidence = try await gather(for: [fresh], modelContext: modelContext, locations: locations, fetchBooks: fetchBooks)

        // One main-actor step: the records, the decision, the move and the book's state.
        let books = try books(modelContext, fetchBooks)
        guard case .belongsTo(let restore)? = evaluate(
            [fresh], books: books, evidence: evidence, currentBook: currentBook, locations: locations
        )[fresh.id], let transactionURL = url(of: fresh, in: locations) else { throw RestoreError.notRestorable }

        let root = locations.audiobooks
        let destination = try LibraryMutationTransaction.folderURL(for: restore.folderName, rootURL: root)
        let source = transactionURL.appendingPathComponent(restore.backupFolder, isDirectory: true)
        try placeBackup(from: source, to: destination)
        if let book = books.first(where: { $0.id == restore.bookID }) {
            book.isDownloaded = book.hasLocalAudio(root: root)
        }

        if OtherFilesFiles.transactionHoldsNoBackup(transactionURL),
           let result = moveToTrash([transactionURL], in: root) {
            await purgeTrash(result.trash)
        }
    }

    /// The entry's URL, checked to sit inside its root.
    static func url(of entry: DownloadedAudioUsage.Entry, in locations: OtherFilesLocations = .live) -> URL? {
        let parts = entry.name.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 2,
              parts.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else { return nil }
        let root = locations.directory(for: entry.root).standardizedFileURL
        let url = root.appendingPathComponent(entry.name).standardizedFileURL
        guard url.path.hasPrefix(root.path + "/") else { return nil }
        return url
    }
}
