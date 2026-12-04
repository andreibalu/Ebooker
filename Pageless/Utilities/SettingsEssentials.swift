//
//  SettingsEssentials.swift
//  Pageless
//
//  Read-only facts the Settings sheet shows: the app version, the voice permissions' status
//  and how much downloaded audio this iPhone holds.
//

import AVFAudio
import Foundation
import Speech

/// "1.4 (37)": `CFBundleShortVersionString (CFBundleVersion)`.
enum AppVersionInfo {
    static func displayString(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }
}

/// The status of a permission as Settings shows it. Reading it never prompts: the onboarding
/// Permissions scene is the app's only up-front request.
enum PermissionDisplayState: Equatable {
    case allowed
    case denied
    case notAsked

    var title: String {
        switch self {
        case .allowed: "Allowed"
        case .denied: "Off"
        case .notAsked: "Not asked"
        }
    }

    static var microphone: PermissionDisplayState {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .allowed
        case .denied: .denied
        default: .notAsked
        }
    }

    static var speechRecognition: PermissionDisplayState {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .allowed
        case .denied, .restricted: .denied
        default: .notAsked
        }
    }
}

/// Downloaded audio on this iPhone: every source's book files live under
/// `Application Support/Audiobooks/<folderName>`, and Audiobookshelf stages tracks in
/// `ABSDownloads/<jobID>/` beside one `<bookID>.json` manifest per job. LibriVox background
/// downloads stage under `DownloadJobs/` (`Staging/<name>`, `Backups/<name>`, `Manifests/`), and
/// older free-book downloads keep their manifests in `LegacyFreeBookDownloadJobs/`. Audio
/// downloaded from iCloud is copied into its book's `Audiobooks` folder, so it counts there; the
/// iCloud Drive container's own copies are iOS's to keep or evict and never count.
nonisolated enum DownloadedAudioStorage {
    static var audiobooksDirectory: URL {
        applicationSupport.appendingPathComponent("Audiobooks", isDirectory: true)
    }

    static var absDownloadsDirectory: URL {
        applicationSupport.appendingPathComponent("ABSDownloads", isDirectory: true)
    }

    static var libriVoxJobsDirectory: URL {
        applicationSupport.appendingPathComponent("DownloadJobs", isDirectory: true)
    }

    static var legacyFreeBookJobsDirectory: URL {
        applicationSupport.appendingPathComponent("LegacyFreeBookDownloadJobs", isDirectory: true)
    }

    /// The scanned roots. The total and the per-book list walk exactly these.
    static var directories: [URL] {
        [audiobooksDirectory, absDownloadsDirectory, libriVoxJobsDirectory, legacyFreeBookJobsDirectory]
    }

    static func directory(for root: DownloadedAudioUsage.Root) -> URL {
        switch root {
        case .audiobooks: audiobooksDirectory
        case .absDownloads: absDownloadsDirectory
        case .libriVoxJobs: libriVoxJobsDirectory
        case .legacyFreeBookJobs: legacyFreeBookJobsDirectory
        }
    }

    private static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    private static let sizeKeys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
    ]

    /// The size keys plus the dates the Other files page needs, read in the same walk.
    private static let walkKeys: [URLResourceKey] = sizeKeys + [.creationDateKey, .contentModificationDateKey]

    static let audioExtensions: Set<String> = [
        "mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "aifc", "caf", "flac", "ogg", "opus", "mp4",
    ]

    /// Walks the folders off the main actor; a large library has thousands of files.
    @concurrent
    static func totalBytes() async -> Int64 {
        totalBytes(in: directories)
    }

    /// Walks one entry again, off the main actor, so a delete decides on fresh dates.
    @concurrent
    static func rescan(
        _ entry: DownloadedAudioUsage.Entry,
        in locations: OtherFilesLocations = .live
    ) async -> DownloadedAudioUsage.Entry {
        let url = locations.directory(for: entry.root).appendingPathComponent(entry.name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return .init(root: entry.root, name: entry.name, bytes: 0)
        }
        return self.entry(root: entry.root, name: entry.name, url: url)
    }

    /// The per-entry scan behind the Downloaded audio list, off the main actor.
    @concurrent
    static func scan() async -> DownloadedAudioUsage {
        scan(
            audiobooks: audiobooksDirectory,
            absDownloads: absDownloadsDirectory,
            libriVoxJobs: libriVoxJobsDirectory,
            legacyFreeBookJobs: legacyFreeBookJobsDirectory
        )
    }

    static func totalBytes(in directories: [URL]) -> Int64 {
        directories.reduce(0) { $0 + walk($1).bytes }
    }

    /// Sizes each entry of every root with the same keys as `totalBytes(in:)`, and reads the
    /// Audiobookshelf manifests to learn which book owns each staging folder. Container folders
    /// (`Audiobooks/.transactions`, `DownloadJobs/Staging` and `DownloadJobs/Backups`) are split
    /// into one entry per child, so each transaction or staged download is its own entry; an
    /// empty container adds its own entry so no byte goes uncounted.
    static func scan(
        audiobooks: URL,
        absDownloads: URL,
        libriVoxJobs: URL? = nil,
        legacyFreeBookJobs: URL? = nil
    ) -> DownloadedAudioUsage {
        var roots: [(DownloadedAudioUsage.Root, URL, Set<String>)] = [
            (.audiobooks, audiobooks, [".transactions"]),
            (.absDownloads, absDownloads, []),
        ]
        if let libriVoxJobs { roots.append((.libriVoxJobs, libriVoxJobs, ["Staging", "Backups"])) }
        if let legacyFreeBookJobs { roots.append((.legacyFreeBookJobs, legacyFreeBookJobs, [])) }

        var entries: [DownloadedAudioUsage.Entry] = []
        for (root, directory, containers) in roots {
            for child in children(of: directory) {
                let name = child.lastPathComponent
                if containers.contains(name), isDirectory(child) {
                    let inner = children(of: child)
                    for grandchild in inner {
                        entries.append(entry(root: root, name: "\(name)/\(grandchild.lastPathComponent)", url: grandchild))
                    }
                    if inner.isEmpty { entries.append(entry(root: root, name: name, url: child)) }
                } else {
                    entries.append(entry(root: root, name: name, url: child))
                }
            }
        }

        var absOwners: [String: UUID] = [:]
        var absFailed: Set<String> = []
        let manifests = (try? FileManager.default.contentsOfDirectory(
            at: absDownloads, includingPropertiesForKeys: nil, options: []
        )) ?? []
        for manifest in manifests where manifest.pathExtension == "json" {
            guard let data = try? Data(contentsOf: manifest),
                  let job = try? JSONDecoder().decode(ABSDownloadJob.self, from: data) else { continue }
            absOwners[manifest.lastPathComponent] = job.bookID
            absOwners[job.id.uuidString] = job.bookID
            // A failed job keeps its manifest and partial files until retried or cancelled;
            // nothing is downloading, so its bytes belong to the book without the label.
            if job.error != nil {
                absFailed.insert(manifest.lastPathComponent)
                absFailed.insert(job.id.uuidString)
            }
        }
        return DownloadedAudioUsage(entries: entries, absOwners: absOwners, absFailed: absFailed)
    }

    private static func children(of directory: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: walkKeys, options: []
        )) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
    }

    private static func entry(root: DownloadedAudioUsage.Root, name: String, url: URL) -> DownloadedAudioUsage.Entry {
        let result = walk(url)
        return .init(
            root: root,
            name: name,
            bytes: result.bytes,
            fileCount: result.fileCount,
            newestDate: result.newestDate,
            audioFiles: result.audioFiles,
            backupFiles: result.backupFiles,
            isDirectory: result.isDirectory
        )
    }

    private struct WalkResult {
        var bytes: Int64 = 0
        var fileCount = 0
        var newestDate: Date?
        /// Paths relative to the walked entry, sorted.
        var audioFiles: [String] = []
        /// Top-level `backup*` folder → the file names directly inside it.
        var backupFiles: [String: Set<String>] = [:]
        var isDirectory = false
        /// Something under the entry couldn't be read, so its dates and sizes are incomplete.
        var hadError = false
    }

    /// Set by the enumerator's error handler, which outlives the call that builds it.
    private final class WalkErrorFlag: @unchecked Sendable {
        var raised = false
    }

    /// One walk over a file or folder: allocated bytes, file count, the newest creation or
    /// modification date of anything in it (the entry itself included), its audio files and,
    /// for a transaction folder, which files each `backup*` folder holds. A subtree that can't be
    /// read leaves `newestDate` nil: nothing proves the entry is old, and nil already reads "In use".
    private static func walk(_ url: URL) -> WalkResult {
        var result = WalkResult()
        let keySet = Set(walkKeys)
        guard let values = try? url.resourceValues(forKeys: keySet) else { return result }
        result.newestDate = newest(values, than: nil)
        if values.isRegularFile == true {
            result.bytes = allocated(values)
            result.fileCount = 1
            if audioExtensions.contains(url.pathExtension.lowercased()) { result.audioFiles = [url.lastPathComponent] }
            return result
        }
        guard values.isDirectory == true else { return result }
        result.isDirectory = true
        let errors = WalkErrorFlag()
        guard let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: walkKeys,
                options: [],
                errorHandler: { _, _ in errors.raised = true; return true }
              ) else { result.newestDate = nil; return result }
        let base = url.standardizedFileURL.pathComponents
        for case let child as URL in enumerator {
            guard let values = try? child.resourceValues(forKeys: keySet) else { errors.raised = true; continue }
            result.newestDate = newest(values, than: result.newestDate)
            guard values.isRegularFile == true else { continue }
            result.bytes += allocated(values)
            result.fileCount += 1
            let relative = Array(child.standardizedFileURL.pathComponents.dropFirst(base.count))
            if audioExtensions.contains(child.pathExtension.lowercased()) {
                result.audioFiles.append(relative.joined(separator: "/"))
            }
            if relative.count == 2, relative[0].hasPrefix("backup") {
                result.backupFiles[relative[0], default: []].insert(relative[1])
            }
        }
        result.audioFiles.sort()
        result.hadError = errors.raised
        if result.hadError { result.newestDate = nil }
        return result
    }

    private static func newest(_ values: URLResourceValues, than current: Date?) -> Date? {
        [current, values.creationDate, values.contentModificationDate].compactMap { $0 }.max()
    }

    private static func allocated(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    static func displayString(bytes: Int64) -> String {
        guard bytes > 0 else { return "None" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// What one scan of the downloaded-audio roots found: each entry's size, and which book owns each
/// Audiobookshelf staging folder and manifest.
nonisolated struct DownloadedAudioUsage: Sendable, Equatable {
    enum Root: String, Sendable, Equatable, Hashable {
        case audiobooks, absDownloads, libriVoxJobs, legacyFreeBookJobs
    }

    struct Entry: Sendable, Equatable {
        let root: Root
        /// The entry's path inside its root: a top-level name, or `<container>/<child>` for an
        /// entry inside `.transactions`, `Staging` or `Backups`.
        let name: String
        let bytes: Int64
        var fileCount: Int = 0
        /// Newest creation or modification date of the entry or anything in it.
        var newestDate: Date? = nil
        /// Audio files, relative to the entry, sorted.
        var audioFiles: [String] = []
        /// A transaction's `backup*` folders → the file names each holds.
        var backupFiles: [String: Set<String>] = [:]
        var isDirectory: Bool = false

        var id: String { "\(root.rawValue)/\(name)" }
    }

    var entries: [Entry]
    /// Top-level `ABSDownloads` entry name (a job id or `<bookID>.json`) → the book downloading.
    var absOwners: [String: UUID]
    /// Top-level `ABSDownloads` entries whose job has failed: still the book's bytes, not in flight.
    var absFailed: Set<String> = []

    var totalBytes: Int64 { entries.reduce(0) { $0 + $1.bytes } }
}

/// The Downloaded audio list: one row per book with files here, largest first, then one row for
/// whatever no book claims. The rows always add up to `totalBytes`.
nonisolated struct DownloadedAudioBreakdown: Sendable, Equatable {
    struct BookRef: Sendable, Equatable {
        let id: UUID
        let folderName: String
        /// Breaks a shared-folder tie in favour of the book the Library shows.
        var isInActiveLibrary: Bool = true
    }

    struct Row: Sendable, Equatable, Identifiable {
        enum Owner: Sendable, Hashable {
            case book(UUID)
            case other
        }

        let owner: Owner
        var bytes: Int64
        /// Part of it is an Audiobookshelf download still in flight.
        var isDownloading: Bool

        var id: Owner { owner }
    }

    let rows: [Row]
    let totalBytes: Int64
    /// The entries behind the Other files row, which the Other files page lists one by one.
    var otherEntries: [DownloadedAudioUsage.Entry] = []

    static let empty = DownloadedAudioBreakdown(rows: [], totalBytes: 0)

    /// `Audiobooks/<folderName>` belongs to the book with that folder name; an `ABSDownloads`
    /// entry belongs to the book its manifest names, marked as downloading. Anything else, or a
    /// book that no longer exists, goes to "Other", and so do transactions and free-book staging.
    /// Empty entries add no row.
    static func attribute(_ usage: DownloadedAudioUsage, books: [BookRef]) -> DownloadedAudioBreakdown {
        var bookByFolder: [String: UUID] = [:]
        // Deterministic when two records share a folder: the visible book first, then by id.
        let ordered = books.sorted { lhs, rhs in
            if lhs.isInActiveLibrary != rhs.isInActiveLibrary { return lhs.isInActiveLibrary }
            return lhs.id.uuidString < rhs.id.uuidString
        }
        for book in ordered where !book.folderName.isEmpty && bookByFolder[book.folderName] == nil {
            bookByFolder[book.folderName] = book.id
        }
        let knownBooks = Set(books.map(\.id))

        var byOwner: [Row.Owner: Row] = [:]
        var otherEntries: [DownloadedAudioUsage.Entry] = []
        for entry in usage.entries where entry.bytes > 0 {
            let owner: Row.Owner
            var downloading = false
            switch entry.root {
            case .audiobooks:
                owner = bookByFolder[entry.name].map(Row.Owner.book) ?? .other
            case .absDownloads:
                if let bookID = usage.absOwners[entry.name], knownBooks.contains(bookID) {
                    owner = .book(bookID)
                    downloading = !usage.absFailed.contains(entry.name)
                } else {
                    owner = .other
                }
            case .libriVoxJobs, .legacyFreeBookJobs:
                // In-flight or leftover free-book staging; the Other files page explains it.
                owner = .other
            }
            if owner == .other { otherEntries.append(entry) }
            var row = byOwner[owner] ?? Row(owner: owner, bytes: 0, isDownloading: false)
            row.bytes += entry.bytes
            row.isDownloading = row.isDownloading || downloading
            byOwner[owner] = row
        }

        let bookRows = byOwner.values
            .filter { $0.owner != .other }
            .sorted { lhs, rhs in
                if lhs.bytes != rhs.bytes { return lhs.bytes > rhs.bytes }
                return lhs.owner.sortKey < rhs.owner.sortKey
            }
        let rows = bookRows + [byOwner[.other]].compactMap { $0 }
        return DownloadedAudioBreakdown(
            rows: rows,
            totalBytes: rows.reduce(0) { $0 + $1.bytes },
            otherEntries: otherEntries
        )
    }
}

private extension DownloadedAudioBreakdown.Row.Owner {
    nonisolated var sortKey: String {
        switch self {
        case .book(let id): id.uuidString
        case .other: ""
        }
    }
}
