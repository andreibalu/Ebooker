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

enum ImportPhase: Equatable {
    case idle
    /// Expanding folders and reading files. `total` is 0 until the folder walk finishes.
    case preparing(completed: Int, total: Int)
    /// The import sheet or the restore prompt is open and waiting for the user.
    case reviewing
    /// `completedTracks` counts files fully copied; a label for the file in flight is `completedTracks + 1`.
    case copying(fraction: Double, completedTracks: Int, totalTracks: Int)
    /// All files are copied and the book is being saved. Not cancellable.
    case committing
}

/// Everything one import flow holds until it ends: security-scoped access, our own Inbox copies, and
/// the running task. Created when a selection starts, emptied only by `LibraryViewModel.finishSession()`.
private struct ImportSession {
    let id = UUID()
    var accessedURLs: [URL] = []
    var inboxURLs: [URL] = []
    var prepareTask: Task<Void, Never>?
    var copyTask: Task<Void, Error>?
    /// The one cancel in flight. Later cancels of the same session wait on it instead of starting another.
    var cancelTask: Task<Void, Never>?
}

/// A message an import sheet shows from inside itself, because the root alert can't present under a sheet.
struct ImportNotice: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var message: String
}

@MainActor
@Observable
final class LibraryViewModel {
    // MARK: - Import workflow

    var pendingImport: PendingImportSelection?
    private(set) var importPhase: ImportPhase = .idle

    /// Any import step is open or running: the picker, Open In and the folder button are blocked meanwhile.
    var isImportFlowActive: Bool { importPhase != .idle }

    @ObservationIgnored private var session = ImportSession()

    /// Identifies the running flow. A dismissal or cancel that belongs to an earlier flow passes its id
    /// to `cancelImport(sessionID:)` and is ignored once that flow has ended.
    var activeSessionID: UUID { session.id }

    /// A message for whichever import sheet is showing (a refused Open In, a failed restore).
    var sheetNotice: ImportNotice?

    /// How many times a cancel actually did work. Tests read it to prove repeated taps share one.
    @ObservationIgnored private(set) var cancellationsStarted = 0

    /// Security-scoped access seams. Tests count calls; the app keeps the system calls.
    @ObservationIgnored var startAccess: (URL) -> Bool = { $0.startAccessingSecurityScopedResource() }
    @ObservationIgnored var stopAccess: (URL) -> Void = { $0.stopAccessingSecurityScopedResource() }

    /// Replaces `LibraryImportService.prepareImport` in tests, so a prepare can be held open.
    @ObservationIgnored var importPrepareSeam: (([URL], @escaping @MainActor (Int, Int) -> Void) async throws -> PendingImportSelection)?

    /// Where staged imports go, and an optional replacement for the file copy. Tests set these so a
    /// run never writes to the real library or needs a large file; the app keeps the defaults.
    @ObservationIgnored var importMutationEnvironment: LibraryMutationEnvironment = .live()
    @ObservationIgnored var importCopySeam: ImportCopyWorker.CopySeam?

    /// URLs this flow started security-scoped access on. Stopped once, by `releaseSecurityScopedAccess()`.
    var urlsHoldingSecurityAccess: [URL] {
        get { session.accessedURLs }
        set { session.accessedURLs = newValue }
    }

    /// Set when `prepareImport` detects an orphan cloud-synced book whose tracks fingerprint-match
    /// the file the user just picked. The ImportAudiobookSheet branches on this and offers
    /// "Restore" vs "Add as new" before committing.
    var restoreMatch: RestoreMatchCandidate?

    // MARK: - Delete / rename / progress

    var deleteCandidate: Audiobook?
    var resetProgressCandidate: Audiobook?

    // MARK: - Alert state

    var alertTitle = "Something Went Wrong"
    var alertMessage = ""
    var isShowingAlert = false

    // MARK: - Import

