//
//  LibraryImportService.swift
//  Pageless
//

import AVFoundation
import CryptoKit
import Foundation
import SwiftData
import UIKit

struct PendingImportSelection: Identifiable {
    let id = UUID()
    let sourceURLs: [URL]
    let suggestedTitle: String
    let suggestedAuthor: String
    let coverArtData: Data?
    let tracks: [TrackImportPreview]
    /// Folder-mode files that were unreadable or unplayable and left out. Picked files never skip.
    var skippedFileCount: Int = 0
    /// Display name of the picked folder, only when exactly one folder was picked.
    var folderName: String?

    var totalDuration: Double {
        tracks.reduce(0) { $0 + $1.duration }
    }
}

struct TrackImportPreview: Identifiable {
    let id = UUID()
    let sourceURL: URL
    let title: String
    let originalFileName: String
    let duration: Double
    /// SHA-256 hex digest used to auto-match against an orphan cloud-synced book on re-import.
    /// Computed during `prepareImport`; nil when the file can't be read for fingerprinting.
    let contentFingerprint: String?
}

nonisolated enum LibraryImportError: LocalizedError {
    case noAudioFiles
    case couldNotReadFile(URL)
    case unsupportedFormat(URL)
    case tooManyFiles(limit: Int)
    case couldNotCreateStorage
    case invalidTitle
    case alreadyInLibrary
    case interrupted

    var errorDescription: String? {
        switch self {
        case .noAudioFiles:
            "Choose at least one audio file to create an audiobook."
        case .couldNotReadFile(let url):
            "The file \(url.lastPathComponent) could not be accessed."
        case .unsupportedFormat(let url):
            "Unpaged can't play \(url.lastPathComponent). Its format isn't supported."
        case .tooManyFiles(let limit):
            "That's more than \(limit) audio files. Choose a smaller folder or fewer files."
        case .couldNotCreateStorage:
            "The app could not create local storage for this audiobook."
        case .invalidTitle:
            "Give the audiobook a title before importing it."
        case .alreadyInLibrary:
            "This audiobook is already in your library."
        case .interrupted:
            "Import was interrupted. Tap Save to try again."
        }
    }
}

private struct ExtractedTrackMetadata {
    var title: String?
    var artist: String?
    var author: String?
    var albumArtist: String?
    var albumName: String?
    var artworkData: Data?
}

