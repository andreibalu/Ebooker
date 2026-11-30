//
//  LibraryViewModelImportFlowTests.swift
//  PagelessTests
//

import Foundation
import SwiftData
import Testing
@testable import Pageless

private final class Gate: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var isSet: Bool { lock.withLock { flag } }
    func set() { lock.withLock { flag = true } }
}

@MainActor
struct LibraryViewModelImportFlowTests {
    private func makeContext() throws -> (ModelContainer, ModelContext) {
        let schema = Schema([Audiobook.self, AudioTrack.self, Moment.self, ReadingSession.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        return (container, ModelContext(container))
    }

    private func makeFolder(named name: String = "Flow Book", files: Int = 2, in root: URL) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        for index in 1...files {
            try TestAudio.writeWAV(to: folder.appendingPathComponent("Disc 1/\(String(format: "%02d", index)).wav"))
        }
        return folder
    }

    private func waitForPreparation(_ viewModel: LibraryViewModel) async {
        for _ in 0..<2_000 {
            if case .preparing = viewModel.importPhase { try? await Task.sleep(for: .milliseconds(5)) } else { return }
        }
    }

    private func transactionEntries(in root: URL) -> [URL] {
        let transactions = root.appendingPathComponent(".transactions", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(at: transactions, includingPropertiesForKeys: nil)) ?? []
    }

    private func makeInboxFile(_ name: String = "Book.wav") throws -> URL {
        let inbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("flow-\(UUID().uuidString)-Inbox", isDirectory: true)
        return try TestAudio.writeWAV(to: inbox.appendingPathComponent(name))
    }

    // MARK: - Phases

    @Test func pickedFolderMovesFromPreparingToReviewing() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()

        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        #expect(viewModel.importPhase == .preparing(completed: 0, total: 0))
        #expect(viewModel.isImportFlowActive)
        await waitForPreparation(viewModel)

        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.pendingImport?.tracks.count == 2)
        #expect(viewModel.pendingImport?.suggestedTitle == "Flow Book")
        #expect(viewModel.pendingImport?.folderName == "Flow Book")

