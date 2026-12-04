//
//  BookRemovalPlan.swift
//  Pageless
//
//  One place that decides how removing a book reads and what it does, for the Library's context
//  menu and Settings → Downloaded audio (docs/ios/library.md → Removing a book).
//

import Foundation
import SwiftData

/// The confirmation for removing one book: title, message and the buttons, each naming what it
/// does. A pure value, so both the Library alert and the Downloaded audio page read the same rules.
nonisolated struct BookRemovalPlan: Equatable, Sendable {
    enum Context: Equatable, Sendable {
        /// The Library's context menu: keeps its long-standing choices.
        case library
        /// Settings → Downloaded audio: always frees this iPhone's space.
        case storage
    }

    enum Action: Equatable, Sendable {
        /// Cancel any Audiobookshelf job and delete the files; the book keeps streaming.
        case removeAudiobookshelfDownload
        /// Remove the Audiobookshelf book from Unpaged and its files; the server keeps it.
        case removeAudiobookshelfBook
        /// A LibriVox book: archive it (sync on) or delete the record (sync off).
        case removeFreeBook(deleteFiles: Bool)
        /// Own book, sync on: drop this iPhone's audio, keep the record in the iCloud Library.
        case softDelete
        /// Own book, sync off: delete the record, with or without its files.
        case deleteBook(deleteFiles: Bool)

        var deletesFiles: Bool {
            switch self {
            case .removeAudiobookshelfDownload, .removeAudiobookshelfBook, .softDelete: true
            case .removeFreeBook(let deleteFiles), .deleteBook(let deleteFiles): deleteFiles
            }
        }
    }

    struct Choice: Equatable, Sendable, Identifiable {
        let title: String
        let action: Action
        var id: String { title }
    }

    enum Source: Equatable, Sendable { case audiobookshelf, libriVox, own }

    /// What the plan needs to know about the book, read from the model on the main actor.
    struct Subject: Equatable, Sendable {
        var source: Source
        var isDownloaded: Bool
        var isStreamingOnly: Bool
        /// An Audiobookshelf download is running (not failed).
        var isDownloading: Bool = false
        /// Own books with sync on: where the audio stands in iCloud.
        var cloudState: CloudAudioState = .none
        var isCopyingToICloud: Bool = false
        /// Another record names the same folder, so the files stay.
        var sharesFolder: Bool = false
    }

    let title: String
    let message: String
    let choices: [Choice]

    static let sharedFolderNote = "Another book in your library uses the same audio files, so they stay on this iPhone."

    init(subject: Subject, context: Context, syncOn: Bool) {
        var title: String
        var message: String
        var choices: [Choice]
        switch (subject.source, context) {
        case (.audiobookshelf, .library):
            title = "Remove Audiobookshelf Book?"
            choices = []
            if subject.isDownloaded {
                choices.append(Choice(title: "Remove Download", action: .removeAudiobookshelfDownload))
                message = "Remove Download deletes the audio on this iPhone and keeps the book streaming from your server. Remove from Library removes it from Unpaged. Your server keeps the book either way."
            } else {
                message = "Removes this book from Unpaged. It stays on your Audiobookshelf server, and you can add it again from Shelves."
            }
            choices.append(Choice(title: "Remove from Library", action: .removeAudiobookshelfBook))
        case (.audiobookshelf, .storage):
            if subject.isDownloading {
                title = "Cancel Download?"
                message = "Stops the download and deletes what's on this iPhone so far. The book keeps streaming from your server."
                choices = [Choice(title: "Cancel Download", action: .removeAudiobookshelfDownload)]
            } else {
                title = "Remove Download?"
                message = "Deletes the audio on this iPhone. The book keeps streaming from your server, and your server keeps it."
                choices = [Choice(title: "Remove Download", action: .removeAudiobookshelfDownload)]
            }
        case (.libriVox, _):
            // From the Library, sync off only deletes files that count as downloaded; from
            // storage the files always go, or an archived or partial book's bytes stay as Other.
            let deleteFiles = context == .storage || subject.isDownloaded
            let action = Action.removeFreeBook(deleteFiles: deleteFiles)
            if subject.isStreamingOnly && context == .library {
                title = "Remove from Library?"
                message = syncOn
                    ? "Removes this book from your library on this iPhone. Your progress and bookmarks stay in your iCloud Library, and you can stream it again anytime."
                    : "This will remove the book from your library. You can add it again from Shelves."
                choices = [Choice(title: "Remove from Library", action: action)]
            } else {
                title = "Remove Download?"
                message = syncOn
                    ? "Removes the download from this iPhone. Your progress and bookmarks stay in your iCloud Library, and you can stream or re-download it anytime."
                    : "This will remove the downloaded audiobook. You can download it again from Shelves."
                choices = [Choice(title: "Remove Download", action: action)]
            }
        case (.own, _) where syncOn:
            title = "Remove from this iPhone?"
            message = Self.softDeleteMessage(subject)
            choices = [Choice(title: "Remove from this iPhone", action: .softDelete)]
        case (.own, .library):
            title = "Remove Audiobook?"
            message = "Choose whether to remove this audiobook from Unpaged only, or also delete its imported audio files from local storage."
            choices = [
                Choice(title: "Remove from App", action: .deleteBook(deleteFiles: false)),
                Choice(title: "Also Delete Files", action: .deleteBook(deleteFiles: true)),
            ]
        case (.own, .storage):
            // One button on purpose: this page exists to free space, so keeping the files
            // would leave them as Other files.
            title = "Delete Audiobook?"
            message = "Removes this book from Unpaged and deletes its audio from this iPhone. This can't be undone."
            choices = [Choice(title: "Delete Book", action: .deleteBook(deleteFiles: true))]
        }
        if subject.sharesFolder, choices.contains(where: { $0.action.deletesFiles }) {
            message += " " + Self.sharedFolderNote
        }
        self.title = title
        self.message = message
        self.choices = choices
    }

    /// Own book, sync on: whether its audio stays in iCloud decides how it comes back.
    static func softDeleteMessage(_ subject: Subject) -> String {
        // Files not yet copied in exist only here, so removing them now leaves iCloud short.
        if subject.isCopyingToICloud {
            return "Removes the audio from this iPhone. Unpaged is still copying it to iCloud, so iCloud won’t have the whole book. To keep it in iCloud, wait until the copy finishes."
        }
        switch subject.cloudState {
        case .stored:
            return "Removes the audio from this iPhone. The book and its audio stay in iCloud, so you can download it again from iCloud Library."
        case .uploading, .failed:
            return "Removes the audio from this iPhone. The book stays in your iCloud Library, and its audio keeps uploading to iCloud."
        case .quotaExceeded:
            return "Removes the audio from this iPhone. The book stays in your iCloud Library. Its audio finishes uploading once your iCloud storage has room."
        case .none, .partial:
            return "Removes the audio from this iPhone. The book stays in your iCloud Library, and you can restore it anytime."
        }
    }
}