enum LibraryImportService {
    /// Expands folders, reads each file (downloading it from a File Provider if needed), and gathers
    /// metadata and fingerprints. `progress` reports files finished out of the total, on the main actor.
    /// Folder files that can't be read or played are skipped and counted; a file the user picked
    /// directly fails the whole import.
    static func prepareImport(
        from urls: [URL],
        progress: @MainActor (_ completed: Int, _ total: Int) -> Void = { _, _ in }
    ) async throws -> PendingImportSelection {
        let expansion = try await ImportSelectionExpander.expandOffMain(urls)
        let candidates = expansion.candidates

        var previews: [TrackImportPreview] = []
        var subfolders: [[String]] = []
        var metadatas: [ExtractedTrackMetadata] = []
        var skippedFileCount = 0

        progress(0, candidates.count)
        for (index, candidate) in candidates.enumerated() {
            try Task.checkCancellation()
            let url = candidate.url
            do {
                try await ImportFileAccess.makeReadable(url)
                // Only the first playable file can end up as the sole track in a folder.
                let (duration, metadata) = try await loadDurationAndMetadata(
                    for: url, readAuthorFallbacks: previews.isEmpty
                )
                let embeddedTitle = metadata.title?.trimmingCharacters(in: .whitespacesAndNewlines)
                let trackTitle = (embeddedTitle?.isEmpty == false ? embeddedTitle! : url.deletingPathExtension().lastPathComponent)
                let fingerprint = await fingerprint(url: url, durationSeconds: duration)

                metadatas.append(metadata)
                subfolders.append(candidate.subfolder)
                previews.append(
                    TrackImportPreview(
                        sourceURL: url,
                        title: trackTitle,
                        originalFileName: url.lastPathComponent,
                        duration: duration,
                        contentFingerprint: fingerprint
                    )
                )
            } catch {
                if Task.isCancelled || error is CancellationError { throw CancellationError() }
                guard candidate.fromFolder else { throw error }
                skippedFileCount += 1
            }
            progress(index + 1, candidates.count)
        }

        guard !previews.isEmpty else { throw LibraryImportError.noAudioFiles }

        var titles = ImportSelectionExpander.disambiguatedTitles(previews.map(\.title), subfolders: subfolders)
        if previews.count == 1, isPartLabel(titles[0]) {
            titles = [previews[0].sourceURL.deletingPathExtension().lastPathComponent]
        }
        let tracks = zip(previews, titles).map { preview, title in
            TrackImportPreview(
                sourceURL: preview.sourceURL,
                title: title,
                originalFileName: preview.originalFileName,
                duration: preview.duration,
                contentFingerprint: preview.contentFingerprint
            )
        }

        let audioURLs = tracks.map(\.sourceURL)
        let coverArtData = metadatas.compactMap(\.artworkData).first
        var suggestedAuthor = metadatas
            .compactMap { $0.artist?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty } ?? ""
        // A one-file book often names its author only in these tags. The composer is often the narrator.
        if suggestedAuthor.isEmpty, metadatas.count == 1, let only = metadatas.first {
            suggestedAuthor = only.author ?? only.albumArtist ?? ""
        }
        let suggestedTitle = suggestedTitle(from: metadatas, audioURLs: audioURLs, folderName: expansion.folderName)

        return PendingImportSelection(
            sourceURLs: audioURLs,
            suggestedTitle: suggestedTitle,
            suggestedAuthor: suggestedAuthor,
            coverArtData: coverArtData,
            tracks: tracks,
            skippedFileCount: skippedFileCount,
            folderName: expansion.folderName
        )
    }

    private static func suggestedTitle(
        from metadatas: [ExtractedTrackMetadata],
        audioURLs: [URL],
        folderName: String?
    ) -> String {
        // With one file, a "Chapter 1" tag names a part, not the book.
        let isSingleFile = audioURLs.count == 1
        let albumNames = metadatas
            .compactMap { $0.albumName?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !(isSingleFile && isPartLabel($0)) }
        let uniqueAlbums = Set(albumNames)
        if uniqueAlbums.count == 1, let album = uniqueAlbums.first {
            return album
        }

        if isSingleFile,
           let single = metadatas.first?.title?.trimmingCharacters(in: .whitespacesAndNewlines),
           !single.isEmpty, !isPartLabel(single) {
            return single
        }

        if let folderName, !folderName.isEmpty {
            return folderName
        }

        return titleSuggestion(for: audioURLs)
    }

    /// True when the whole name is a numbered part ("Chapter 1", "Ch. 02", "CD 1"). Deliberately
    /// narrow: a bare number ("1984") or a longer word ("Chapterhouse") can be a book's title.
    private static func isPartLabel(_ name: String) -> Bool {
        name.range(
            of: #"^(chapter|ch\.?|track|part|disc|cd)\s*[0-9]+$"#,
            options: [.regularExpression, .caseInsensitive]
        ) != nil
    }

    typealias BackgroundTaskStarter =
        @MainActor (_ onExpiration: @escaping @MainActor @Sendable () -> Void) -> @MainActor () -> Void

    /// Asks iOS for extra time to finish the copy if the user leaves the app. Returns the call that
    /// ends the task. The expiration handler runs when time is up, so the copy can stop and roll back.
    static func beginUIKitBackgroundTask(
        onExpiration: @escaping @MainActor @Sendable () -> Void
    ) -> @MainActor () -> Void {
        final class Box { var identifier = UIBackgroundTaskIdentifier.invalid }
        let box = Box()
        let end: @MainActor () -> Void = {
            guard box.identifier != .invalid else { return }
            UIApplication.shared.endBackgroundTask(box.identifier)
            box.identifier = .invalid
        }
        box.identifier = UIApplication.shared.beginBackgroundTask(withName: "Unpaged import") {
            onExpiration()
            end()
        }
        return end
    }

