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
/// `ABSDownloads/<jobID>/` beside one `<bookID>.json` manifest per job. Audio downloaded from
/// iCloud is copied into its book's `Audiobooks` folder, so it counts there; the iCloud Drive
/// container's own copies are iOS's to keep or evict and never count.
nonisolated enum DownloadedAudioStorage {
    static var audiobooksDirectory: URL {
        applicationSupport.appendingPathComponent("Audiobooks", isDirectory: true)
    }

    static var absDownloadsDirectory: URL {
        applicationSupport.appendingPathComponent("ABSDownloads", isDirectory: true)
    }

    /// The scanned roots. The total and the per-book list walk exactly these.
    static var directories: [URL] { [audiobooksDirectory, absDownloadsDirectory] }

    private static var applicationSupport: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    }

    private static let sizeKeys: [URLResourceKey] = [
        .isRegularFileKey, .isDirectoryKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey,
    ]

    /// Walks the folders off the main actor; a large library has thousands of files.
    @concurrent
    static func totalBytes() async -> Int64 {
        totalBytes(in: directories)
    }

    /// The per-entry scan behind the Downloaded audio list, off the main actor.
    @concurrent
    static func scan() async -> DownloadedAudioUsage {
        scan(audiobooks: audiobooksDirectory, absDownloads: absDownloadsDirectory)
    }

    static func totalBytes(in directories: [URL]) -> Int64 {
        directories.reduce(0) { $0 + bytes(under: $1) }
    }

    /// Sizes each top-level entry of both roots with the same keys as `totalBytes(in:)`, and reads
    /// the Audiobookshelf manifests to learn which book owns each staging folder.
    static func scan(audiobooks: URL, absDownloads: URL) -> DownloadedAudioUsage {
        var entries: [DownloadedAudioUsage.Entry] = []
        for (root, directory) in [(DownloadedAudioUsage.Root.audiobooks, audiobooks), (.absDownloads, absDownloads)] {
            let children = (try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: sizeKeys, options: []
            )) ?? []
            for child in children {
                entries.append(.init(root: root, name: child.lastPathComponent, bytes: bytes(under: child)))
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

    /// Allocated bytes of a regular file, or of every regular file under a folder.
    private static func bytes(under url: URL) -> Int64 {
        let keySet = Set(sizeKeys)
        guard let values = try? url.resourceValues(forKeys: keySet) else { return 0 }
        if values.isRegularFile == true { return allocated(values) }
        guard values.isDirectory == true,
              let enumerator = FileManager.default.enumerator(
                at: url,
                includingPropertiesForKeys: sizeKeys,
                options: [],
                errorHandler: { _, _ in true }
              ) else { return 0 }
        var total: Int64 = 0
        for case let child as URL in enumerator {
            guard let values = try? child.resourceValues(forKeys: keySet), values.isRegularFile == true else { continue }
            total += allocated(values)
        }
        return total
    }

    private static func allocated(_ values: URLResourceValues) -> Int64 {
        Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    static func displayString(bytes: Int64) -> String {
        guard bytes > 0 else { return "None" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// What one scan of the downloaded-audio roots found: each top-level entry's size, and which book
/// owns each Audiobookshelf staging folder and manifest.
nonisolated struct DownloadedAudioUsage: Sendable, Equatable {
    enum Root: Sendable, Equatable { case audiobooks, absDownloads }

    struct Entry: Sendable, Equatable {
        let root: Root
        let name: String
        let bytes: Int64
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

    static let empty = DownloadedAudioBreakdown(rows: [], totalBytes: 0)

    /// `Audiobooks/<folderName>` belongs to the book with that folder name; an `ABSDownloads`
    /// entry belongs to the book its manifest names, marked as downloading. Anything else, or a
    /// book that no longer exists, goes to "Other". Empty entries add no row.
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
            }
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
        return DownloadedAudioBreakdown(rows: rows, totalBytes: rows.reduce(0) { $0 + $1.bytes })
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