        await viewModel.cancelImport()
        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.pendingImport == nil)
        #expect(viewModel.urlsHoldingSecurityAccess.isEmpty)
    }

    @Test func secondSelectionWhileBusyIsRefusedWithoutTouchingTheFirst() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try makeFolder(named: "First", in: root)
        let second = try makeFolder(named: "Second", in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        viewModel.handleImportSelection(.success([first]), modelContext: context)
        await waitForPreparation(viewModel)
        let held = viewModel.urlsHoldingSecurityAccess

        viewModel.handleImportSelection(.success([second]), modelContext: context)

        #expect(viewModel.sheetNotice?.title == "Import in Progress")
        #expect(viewModel.pendingImport?.suggestedTitle == "First")
        #expect(viewModel.urlsHoldingSecurityAccess == held)
        await viewModel.cancelImport()
    }

    @Test func emptyFolderSelectionAlertsAndEndsTheFlow() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()

        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.isShowingAlert)
        #expect(viewModel.alertMessage == LibraryImportError.noAudioFiles.localizedDescription)
    }

    // MARK: - Open In handoff

    @Test func handoffWhileIdlePreparesAndCancelDeletesOnlyOurInboxCopies() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let inboxFile = try makeInboxFile()
        defer { try? FileManager.default.removeItem(at: inboxFile.deletingLastPathComponent()) }
        let userFile = try TestAudio.writeWAV(to: root.appendingPathComponent("Mine.wav"))
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()

        viewModel.receiveHandoff(
            ImportHandoff(urls: [inboxFile, userFile], accessedURLs: [], inboxURLs: [inboxFile]),
            modelContext: context
        )
        await waitForPreparation(viewModel)
        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.pendingImport?.tracks.count == 2)
        #expect(FileManager.default.fileExists(atPath: inboxFile.path))

        await viewModel.cancelImport()

        #expect(!FileManager.default.fileExists(atPath: inboxFile.path))
        #expect(FileManager.default.fileExists(atPath: userFile.path))
        #expect(viewModel.importPhase == .idle)
    }

    @Test func handoffWhileBusyIsRefusedAndItsInboxCopiesAreDeleted() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let inboxFile = try makeInboxFile()
        defer { try? FileManager.default.removeItem(at: inboxFile.deletingLastPathComponent()) }
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)

        viewModel.receiveHandoff(
            ImportHandoff(urls: [inboxFile], accessedURLs: [], inboxURLs: [inboxFile]),
            modelContext: context
        )

        #expect(!FileManager.default.fileExists(atPath: inboxFile.path))
        // The sheet is up, so the refusal shows inside it rather than on the root alert.
        #expect(viewModel.sheetNotice?.message == "Finish the current import first.")
        #expect(!viewModel.isShowingAlert)
        #expect(viewModel.pendingImport?.suggestedTitle == "Flow Book")
        #expect(viewModel.importPhase == .reviewing)
        await viewModel.cancelImport()
    }

    @Test func failedPrepareEndsTheFlowAndStillDeletesInboxCopies() async throws {
        let inboxFile = try makeInboxFile("Broken.mp3")
        defer { try? FileManager.default.removeItem(at: inboxFile.deletingLastPathComponent()) }
        try Data("not audio".utf8).write(to: inboxFile)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()

        viewModel.receiveHandoff(
            ImportHandoff(urls: [inboxFile], accessedURLs: [], inboxURLs: [inboxFile]),
            modelContext: context
        )
        await waitForPreparation(viewModel)

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.alertMessage.contains("Broken.mp3"))
        #expect(!FileManager.default.fileExists(atPath: inboxFile.path))
    }

    // MARK: - Copy and cancel

    @Test func importThroughViewModelCommitsAndReturnsToIdle() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        viewModel.importMutationEnvironment = .live(rootURL: library)
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        let pending = try #require(viewModel.pendingImport)

        try await viewModel.importAudiobook(
            pending,
            tracks: Array(pending.tracks.reversed()),
            title: pending.suggestedTitle,
            author: "",
            coverArtData: nil,
            sessionID: viewModel.activeSessionID,
            modelContext: context
        )

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.pendingImport == nil)
        let books = try context.fetch(FetchDescriptor<Audiobook>())
        #expect(books.count == 1)
        #expect(books.first?.sortedTracks.map(\.title) == pending.tracks.reversed().map(\.title))
        #expect(transactionEntries(in: library).isEmpty)
    }

    @Test func copyErrorKeepsTheSheetOpenInReviewingAndRethrows() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        viewModel.importMutationEnvironment = .live(rootURL: library)
        viewModel.importCopySeam = { _, _ in throw CocoaError(.fileWriteOutOfSpace) }
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        let pending = try #require(viewModel.pendingImport)

        do {
            try await viewModel.importAudiobook(
                pending, tracks: pending.tracks, title: "Book", author: "", coverArtData: nil, sessionID: viewModel.activeSessionID, modelContext: context
            )
            Issue.record("Expected the copy error")
        } catch let error as CocoaError {
            #expect(error.code == .fileWriteOutOfSpace)
        }

        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.pendingImport != nil)
        #expect(transactionEntries(in: library).isEmpty)
        await viewModel.cancelImport()
    }

    @Test func cancelImportDuringCopyAwaitsRollbackThenReleasesOnce() async throws {
        let root = try TestAudio.makeTempDirectory("flow")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let inboxFile = try makeInboxFile()
        defer { try? FileManager.default.removeItem(at: inboxFile.deletingLastPathComponent()) }
        let library = root.appendingPathComponent("Library", isDirectory: true)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let copying = Gate()
        viewModel.importMutationEnvironment = .live(rootURL: library)
        viewModel.importCopySeam = { job, _ in
            try Data("partial".utf8).write(to: job.destination)
            copying.set()
            while true {
                try Task.checkCancellation()
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        viewModel.receiveHandoff(
            ImportHandoff(urls: [folder, inboxFile], accessedURLs: [], inboxURLs: [inboxFile]),
            modelContext: context
        )
        await waitForPreparation(viewModel)
        let pending = try #require(viewModel.pendingImport)

        let importing = Task { @MainActor in
            try await viewModel.importAudiobook(
                pending, tracks: pending.tracks, title: "Book", author: "", coverArtData: nil, sessionID: viewModel.activeSessionID, modelContext: context
            )
        }
        while !copying.isSet { await Task.yield() }
        guard case .copying = viewModel.importPhase else {
            Issue.record("Expected the copying phase, got \(viewModel.importPhase)")
            return
        }

        await viewModel.cancelImport()

        // The copy has already rolled back by the time cancelImport returns.
        #expect(transactionEntries(in: library).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: inboxFile.path))
        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.pendingImport == nil)
        #expect(viewModel.urlsHoldingSecurityAccess.isEmpty)
        // The sheet's own call returns normally instead of showing an error.
        try await importing.value
        #expect(try context.fetch(FetchDescriptor<Audiobook>()).isEmpty)
    }

    @Test func cancelImportWhenIdleDoesNothing() async {
        let viewModel = LibraryViewModel()

        await viewModel.cancelImport()

        #expect(viewModel.importPhase == .idle)
        #expect(!viewModel.isShowingAlert)
    }
}