    /// Main-actor bookkeeping shared by the copy, the expiration handler and the cancel handler.
    private final class CopyState {
        var didExpire = false
    }

    /// Copies the (edited) track list into a transaction's staging folder off the main actor, then
    /// inserts the book and commits. After the copy there is no `await`: the duplicate re-check,
    /// insert, promote, save and commit run as one main-actor step.
    ///
    /// A failure or cancel during the copy rolls back the transaction only. `modelContext.rollback()`
    /// would also discard unrelated unsaved edits, so it is reserved for failures after the insert.
    @discardableResult
    static func importAudiobook(
        from pending: PendingImportSelection,
        tracks: [TrackImportPreview],
        title: String,
        author: String,
        coverArtData: Data?,
        modelContext: ModelContext,
        mutationEnvironment: LibraryMutationEnvironment = .live(),
        progress: @escaping ImportCopyWorker.Progress = { _, _, _ in },
        backgroundTask: BackgroundTaskStarter = LibraryImportService.beginUIKitBackgroundTask,
        copy: ImportCopyWorker.CopySeam? = nil
    ) async throws -> Audiobook {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            throw LibraryImportError.invalidTitle
        }
        guard !tracks.isEmpty else {
            throw LibraryImportError.noAudioFiles
        }

        if try findActiveDuplicate(forTracks: tracks, modelContext: modelContext) != nil {
            throw LibraryImportError.alreadyInLibrary
        }

        let transaction = try LibraryMutationTransaction(environment: mutationEnvironment)
        let storedFileNames = tracks.enumerated().map { index, track in
            "\(String(format: "%03d", index + 1))-\(sanitizedFileName(from: track.originalFileName))"
        }

        // Copy off the main actor. The transaction object stays here; only values cross over.
        let state = CopyState()
        do {
            let jobs = try zip(tracks, storedFileNames).map { track, storedFileName in
                StagedCopyJob(
                    source: track.sourceURL,
                    destination: try transaction.stagingDestination(named: storedFileName)
                )
            }
            let copyTask = Task { try await ImportCopyWorker.copyAll(jobs, progress: progress, copy: copy) }
            let endBackgroundTask = backgroundTask {
                state.didExpire = true
                copyTask.cancel()
            }
            defer { endBackgroundTask() }
            try await withTaskCancellationHandler {
                try await copyTask.value
            } onCancel: {
                copyTask.cancel()
            }
            try Task.checkCancellation()
        } catch {
            let operationError: Error = state.didExpire ? LibraryImportError.interrupted : error
            do {
                try transaction.rollback()
            } catch {
                throw LibraryMutationError.rollbackFailed(operationError: operationError, rollbackError: error)
            }
            throw operationError
        }

