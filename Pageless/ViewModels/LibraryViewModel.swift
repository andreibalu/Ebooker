//
//  LibraryViewModel.swift
//  Pageless
//

import Foundation
import SwiftData

struct RestoreMatchCandidate: Identifiable {
    let id = UUID()
    let pending: PendingImportSelection
    let orphan: Audiobook
}

@MainActor
@Observable
final class LibraryViewModel {
    // MARK: - Import workflow

    var pendingImport: PendingImportSelection?
    var urlsHoldingSecurityAccess: [URL] = []

    /// Set when `prepareImport` detects an orphan cloud-synced book whose tracks fingerprint-match
    /// the file the user just picked. The ImportAudiobookSheet branches on this and offers
    /// "Restore" vs "Add as new" before committing.
    var restoreMatch: RestoreMatchCandidate?

    // MARK: - Delete / rename / progress

    var deleteCandidate: Audiobook?
    var renameCandidate: Audiobook?
    var renameTitleInput: String = ""
    var renameAuthorInput: String = ""
    var renameSeriesNameInput: String = ""
    var renameSeriesSequenceInput: String = ""
    var resetProgressCandidate: Audiobook?

    // MARK: - Alert state

    var alertTitle = "Something Went Wrong"
    var alertMessage = ""
    var isShowingAlert = false

    // MARK: - Import

    func handleImportSelection(_ result: Result<[URL], Error>, modelContext: ModelContext) {
        switch result {
        case .success(let urls):
            let audioURLs = urls
                .filter { !$0.hasDirectoryPath }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            guard !audioURLs.isEmpty else {
                presentAlert(message: "Choose at least one audio file.")
                return
            }
            let accessed: [URL] = audioURLs.filter { $0.startAccessingSecurityScopedResource() }
            urlsHoldingSecurityAccess = accessed
            Task {
                do {
                    let pending = try await LibraryImportService.prepareImport(from: audioURLs)
                    routePreparedImport(pending, modelContext: modelContext)
                } catch {
                    releaseSecurityScopedAccess()
                    presentAlert(message: error.localizedDescription)
                }
            }
        case .failure(let error):
            presentAlert(message: error.localizedDescription)
        }
    }

    /// Routes a prepared own-book import through active duplicate detection before the specialized
    /// cloud-orphan restore flow.
    func routePreparedImport(_ pending: PendingImportSelection, modelContext: ModelContext) {
        do {
            if try LibraryImportService.findActiveDuplicate(for: pending, modelContext: modelContext) != nil {
                handleAlreadyInLibrary()
            } else if let orphan = OrphanRestoreService.findMatch(for: pending, modelContext: modelContext) {
                restoreMatch = RestoreMatchCandidate(pending: pending, orphan: orphan)
            } else {
                pendingImport = pending
            }
        } catch {
            releaseSecurityScopedAccess()
            presentAlert(message: error.localizedDescription)
        }
    }

    func importAudiobook(_ pending: PendingImportSelection, title: String, author: String, modelContext: ModelContext) throws {
        do {
            let book = try LibraryImportService.importAudiobook(
                from: pending,
                title: title,
                author: author,
                modelContext: modelContext
            )
            CloudAudioStore.shared.bookAdded(book)
            pendingImport = nil
            releaseSecurityScopedAccess()
        } catch LibraryImportError.alreadyInLibrary {
            handleAlreadyInLibrary()
        } catch {
            throw error
        }
    }

    /// User accepted the auto-match: write files into the orphan's folder and adopt its metadata.
    func adoptRestoreMatch(modelContext: ModelContext) {
        guard let candidate = restoreMatch else { return }
        do {
            let book = try OrphanRestoreService.adopt(
                orphan: candidate.orphan,
                pending: candidate.pending,
                modelContext: modelContext
            )
            CloudAudioStore.shared.bookAudioReplaced(book)
            restoreMatch = nil
            releaseSecurityScopedAccess()
        } catch {
            presentAlert(message: error.localizedDescription)
        }
    }

    /// User rejected the match: fall through to the normal new-book import sheet.
    func dismissRestoreMatchAndAddAsNew() {
        guard let candidate = restoreMatch else { return }
        pendingImport = candidate.pending
        restoreMatch = nil
    }

    /// User cancelled both flows; release security scopes.
    func cancelRestoreMatch() {
        restoreMatch = nil
        releaseSecurityScopedAccess()
    }

    func releaseSecurityScopedAccess() {
        for url in urlsHoldingSecurityAccess {
            url.stopAccessingSecurityScopedResource()
        }
        urlsHoldingSecurityAccess = []
    }

    // MARK: - Delete