extension BookRemovalPlan {
    /// Reads what the plan needs from the live model.
    @MainActor
    static func make(for book: Audiobook, context: Context, modelContext: ModelContext) -> BookRemovalPlan {
        let syncOn = IcloudSyncGate.isEnabled()
        let source: Source = book.isAudiobookshelfBook ? .audiobookshelf : book.isFreeBook ? .libriVox : .own
        var subject = Subject(
            source: source,
            isDownloaded: book.isDownloaded,
            isStreamingOnly: book.isStreamingOnly
        )
        if source == .audiobookshelf, let job = ABSDownloadManager.shared.jobs[book.id] {
            subject.isDownloading = job.error == nil
        }
        if source == .own, syncOn {
            subject.isCopyingToICloud = CloudAudioStore.shared.isCopyingIn(book)
            subject.cloudState = CloudAudioStore.shared.state(for: book)
        }
        subject.sharesFolder = BookRemovalExecutor.sharesFolder(book, modelContext: modelContext)
        return BookRemovalPlan(subject: subject, context: context, syncOn: syncOn)
    }
}

/// Performs a `BookRemovalPlan.Action`. The one rule it adds: when another record names the same
/// folder, only the record goes and the files stay, because they are that book's audio too.
@MainActor
enum BookRemovalExecutor {
    typealias FolderCount = (ModelContext, FetchDescriptor<Audiobook>) throws -> Int

    /// More than one record names this book's folder (a CloudKit merge or an old duplicate).
    /// Fails closed: a count that can't be read counts as shared, so the files stay.
    static func sharesFolder(
        _ book: Audiobook,
        modelContext: ModelContext,
        count: FolderCount = { try $0.fetchCount($1) }
    ) -> Bool {
        let folderName = book.folderName
        guard !folderName.isEmpty else { return false }
        let descriptor = FetchDescriptor<Audiobook>(predicate: #Predicate { $0.folderName == folderName })
        guard let records = try? count(modelContext, descriptor) else { return true }
        return records > 1
    }

    /// The files may go only when the action deletes them and no other record uses the folder.
    nonisolated static func mayDeleteFiles(action: BookRemovalPlan.Action, sharesFolder: Bool) -> Bool {
        action.deletesFiles && !sharesFolder
    }

    /// Unloads the book from the player first, then removes it. Throws what the library
    /// mutation threw; an Audiobookshelf download reports through `ABSDownloadManager.storageError`.
    static func perform(
        _ action: BookRemovalPlan.Action,
        book: Audiobook,
        player: AudioPlayerManager?,
        modelContext: ModelContext
    ) async throws {
        player?.unloadIfCurrent(book)
        let shared = sharesFolder(book, modelContext: modelContext)
        let deleteFiles = mayDeleteFiles(action: action, sharesFolder: shared)
        switch action {
        case .removeAudiobookshelfDownload:
            await ABSDownloadManager.shared.removeDownload(book, deleteFiles: deleteFiles)
        case .removeAudiobookshelfBook:
            Task { await ABSDownloadManager.shared.cancel(book.id, deleteBookFolder: deleteFiles) }
            try LibraryImportService.deleteAudiobook(book, deleteFiles: deleteFiles, modelContext: modelContext)
        case .removeFreeBook:
            if IcloudSyncGate.isEnabled() {
                // Sync on: keep the synced record in the iCloud Library so it can be streamed again.
                try LibraryImportService.archiveFreeBook(book, deleteFiles: !shared, modelContext: modelContext)
            } else {
                try LibraryImportService.deleteAudiobook(book, deleteFiles: deleteFiles, modelContext: modelContext)
            }
        case .softDelete:
            let folderName = book.folderName
            try LibraryImportService.softDeleteAudiobook(book, deleteFiles: deleteFiles, modelContext: modelContext)
            if deleteFiles { CloudAudioStore.shared.evictLocalCopies(folderName: folderName) }
        case .deleteBook:
            try LibraryImportService.deleteAudiobook(book, deleteFiles: deleteFiles, modelContext: modelContext)
        }
    }
}
