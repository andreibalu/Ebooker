//
//  ImportSelectionExpander.swift
//  Pageless
//

import Foundation
import UniformTypeIdentifiers

/// One audio file found in the user's selection, with the path facts the importer needs.
nonisolated struct ImportCandidate: Sendable, Equatable {
    /// The readable file. For an iCloud placeholder (`.Name.mp3.icloud`) this is the real `Name.mp3`.
    let url: URL
    /// Path below the picked item's parent, folder names first, file name last. Orders the selection.
    let sortComponents: [String]
    /// Folders between the picked folder and the file. Empty for loose files and files at a folder's root.
    let subfolder: [String]
    /// False for a file the user picked directly. Such a file fails the whole import when unreadable.
    let fromFolder: Bool
}

nonisolated struct ImportExpansion: Sendable, Equatable {
    let candidates: [ImportCandidate]
    /// Display name of the picked folder, only when exactly one folder was picked.
    let folderName: String?
    let folderCount: Int
}

/// Turns the picked files and folders into the ordered list of audio files to import.
///
/// Pure file-system logic with no UI or model state, so it runs off the main actor and tests with a
/// temp directory. It lists hidden entries on purpose: an undownloaded iCloud file only shows up as
/// the hidden placeholder `.Name.mp3.icloud`, which maps back to `Name.mp3`.
nonisolated enum ImportSelectionExpander {
    static let maxAudioFiles = 500
    private static let maxDepth = 24
    private static let cloudPlaceholderSuffix = ".icloud"
    private static let separator = " · "

    @concurrent
    static func expandOffMain(_ urls: [URL]) async throws -> ImportExpansion {
        try expand(urls)
    }

    static func expand(_ urls: [URL], maxFiles: Int = maxAudioFiles) throws -> ImportExpansion {
        var candidates: [ImportCandidate] = []
        var folderNames: [String] = []

        for url in urls {
            try Task.checkCancellation()
            if isDirectory(url) {
                folderNames.append(url.lastPathComponent)
                try collect(
                    directory: url,
                    relative: [url.lastPathComponent],
                    subfolder: [],
                    depth: 0,
                    maxFiles: maxFiles,
                    into: &candidates
                )
            } else {
                candidates.append(
                    ImportCandidate(
                        url: url,
                        sortComponents: [url.lastPathComponent],
                        subfolder: [],
                        fromFolder: false
                    )
                )
                if candidates.count > maxFiles {
                    throw LibraryImportError.tooManyFiles(limit: maxFiles)
                }
            }
        }

        guard !candidates.isEmpty else { throw LibraryImportError.noAudioFiles }

        return ImportExpansion(
            candidates: candidates.sorted(by: isOrderedBefore),
            folderName: folderNames.count == 1 ? folderNames[0] : nil,
            folderCount: folderNames.count
        )
    }

    /// When any two titles match, prefixes each title that sits in a subfolder with that folder
    /// ("Disc 2 · 01"), so the same chapter number on two discs stays readable. No duplicates, no change.
    static func disambiguatedTitles(_ titles: [String], subfolders: [[String]]) -> [String] {
        var seen = Set<String>()
        var hasDuplicate = false
        for title in titles {
            let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !seen.insert(key).inserted {
                hasDuplicate = true
                break
            }
        }
        guard hasDuplicate else { return titles }

        return zip(titles, subfolders).map { title, subfolder in
            subfolder.isEmpty ? title : (subfolder + [title]).joined(separator: separator)
        }
    }

    /// Per-component natural order, so `Disc 2/10.mp3` follows `Disc 2/9.mp3` and `Chapter 2` precedes `Chapter 10`.
    static func isOrderedBefore(_ lhs: ImportCandidate, _ rhs: ImportCandidate) -> Bool {
        for (left, right) in zip(lhs.sortComponents, rhs.sortComponents) {
            switch left.localizedStandardCompare(right) {
            case .orderedAscending: return true
            case .orderedDescending: return false
            case .orderedSame: continue
            }
        }
        if lhs.sortComponents.count != rhs.sortComponents.count {
            return lhs.sortComponents.count < rhs.sortComponents.count
        }
        return lhs.url.path(percentEncoded: false) < rhs.url.path(percentEncoded: false)
    }

    // MARK: - Walking

    private static func collect(
        directory: URL,
        relative: [String],
        subfolder: [String],
        depth: Int,
        maxFiles: Int,
        into candidates: inout [ImportCandidate]
    ) throws {
        guard depth <= maxDepth else { return }
        try Task.checkCancellation()

        let entries: [URL]
        do {
            entries = try FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                options: []
            )
        } catch {
            // A subfolder that can't be listed is skipped. The picked folder itself failing is an error.
            if depth == 0 { throw LibraryImportError.couldNotReadFile(directory) }
            return
        }

        var seen = Set<String>()
        for entry in entries {
            let name = entry.lastPathComponent
            let values = try? entry.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])

            if values?.isDirectory == true {
                if name.hasPrefix(".") || name == "__MACOSX" || values?.isPackage == true { continue }
                try collect(
                    directory: entry,
                    relative: relative + [name],
                    subfolder: subfolder + [name],
                    depth: depth + 1,
                    maxFiles: maxFiles,
                    into: &candidates
                )
                continue
            }

            let realName = realFileName(for: name)
            guard !realName.hasPrefix("."), isAudioFile(named: realName) else { continue }
            guard seen.insert(realName).inserted else { continue }

            candidates.append(
                ImportCandidate(
                    url: realName == name ? entry : directory.appendingPathComponent(realName, isDirectory: false),
                    sortComponents: relative + [realName],
                    subfolder: subfolder,
                    fromFolder: true
                )
            )
            if candidates.count > maxFiles {
                throw LibraryImportError.tooManyFiles(limit: maxFiles)
            }
        }
    }

    /// `.Chapter 3.mp3.icloud` is the placeholder for the undownloaded `Chapter 3.mp3`.
    private static func realFileName(for name: String) -> String {
        guard name.hasPrefix("."), name.hasSuffix(cloudPlaceholderSuffix),
              name.count > cloudPlaceholderSuffix.count + 1 else { return name }
        return String(name.dropFirst().dropLast(cloudPlaceholderSuffix.count))
    }

    private static func isAudioFile(named name: String) -> Bool {
        let fileExtension = (name as NSString).pathExtension
        guard !fileExtension.isEmpty, let type = UTType(filenameExtension: fileExtension) else { return false }
        return type.conforms(to: .audio)
    }

    private static func isDirectory(_ url: URL) -> Bool {
        if let isDirectory = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory {
            return isDirectory
        }
        return url.hasDirectoryPath
    }
}