    func deleteAudiobook(alsoDeleteFiles: Bool, modelContext: ModelContext) {
        guard let deleteCandidate else { return }
        do {
            try LibraryImportService.deleteAudiobook(
                deleteCandidate,
                deleteFiles: alsoDeleteFiles,
                modelContext: modelContext
            )
            self.deleteCandidate = nil
        } catch {
            presentAlert(message: error.localizedDescription)
        }
    }

    /// Sync-on path: removes the audio from this iPhone but keeps the synced record in the
    /// iCloud Library so it can be restored later. Mirrors `deleteAudiobook` but never deletes
    /// the record.
    func softDeleteAudiobook(modelContext: ModelContext) {
        guard let deleteCandidate else { return }
        do {
            try LibraryImportService.softDeleteAudiobook(deleteCandidate, modelContext: modelContext)
            CloudAudioStore.shared.evictLocalCopies(folderName: deleteCandidate.folderName)
            self.deleteCandidate = nil
        } catch {
            presentAlert(message: error.localizedDescription)
        }
    }

    /// Removes the Unpaged row and any local download, without deleting server content.
    /// The book can be added again from Shelves at any time.
    func deleteAudiobookshelfBook(_ audiobook: Audiobook, modelContext: ModelContext) {
        do {
            Task { await ABSDownloadManager.shared.cancel(audiobook.id) }
            try LibraryImportService.deleteAudiobook(audiobook, deleteFiles: true, modelContext: modelContext)
        } catch {
            presentAlert(message: error.localizedDescription)
        }
    }

    func deleteFreeBook(_ audiobook: Audiobook, modelContext: ModelContext) {
        do {
            if IcloudSyncGate.isEnabled() {
                // Sync on: keep the synced record in the iCloud Library (same permanence guarantee
                // as own books) so the user can re-stream it later. Drop local files + archive.
                try LibraryImportService.archiveFreeBook(audiobook, modelContext: modelContext)
            } else {
                // Sync off: no cloud copy to preserve, so hard-delete as before.
                try LibraryImportService.deleteAudiobook(
                    audiobook,
                    deleteFiles: audiobook.isDownloaded,
                    modelContext: modelContext
                )
            }
        } catch {
            presentAlert(message: error.localizedDescription)
        }
    }

    // MARK: - Rename & Progress

    func beginRename(_ audiobook: Audiobook) {
        let current = BookDetailsEdit(snapshotOf: audiobook)
        renameTitleInput = current.title
        renameAuthorInput = current.author
        renameSeriesNameInput = current.seriesName
        renameSeriesSequenceInput = current.seriesSequence
        renameCandidate = audiobook
    }

    /// Writes the four edit fields to the candidate. With a context it also saves, and a failed
    /// save puts all four fields back and shows an alert.
    func commitRename(modelContext: ModelContext? = nil) {
        guard let book = renameCandidate else { return }
        renameCandidate = nil
        let edit = BookDetailsEdit(
            title: renameTitleInput,
            author: renameAuthorInput,
            seriesName: renameSeriesNameInput,
            seriesSequence: renameSeriesSequenceInput
        )
        guard let modelContext else {
            edit.apply(to: book)
            return
        }
        do {
            try edit.applyAndSave(to: book, in: modelContext)
        } catch {
            presentAlert(message: error.localizedDescription)
        }
    }

    static func markFinished(
        _ audiobook: Audiobook,
        player: AudioPlayerManager,
        modelContext: ModelContext
    ) throws {
        // Unload first, as reset does: a book left loaded writes `isFinished = false` back on the
        // next persist (backgrounding, a periodic tick), and a pending load would do the same.
        player.unloadIfCurrent(audiobook)
        let tracks = audiobook.sortedTracks
        let lastTrackIndex = max(tracks.count - 1, 0)
        let lastDuration = tracks.last?.duration ?? 0
        audiobook.clearProgressRecap()
        audiobook.isFinished = true
        audiobook.currentTrackIndex = lastTrackIndex
        audiobook.currentTime = lastDuration
        audiobook.progressTrackIndex = lastTrackIndex
        audiobook.progressTime = lastDuration
        audiobook.progressUpdatedAt = .now
        if audiobook.isAudiobookshelfBook {
            audiobook.absProgressWrittenAt = .now
            if let snapshot = AudiobookshelfLibraryService.progressSnapshot(
                for: audiobook,
                trackIndex: lastTrackIndex,
                timeInTrack: lastDuration,
                isFinished: true
            ) {
                ABSProgressReporter.report(snapshot)
            }
        }
        try modelContext.save()
        ContinueListeningSnapshotWriter.shared.refresh(context: modelContext)
    }