        // From here to the return there is no suspension point.
        do {
            // CloudKit may have synced a matching book while the copy ran.
            if try findActiveDuplicate(forTracks: tracks, modelContext: modelContext) != nil {
                throw LibraryImportError.alreadyInLibrary
            }

            let folderName = UUID().uuidString
            let folderURL = try LibraryMutationTransaction.folderURL(
                for: folderName,
                rootURL: transaction.rootURL
            )
            let audiobook = Audiobook(
                title: trimmedTitle,
                author: author.trimmingCharacters(in: .whitespacesAndNewlines),
                folderName: folderName,
                coverArtData: coverArtData,
                totalDuration: tracks.reduce(0) { $0 + $1.duration }
            )
            AudioDefaults.apply(to: audiobook)

            modelContext.insert(audiobook)
            for (index, track) in tracks.enumerated() {
                let savedTrack = AudioTrack(
                    title: track.title,
                    originalFileName: track.originalFileName,
                    storedFileName: storedFileNames[index],
                    orderIndex: index,
                    duration: track.duration,
                    audiobook: audiobook
                )
                savedTrack.contentFingerprint = track.contentFingerprint
                audiobook.tracks.append(savedTrack)
                modelContext.insert(savedTrack)
            }

            audiobook.totalDuration = audiobook.sortedTracks.reduce(0) { $0 + $1.duration }
            try transaction.promoteStaging(to: folderURL)
            try mutationEnvironment.save(modelContext)
            do {
                try transaction.commit()
            } catch {
                throw LibraryMutationError.modelCommittedButTransactionMarkerFailed(error)
            }
            return audiobook
        } catch {
            if case LibraryMutationError.modelCommittedButTransactionMarkerFailed = error {
                throw error
            }
            if case LibraryImportError.alreadyInLibrary = error {
                // Nothing was inserted yet, so the transaction alone undoes it.
                do {
                    try transaction.rollback()
                } catch {
                    throw LibraryMutationError.rollbackFailed(operationError: LibraryImportError.alreadyInLibrary, rollbackError: error)
                }
                throw error
            }
            try LibraryMutationTransaction.rollbackAndRethrow(
                error,
                modelContext: modelContext,
                transaction: transaction
            )
        }
    }

    /// Exact, order-independent track identity for imported own books. Fingerprint counts are
    /// preserved so repeated chapters cannot collapse into a set match.
    static func hasExactFingerprintMultiset(
        _ pending: PendingImportSelection,
        matching audiobook: Audiobook
    ) -> Bool {
        hasExactFingerprintMultiset(pending.tracks, matching: audiobook)
    }

    static func hasExactFingerprintMultiset(
        _ tracks: [TrackImportPreview],
        matching audiobook: Audiobook
    ) -> Bool {
        guard tracks.count == audiobook.tracks.count else { return false }

        let pendingFingerprints = tracks.compactMap(\.contentFingerprint)
        let existingFingerprints = audiobook.tracks.compactMap(\.contentFingerprint)
        guard pendingFingerprints.count == tracks.count,
              existingFingerprints.count == audiobook.tracks.count else {
            return false
        }

        func counts(_ fingerprints: [String]) -> [String: Int] {
            fingerprints.reduce(into: [:]) { result, fingerprint in
                result[fingerprint, default: 0] += 1
            }
        }

        return counts(pendingFingerprints) == counts(existingFingerprints)
    }

    /// Finds a currently usable own-book row with the same imported audio identity. Free books use
    /// catalog IDs, while cloud-only own-book orphans keep their specialized restoration flow.
    static func findActiveDuplicate(
        for pending: PendingImportSelection,
        modelContext: ModelContext
    ) throws -> Audiobook? {
        try findActiveDuplicate(forTracks: pending.tracks, modelContext: modelContext)
    }

    static func findActiveDuplicate(
        forTracks tracks: [TrackImportPreview],
        modelContext: ModelContext
    ) throws -> Audiobook? {
        let books = try modelContext.fetch(FetchDescriptor<Audiobook>())
        return books.first { audiobook in
            audiobook.isDownloaded
                && !audiobook.isFreeBook
                && hasExactFingerprintMultiset(tracks, matching: audiobook)
        }
    }

    static func deleteAudiobook(
        _ audiobook: Audiobook,
        deleteFiles: Bool,
        modelContext: ModelContext,
        mutationEnvironment: LibraryMutationEnvironment = .live()
    ) throws {
        let transaction = try LibraryMutationTransaction(environment: mutationEnvironment)
        do {
            if deleteFiles {
                let folderURL = try LibraryMutationTransaction.folderURL(
                    for: audiobook.folderName,
                    rootURL: transaction.rootURL
                )
                try transaction.backupExistingFolder(at: folderURL)
            }

            try modelContext.transaction {
                modelContext.delete(audiobook)
                try mutationEnvironment.save(modelContext)
            }
            ContinueListeningSnapshotWriter.shared.refresh(context: modelContext)
            do {
                try transaction.commit()
            } catch {
                throw LibraryMutationError.modelCommittedButTransactionMarkerFailed(error)
            }
        } catch {
            if case LibraryMutationError.modelCommittedButTransactionMarkerFailed = error {
                throw error
            }
            let operationError = error
            do {
                try transaction.rollback()
            } catch {
                throw LibraryMutationError.rollbackFailed(
                    operationError: operationError,
                    rollbackError: error
                )
            }
            throw operationError
        }
    }

    /// Removes the on-disk audio for this device but PRESERVES the synced record (tracks, moments,
    /// progress, recap, EQ) so the book remains in the iCloud Library as a restorable backup.
    /// The book becomes a cloud-only orphan (`isDownloaded = false`); its tracks keep their
    /// `contentFingerprint` so a later re-import can auto-match and restore it.
    static func softDeleteAudiobook(
        _ audiobook: Audiobook,
        deleteFiles: Bool = true,
        modelContext: ModelContext,
        mutationEnvironment: LibraryMutationEnvironment = .live()
    ) throws {
        let downloads = DeviceDownloadState.shared.snapshot([audiobook.id])
        let transaction = try LibraryMutationTransaction(environment: mutationEnvironment)
        do {
            // `deleteFiles: false` when another record shares the folder (`BookRemovalExecutor`).
            if deleteFiles {
                let folderURL = try LibraryMutationTransaction.folderURL(
                    for: audiobook.folderName,
                    rootURL: transaction.rootURL
                )
                try transaction.backupExistingFolder(at: folderURL)
            }
            audiobook.isDownloaded = false
            try mutationEnvironment.save(modelContext)
            ContinueListeningSnapshotWriter.shared.refresh(context: modelContext)
            do {
                try transaction.commit()
            } catch {
                throw LibraryMutationError.modelCommittedButTransactionMarkerFailed(error)
            }
        } catch {
            if case LibraryMutationError.modelCommittedButTransactionMarkerFailed = error {
                throw error
            }
            try LibraryMutationTransaction.rollbackAndRethrow(
                error,
                modelContext: modelContext,
                transaction: transaction,
                downloads: downloads
            )
        }
    }

    /// Soft-removes a FREE book from this device's library while preserving the synced record
    /// (progress, moments, recap, EQ, and the tracks' remote streaming URLs) in the iCloud Library.
    /// Drops any downloaded files, flips `isDownloaded = false`, and marks it archived so it leaves
    /// the main grid but can be re-streamed from the iCloud Library. The free-book analogue of
    /// `softDeleteAudiobook`: free `!isDownloaded` alone is ambiguous (active streaming vs removed),
    /// so the archive flag is what distinguishes a removed book from one the user is still streaming.
    static func archiveFreeBook(
        _ audiobook: Audiobook,
        deleteFiles: Bool = true,
        modelContext: ModelContext,
        mutationEnvironment: LibraryMutationEnvironment = .live()
    ) throws {
        let downloads = DeviceDownloadState.shared.snapshot([audiobook.id])
        let transaction = try LibraryMutationTransaction(environment: mutationEnvironment)
        do {
            // `deleteFiles: false` when another record shares the folder (`BookRemovalExecutor`).
            if deleteFiles {
                let folderURL = try LibraryMutationTransaction.folderURL(
                    for: audiobook.folderName,
                    rootURL: transaction.rootURL
                )
                try transaction.backupExistingFolder(at: folderURL)
            }
            audiobook.isDownloaded = false
            audiobook.isArchived = true
            try mutationEnvironment.save(modelContext)
            ContinueListeningSnapshotWriter.shared.refresh(context: modelContext)
            do {
                try transaction.commit()
            } catch {
                throw LibraryMutationError.modelCommittedButTransactionMarkerFailed(error)
            }
        } catch {
            if case LibraryMutationError.modelCommittedButTransactionMarkerFailed = error {
                throw error
            }
            try LibraryMutationTransaction.rollbackAndRethrow(
                error,
                modelContext: modelContext,
                transaction: transaction,
                downloads: downloads
            )
        }
    }

    static func fileURL(for track: AudioTrack, in audiobook: Audiobook) throws -> URL {
        let root = LibraryMutationTransaction.defaultAudiobooksRoot()
        let folder = try LibraryMutationTransaction.folderURL(for: audiobook.folderName, rootURL: root)
        return try LibraryMutationTransaction.fileURL(
            for: track.storedFileName,
            in: folder,
            rootURL: root
        )
    }

    /// Returns the total on-disk size of an audiobook's storage folder in megabytes, or nil if unavailable.
    static func folderSizeMB(for audiobook: Audiobook) -> Int? {
        guard let appSupport = try? FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: false
        ) else { return nil }

        let folderURL = appSupport
            .appendingPathComponent("Audiobooks", isDirectory: true)
            .appendingPathComponent(audiobook.folderName, isDirectory: true)

        guard FileManager.default.fileExists(atPath: folderURL.path(percentEncoded: false)) else { return nil }

        var totalBytes: Int64 = 0
        let enumerator = FileManager.default.enumerator(
            at: folderURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        )
        while let fileURL = enumerator?.nextObject() as? URL {
            if let size = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalBytes += Int64(size)
            }
        }

        guard totalBytes > 0 else { return nil }
        return Int(totalBytes / (1024 * 1024))
    }

    private static func titleSuggestion(for urls: [URL]) -> String {
        guard let firstURL = urls.first else { return "Imported Audiobook" }

        if urls.count == 1 {
            return firstURL.deletingPathExtension().lastPathComponent
        }

        let parentDirectories = Set(urls.map { $0.deletingLastPathComponent().lastPathComponent })
        if parentDirectories.count == 1, let directoryName = parentDirectories.first, !directoryName.isEmpty {
            return directoryName
        }

        return firstURL.deletingPathExtension().lastPathComponent
    }

    // MARK: - Content fingerprint (iCloud auto-match)

    /// SHA-256 hex digest of (first 1MB || last 1MB || u64LE(fileSize) || u64LE(durationMs)).
    /// Files at most 2MB get hashed in full. Returns nil if the file can't be read.
    /// Off the main thread — called from `prepareImport` and from the orphan-match probe.
    static func fingerprint(url: URL, durationSeconds: Double? = nil) async -> String? {
        return await Task.detached(priority: .utility) { () -> String? in
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
            defer { try? handle.close() }

            let size: UInt64
            do { size = try handle.seekToEnd() } catch { return nil }
            do { try handle.seek(toOffset: 0) } catch { return nil }

            let chunkSize: UInt64 = 1024 * 1024 // 1MB
            var hasher = SHA256()

            if size <= chunkSize * 2 {
                if let data = try? handle.read(upToCount: Int(size)) {
                    hasher.update(data: data)
                }
            } else {
                if let head = try? handle.read(upToCount: Int(chunkSize)) {
                    hasher.update(data: head)
                }
                do { try handle.seek(toOffset: size - chunkSize) } catch { return nil }
                if let tail = try? handle.read(upToCount: Int(chunkSize)) {
                    hasher.update(data: tail)
                }
            }

            var sizeLE = size.littleEndian
            withUnsafeBytes(of: &sizeLE) { hasher.update(bufferPointer: $0) }

            let duration = durationSeconds ?? probeDurationSync(url: url)
            var durationMs = UInt64(max(0, duration * 1000)).littleEndian
            withUnsafeBytes(of: &durationMs) { hasher.update(bufferPointer: $0) }

            return hasher.finalize().compactMap { String(format: "%02x", $0) }.joined()
        }.value
    }

    /// Best-effort blocking duration probe used when a fingerprint is being computed for an existing
    /// file (e.g. backfill) without going back to AVURLAsset's async API.
    private static func probeDurationSync(url: URL) -> Double {
        let asset = AVURLAsset(url: url)
        let cmtime = asset.duration
        let seconds = CMTimeGetSeconds(cmtime)
        return seconds.isFinite ? max(seconds, 0) : 0
    }

    private static func measureDuration(for url: URL) async throws -> Double {
        try await withSecurityScopedAccess(to: url) {
            let asset = AVURLAsset(url: url)
            let duration = try await asset.load(.duration)
            return max(duration.seconds, 0)
        }
    }

    private static func loadDurationAndMetadata(
        for url: URL, readAuthorFallbacks: Bool
    ) async throws -> (Double, ExtractedTrackMetadata) {
        try await withSecurityScopedAccess(to: url) {
            let asset = AVURLAsset(url: url)
            let duration: CMTime
            do {
                let (loadedDuration, isPlayable) = try await asset.load(.duration, .isPlayable)
                guard isPlayable else { throw LibraryImportError.unsupportedFormat(url) }
                duration = loadedDuration
            } catch let error as LibraryImportError {
                throw error
            } catch {
                if Task.isCancelled { throw CancellationError() }
                throw LibraryImportError.unsupportedFormat(url)
            }
            let metadata = await extractMetadata(from: asset, readAuthorFallbacks: readAuthorFallbacks)
            return (max(duration.seconds, 0), metadata)
        }
    }

    private static func extractMetadata(from asset: AVURLAsset, readAuthorFallbacks: Bool) async -> ExtractedTrackMetadata {
        var meta = ExtractedTrackMetadata()
        guard let items = try? await asset.load(.commonMetadata) else { return meta }

        for item in items {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                if let trimmed = await trimmedString(from: item) {
                    meta.title = trimmed
                }
            case .commonKeyArtist:
                if let trimmed = await trimmedString(from: item) {
                    meta.artist = trimmed
                }
            case .commonKeyAuthor where readAuthorFallbacks:
                if let trimmed = await trimmedString(from: item) {
                    meta.author = trimmed
                }
            case .commonKeyAlbumName:
                if let trimmed = await trimmedString(from: item) {
                    meta.albumName = trimmed
                }
            case .commonKeyArtwork:
                if meta.artworkData == nil, let data = try? await item.load(.dataValue) {
                    meta.artworkData = data
                }
            default:
                break
            }
        }

        // The iTunes album artist has no common key.
        if readAuthorFallbacks, meta.artist == nil, meta.author == nil,
           let allItems = try? await asset.load(.metadata),
           let item = AVMetadataItem.metadataItems(from: allItems, filteredByIdentifier: .iTunesMetadataAlbumArtist).first {
            meta.albumArtist = await trimmedString(from: item)
        }

        return meta
    }

    private static func trimmedString(from item: AVMetadataItem) async -> String? {
        guard let value = try? await item.load(.stringValue) else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func storageFolderURL(for folderName: String) throws -> URL {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )

        let libraryURL = applicationSupport.appendingPathComponent("Audiobooks", isDirectory: true)
        try FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: true)

        let audiobookFolderURL = libraryURL.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: audiobookFolderURL, withIntermediateDirectories: true)
        return audiobookFolderURL
    }

    private static func sanitizedFileName(from name: String) -> String {
        let invalidCharacters = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let sanitized = name
            .components(separatedBy: invalidCharacters)
            .joined(separator: "-")
            .replacingOccurrences(of: " ", with: "_")

        return sanitized.isEmpty ? UUID().uuidString : sanitized
    }

    private static func withSecurityScopedAccess<T>(
        to url: URL,
        operation: () throws -> T
    ) throws -> T {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        return try operation()
    }

    private static func withSecurityScopedAccess<T>(
        to url: URL,
        operation: () async throws -> T
    ) async throws -> T {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        return try await operation()
    }
}