    /// The file picker's result: files, folders, or both.
    func handleImportSelection(_ result: Result<[URL], Error>, modelContext: ModelContext) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else {
                presentAlert(message: "Choose at least one audio file.")
                return
            }
            guard importPhase == .idle else {
                presentImportRefusal()
                return
            }
            let accessed = urls.filter(startAccess)
            beginPreparing(urls: urls, accessedURLs: accessed, inboxURLs: urls.filter(AppInbox.isAppOwned), modelContext: modelContext)
        case .failure(let error):
            presentAlert(message: error.localizedDescription)
        }
    }

    /// Files from "Open in Unpaged", the share sheet or AirDrop. The router already started access.
    /// While another import is open the handoff is refused and everything it holds is released.
    func receiveHandoff(_ handoff: ImportHandoff, modelContext: ModelContext) {
        guard importPhase == .idle, !handoff.isEmpty else {
            for url in handoff.accessedURLs {
                stopAccess(url)
            }
            // A repeat delivery of a file the running flow holds must not delete that flow's copy.
            // Its access was started again for this handoff, so the stop above stays balanced.
            AppInbox.delete(handoff.inboxURLs.filter { url in
                !session.inboxURLs.contains { AppInbox.isSameEntry($0, url) }
            })
            if importPhase != .idle {
                presentImportRefusal()
            }
            return
        }
        beginPreparing(
            urls: handoff.urls,
            accessedURLs: handoff.accessedURLs,
            inboxURLs: handoff.inboxURLs + handoff.urls.filter(AppInbox.isAppOwned),
            modelContext: modelContext
        )
    }

    private func beginPreparing(urls: [URL], accessedURLs: [URL], inboxURLs: [URL], modelContext: ModelContext) {
        session = ImportSession(accessedURLs: accessedURLs, inboxURLs: inboxURLs)
        // The launch sweep must not take a file this flow is still using, however old it looks.
        AppInbox.protect(inboxURLs)
        importPhase = .preparing(completed: 0, total: 0)
        session.prepareTask = Task {
            do {
                let progress: @MainActor (Int, Int) -> Void = { [self] completed, total in
                    applyPrepareProgress(completed: completed, total: total)
                }
                let pending: PendingImportSelection
                if let seam = importPrepareSeam {
                    pending = try await seam(urls, progress)
                } else {
                    pending = try await LibraryImportService.prepareImport(from: urls, progress: progress)
                }
                try Task.checkCancellation()
                session.prepareTask = nil
                routePreparedImport(pending, modelContext: modelContext)
            } catch {
                // A cancel is `cancelImport()`'s to finish: it awaits this task, then releases.
                if Task.isCancelled { return }
                session.prepareTask = nil
                finishSession()
                presentAlert(message: error.localizedDescription)
            }
        }
    }

    private func applyPrepareProgress(completed: Int, total: Int) {
        guard case .preparing = importPhase else { return }
        importPhase = .preparing(completed: completed, total: total)
    }

    /// Cancel from the preparing banner.
    func cancelPreparation() {
        guard case .preparing = importPhase else { return }
        let id = session.id
        Task { await cancelImport(sessionID: id) }
    }

    /// Ends the flow from any phase: cancels the running prepare or copy, waits for it to finish
    /// (the copy rolls its transaction back before it returns), then releases access and deletes our
    /// Inbox copies. Safe to call when nothing is running.
    func cancelImport() async {
        await cancelImport(sessionID: session.id)
    }

    /// Cancels the flow `sessionID` names and does nothing once that flow has ended, so a dismissal
    /// that lands late can't cancel the next flow. Repeated calls for one flow share one cancellation.
    func cancelImport(sessionID: UUID) async {
        guard session.id == sessionID else { return }
        if let inFlight = session.cancelTask {
            await inFlight.value
            return
        }
        cancellationsStarted += 1
        let prepareTask = session.prepareTask
        let copyTask = session.copyTask
        let task = Task { @MainActor [self] in
            prepareTask?.cancel()
            copyTask?.cancel()
            await prepareTask?.value
            _ = await copyTask?.result
            if session.id == sessionID { finishSession() }
        }
        session.cancelTask = task
        await task.value
    }

    /// The listener closed the review sheet (a swipe, or the dismissal that follows its Cancel button).
    /// Reading the open sheet here, not a later callback, ties the cancel to the flow the sheet shows.
    /// `sessionID` is the flow the dismissed sheet belonged to; a dismissal for an ended flow does nothing.
    func importSheetDismissed(sessionID: UUID) {
        guard session.id == sessionID, pendingImport != nil else { return }
        pendingImport = nil
        Task { await cancelImport(sessionID: sessionID) }
    }

    /// The listener swiped the restore sheet away. "Add as new book" clears `restoreMatch` itself before
    /// the sheet closes, so this only acts while the sheet is still the open question.
    func restoreSheetDismissed(sessionID: UUID) {
        guard session.id == sessionID, restoreMatch != nil else { return }
        restoreMatch = nil
        Task { await cancelImport(sessionID: sessionID) }
    }

    /// Routes a prepared own-book import through active duplicate detection before the specialized
    /// cloud-orphan restore flow.
    func routePreparedImport(_ pending: PendingImportSelection, modelContext: ModelContext) {
        do {
            if try LibraryImportService.findActiveDuplicate(for: pending, modelContext: modelContext) != nil {
                handleAlreadyInLibrary()
            } else if let orphan = OrphanRestoreService.findMatch(for: pending, modelContext: modelContext) {
                restoreMatch = RestoreMatchCandidate(pending: pending, orphan: orphan)
                importPhase = .reviewing
            } else {
                pendingImport = pending
                importPhase = .reviewing
            }
        } catch {
            finishSession()
            presentAlert(message: error.localizedDescription)
        }
    }

    /// Saves the reviewed (possibly reordered or trimmed) track list. On a duplicate it alerts and ends
    /// the flow. Other errors, including an interrupted copy, leave the sheet open and are thrown.
    /// A cancel through `cancelImport()` returns normally; that call finishes the flow. `sessionID` is the
    /// flow the sheet was created for; a Save for any other flow, or outside `.reviewing`, does nothing.
    func importAudiobook(
        _ pending: PendingImportSelection,
        tracks: [TrackImportPreview],
        title: String,
        author: String,
        coverArtData: Data?,
        sessionID: UUID,
        modelContext: ModelContext
    ) async throws {
        // A Save only starts a copy for the flow the sheet was opened for, while that flow is waiting
        // for it. A Save that arrives after the flow ended, or while a cancel is finishing it, would copy
        // on a session whose access is released and that the cancel's snapshot no longer covers. The sheet
        // sees a normal return, as after its own Cancel, and closes.
        guard session.id == sessionID, importPhase == .reviewing, session.cancelTask == nil else { return }

        importPhase = .copying(fraction: 0, completedTracks: 0, totalTracks: tracks.count)
        let environment = importMutationEnvironment
        let copySeam = importCopySeam
        let reportProgress: ImportCopyWorker.Progress = { [weak self] fraction, completed, total in
            let viewModel = self
            Task { @MainActor in
                viewModel?.applyCopyProgress(fraction: fraction, completedTracks: completed, totalTracks: total)
            }
        }
        let task = Task {
            let book = try await LibraryImportService.importAudiobook(
                from: pending,
                tracks: tracks,
                title: title,
                author: author,
                coverArtData: coverArtData,
                modelContext: modelContext,
                mutationEnvironment: environment,
                progress: reportProgress,
                copy: copySeam
            )
            CloudAudioStore.shared.bookAdded(book)
        }
        session.copyTask = task
        let sessionID = session.id

        do {
            try await task.value
            guard session.id == sessionID else { return }
            session.copyTask = nil
            finishSession()
        } catch LibraryImportError.alreadyInLibrary {
            guard session.id == sessionID else { return }
            session.copyTask = nil
            handleAlreadyInLibrary()
        } catch is CancellationError {
            // `cancelImport()` cancelled the copy and finishes the flow after this task has ended.
            if session.id == sessionID { session.copyTask = nil }
        } catch {
            if session.id == sessionID {
                session.copyTask = nil
                importPhase = .reviewing
            }
            throw error
        }
    }

    private func applyCopyProgress(fraction: Double, completedTracks: Int, totalTracks: Int) {
        guard case .copying = importPhase else { return }
        if completedTracks >= totalTracks, totalTracks > 0 {
            importPhase = .committing
        } else {
            importPhase = .copying(fraction: fraction, completedTracks: completedTracks, totalTracks: totalTracks)
        }
    }

    /// User accepted the auto-match: write files into the orphan's folder and adopt its metadata.
    @discardableResult
    func adoptRestoreMatch(modelContext: ModelContext) -> Bool {
        guard let candidate = restoreMatch else { return false }
        do {
            let book = try OrphanRestoreService.adopt(
                orphan: candidate.orphan,
                pending: candidate.pending,
                modelContext: modelContext,
                mutationEnvironment: importMutationEnvironment
            )
            CloudAudioStore.shared.bookAudioReplaced(book)
            finishSession()
            return true
        } catch {
            // The sheet stays up (the listener can retry or cancel), so the message shows inside it.
            sheetNotice = ImportNotice(title: "Could Not Restore", message: error.localizedDescription)
            return false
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
        finishSession()
    }

    /// Stops the held security-scoped access once and deletes our own Inbox copies. Called only
    /// from `finishSession()`, after any running task has ended.
    func releaseSecurityScopedAccess() {
        for url in session.accessedURLs {
            stopAccess(url)
        }
        session.accessedURLs = []
        AppInbox.delete(session.inboxURLs)
        session.inboxURLs = []
    }

    /// The one place a flow ends: release, clear the session and the sheet state, go idle.
    /// Callers have already cancelled and awaited any task of the flow.
    private func finishSession() {
        releaseSecurityScopedAccess()
        session = ImportSession()
        pendingImport = nil
        restoreMatch = nil
        sheetNotice = nil
        importPhase = .idle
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

    // MARK: - Progress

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

    /// A second import was asked for while one is open. With a sheet up the root alert can't present
    /// (and would pop up stale later), so the sheet shows it; otherwise (the preparing banner) it is the root alert.
    private func presentImportRefusal() {
        let title = "Import in Progress"
        let message = "Finish the current import first."
        if pendingImport != nil || restoreMatch != nil {
            sheetNotice = ImportNotice(title: title, message: message)
        } else {
            presentAlert(title: title, message: message)
        }
    }

    private func handleAlreadyInLibrary() {
        finishSession()
        presentAlert(
            title: "Already in Library",
            message: LibraryImportError.alreadyInLibrary.localizedDescription
        )
    }
}