    static func resetProgress(
        _ audiobook: Audiobook,
        player: AudioPlayerManager,
        modelContext: ModelContext
    ) throws {
        player.unloadIfCurrent(audiobook)
        audiobook.clearProgressRecap()
        audiobook.isFinished = false
        audiobook.currentTrackIndex = 0
        audiobook.currentTime = 0
        audiobook.progressTrackIndex = nil
        audiobook.progressTime = nil
        audiobook.progressUpdatedAt = nil
        if audiobook.isAudiobookshelfBook {
            audiobook.absProgressWrittenAt = .now
            if let snapshot = AudiobookshelfLibraryService.progressSnapshot(
                for: audiobook,
                trackIndex: 0,
                timeInTrack: 0,
                isFinished: false
            ) {
                ABSProgressReporter.report(snapshot)
            }
        }
        try modelContext.save()
        ContinueListeningSnapshotWriter.shared.refresh(context: modelContext)
    }

    // MARK: - Sorting

    /// Sorts `books` by a `LibrarySortOption` raw value (unknown values sort as Recently Played).
    /// `reversed` flips the sort key; every tie breaks by id in the same direction, so reversing
    /// is stable. Remaining Time always puts finished and zero-duration books last.
    func sorted(_ books: [Audiobook], by rawValue: String, reversed: Bool = false) -> [Audiobook] {
        let option = LibrarySortOption(rawValue: rawValue) ?? .recent
        func ordered(_ result: ComparisonResult) -> ComparisonResult {
            guard reversed else { return result }
            switch result {
            case .orderedAscending: return .orderedDescending
            case .orderedDescending: return .orderedAscending
            case .orderedSame: return .orderedSame
            }
        }
        func byID(_ lhs: Audiobook, _ rhs: Audiobook) -> Bool { lhs.id.uuidString < rhs.id.uuidString }
        func compare<T: Comparable>(_ lhs: T, _ rhs: T) -> ComparisonResult {
            lhs < rhs ? .orderedAscending : (lhs > rhs ? .orderedDescending : .orderedSame)
        }
        func title(_ lhs: Audiobook, _ rhs: Audiobook) -> ComparisonResult {
            lhs.title.localizedCaseInsensitiveCompare(rhs.title)
        }

        return books.sorted { lhs, rhs in
            let primary: ComparisonResult
            switch option {
            case .recent:
                // Newest first.
                primary = compare(rhs.lastPlayedAt ?? rhs.createdAt, lhs.lastPlayedAt ?? lhs.createdAt)
            case .title:
                primary = title(lhs, rhs)
            case .author:
                // Author, then series, then book number, then title. A book without an author
                // sorts by its title, as before.
                let left = lhs.author.isEmpty ? lhs.title : lhs.author
                let right = rhs.author.isEmpty ? rhs.title : rhs.author
                var result = left.localizedCaseInsensitiveCompare(right)
                if result == .orderedSame {
                    switch (lhs.seriesName, rhs.seriesName) {
                    case let (a?, b?): result = a.localizedCaseInsensitiveCompare(b)
                    case (.some, .none): result = .orderedAscending
                    case (.none, .some): result = .orderedDescending
                    case (.none, .none): break
                    }
                }
                if result == .orderedSame { result = SeriesSequence.compare(lhs.seriesSequence, rhs.seriesSequence) }
                if result == .orderedSame { result = title(lhs, rhs) }
                primary = result
            case .duration:
                // Longest first.
                primary = compare(rhs.totalDuration, lhs.totalDuration)
            case .dateAdded:
                primary = compare(rhs.createdAt, lhs.createdAt)
            case .remainingTime:
                // Least left first. Finished and zero-duration books come after the rest in either
                // direction, by title.
                let leftLast = lhs.isFinished || lhs.totalDuration <= 0
                let rightLast = rhs.isFinished || rhs.totalDuration <= 0
                if leftLast != rightLast { return rightLast }
                if leftLast {
                    let result = title(lhs, rhs)
                    return result == .orderedSame ? byID(lhs, rhs) : result == .orderedAscending
                }
                primary = compare(lhs.adjustedRemainingDuration, rhs.adjustedRemainingDuration)
            }
            let result = ordered(primary)
            return result == .orderedSame ? byID(lhs, rhs) : result == .orderedAscending
        }
    }

    // MARK: - Helpers

    func presentAlert(title: String = "Something Went Wrong", message: String) {
        alertTitle = title
        alertMessage = message
        isShowingAlert = true
    }

    private func handleAlreadyInLibrary() {
        pendingImport = nil
        restoreMatch = nil
        releaseSecurityScopedAccess()
        presentAlert(
            title: "Already in Library",
            message: LibraryImportError.alreadyInLibrary.localizedDescription
        )
    }
}