/// A coordinated read that can be stopped from another thread. The system one wraps
/// `NSFileCoordinator`; tests stand in a blocking fake.
nonisolated protocol ImportFileCoordinating: Sendable {
    /// Blocks until the file is coordinated (a File Provider may download it first), runs `accessor`
    /// with the readable URL, and throws when coordination fails or is cancelled.
    func coordinateRead(at url: URL, accessor: (URL) -> Void) throws
    func cancel()
}

nonisolated final class SystemImportFileCoordinator: ImportFileCoordinating, @unchecked Sendable {
    private let coordinator = NSFileCoordinator(filePresenter: nil)

    func coordinateRead(at url: URL, accessor: (URL) -> Void) throws {
        var coordinationError: NSError?
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError, byAccessor: accessor)
        if let coordinationError { throw coordinationError }
    }

    func cancel() { coordinator.cancel() }
}

/// Cancels a coordinator until its blocking call has returned. One `cancel()` can land before the
/// system call has started, where it is lost, so after the first one it repeats every 50 ms.
private nonisolated final class CancelPump: @unchecked Sendable {
    private let coordinator: any ImportFileCoordinating
    private let lock = NSLock()
    private var started = false
    private var finished = false

    init(_ coordinator: any ImportFileCoordinating) { self.coordinator = coordinator }

    /// Called from the cancellation handler, possibly more than once and possibly after `finish()`.
    func start() {
        let shouldRun = lock.withLock {
            guard !started, !finished else { return false }
            started = true
            return true
        }
        guard shouldRun else { return }
        coordinator.cancel()
        Task.detached { [self] in
            while !isFinished {
                try? await Task.sleep(for: .milliseconds(50))
                if isFinished { return }
                coordinator.cancel()
            }
        }
    }

    /// The coordinated read has returned: nothing is left to cancel.
    func finish() { lock.withLock { finished = true } }

    private var isFinished: Bool { lock.withLock { finished } }
}

/// Makes a picked file readable before it is probed or copied.
nonisolated enum ImportFileAccess {
    /// A coordinated read makes a File Provider (iCloud Drive and others) download the file first,
    /// and fails with the file's name when it can't be read. Blocks, so it runs off the main actor.
    @concurrent
    static func makeReadable(
        _ url: URL,
        coordinator: any ImportFileCoordinating = SystemImportFileCoordinator()
    ) async throws {
        try Task.checkCancellation()
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        var readError: Error?
        var coordinationFailed = false
        // A File Provider download can block the coordinated read for minutes, and the coordinator
        // only stops when told, so cancelling the task cancels it. `NSFileCoordinator.cancel()` does
        // nothing before `coordinate` has begun, so the pump repeats it until the read has returned.
        let pump = CancelPump(coordinator)
        defer { pump.finish() }
        await withTaskCancellationHandler {
            do {
                try Task.checkCancellation()
                try coordinator.coordinateRead(at: url) { readableURL in
                    do {
                        let handle = try FileHandle(forReadingFrom: readableURL)
                        try handle.close()
                    } catch {
                        readError = error
                    }
                }
            } catch {
                coordinationFailed = true
            }
            pump.finish()
        } onCancel: {
            pump.start()
        }
        // A cancelled coordination reports an error; for the caller it is a cancel, not an unreadable file.
        try Task.checkCancellation()
        if coordinationFailed || readError != nil {
            throw LibraryImportError.couldNotReadFile(url)
        }
    }
}
