//
//  LibraryViewModelImportLifecycleTests.swift
//  PagelessTests
//
//  How an import flow ends: the restore-match sheet, Cancel, stale dismissals, refusals and the
//  exact start/stop of security-scoped access. E2E drives the happy paths; these pin the endings
//  a screen can't reach reliably (a failed adopt, a dismissal that lands late, a refused handoff).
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

private final class CopyCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    @discardableResult func increment() -> Int { lock.withLock { value += 1; return value } }
}

/// Counts the view model's start/stop calls per URL.
@MainActor
private final class AccessLog {
    private(set) var started: [URL] = []
    private(set) var stopped: [URL] = []
    func attach(to viewModel: LibraryViewModel, grants: Bool = true) {
        viewModel.startAccess = { [self] url in started.append(url); return grants }
        viewModel.stopAccess = { [self] url in stopped.append(url) }
    }
    func stopCount(for url: URL) -> Int { stopped.filter { $0 == url }.count }
}

@MainActor
struct LibraryViewModelImportLifecycleTests {
    private func makeContext() throws -> (ModelContainer, ModelContext) {
        let schema = Schema([Audiobook.self, AudioTrack.self, Moment.self, ReadingSession.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        return (container, ModelContext(container))
    }

    private func makeFolder(named name: String = "Lifecycle Book", files: Int = 2, in root: URL) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        for index in 1...files {
            try TestAudio.writeWAV(to: folder.appendingPathComponent("\(String(format: "%02d", index)).wav"))
        }
        return folder
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<1_000 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    private func waitForPreparation(_ viewModel: LibraryViewModel) async {
        await waitUntil {
            if case .preparing = viewModel.importPhase { return false }
            return true
        }
    }

    /// A folder that fingerprint-matches a cloud-only orphan, so the flow stops at the restore sheet.
    private func startFlowAtRestoreMatch(
        root: URL,
        context: ModelContext,
        viewModel: LibraryViewModel
    ) async throws -> (folder: URL, orphan: Audiobook) {
        let folder = try makeFolder(in: root)
        let probe = try await LibraryImportService.prepareImport(from: [folder])
        let orphan = Audiobook(title: "Cloud Copy", folderName: "orphan-\(UUID().uuidString)", isDownloaded: false)
        context.insert(orphan)
        for (index, track) in probe.tracks.enumerated() {
            let row = AudioTrack(
                title: track.title,
                originalFileName: track.originalFileName,
                storedFileName: "00\(index)-\(track.originalFileName)",
                orderIndex: index,
                duration: track.duration,
                audiobook: orphan
            )
            row.contentFingerprint = track.contentFingerprint
            orphan.tracks.append(row)
            context.insert(row)
        }
        try context.save()
        viewModel.importMutationEnvironment = .live(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        return (folder, orphan)
    }

    // MARK: - Restore-match sheet

    @Test func adoptSuccessEndsTheFlowAndStopsAccessOnce() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        let (folder, _) = try await startFlowAtRestoreMatch(root: root, context: context, viewModel: viewModel)
        #expect(viewModel.restoreMatch != nil)
        #expect(viewModel.importPhase == .reviewing)

        let adopted = viewModel.adoptRestoreMatch(modelContext: context)

        #expect(adopted)
        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.restoreMatch == nil)
        #expect(!viewModel.isShowingAlert)
        #expect(viewModel.sheetNotice == nil)
        #expect(log.stopCount(for: folder) == 1)
    }

    /// Fails when a failed adopt leaves the flow `.reviewing` with the sheet gone: both + buttons stay
    /// disabled and every Open In is refused until relaunch. The sheet stays instead, the failure shows
    /// inside it (a root alert can't present under a sheet), and a later dismissal ends the flow.
    @Test func adoptFailureKeepsTheSheetShowsTheErrorInsideAndDismissalEndsTheFlow() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        let (folder, _) = try await startFlowAtRestoreMatch(root: root, context: context, viewModel: viewModel)
        // The file vanishes between the prompt and the tap on Restore.
        try FileManager.default.removeItem(at: folder.appendingPathComponent("01.wav"))

        let adopted = viewModel.adoptRestoreMatch(modelContext: context)

        #expect(!adopted)
        #expect(viewModel.restoreMatch != nil)
        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.sheetNotice != nil)
        #expect(!viewModel.isShowingAlert)

        viewModel.restoreSheetDismissed(sessionID: viewModel.activeSessionID)
        await waitUntil { viewModel.importPhase == .idle }

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.restoreMatch == nil)
        #expect(viewModel.sheetNotice == nil)
        #expect(log.stopCount(for: folder) == 1)
    }

    /// Fails when swiping the restore sheet away strands the flow in `.reviewing`.
    @Test func swipeDismissingTheRestoreSheetCancelsTheFlow() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        let (folder, _) = try await startFlowAtRestoreMatch(root: root, context: context, viewModel: viewModel)

        viewModel.restoreSheetDismissed(sessionID: viewModel.activeSessionID)
        await waitUntil { viewModel.importPhase == .idle }

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.restoreMatch == nil)
        #expect(log.stopCount(for: folder) == 1)
    }

    /// Guards the other side: "Add as new book" clears the restore sheet and opens the import sheet,
    /// and the restore sheet's own dismissal that follows must not cancel that flow.
    @Test func addAsNewSurvivesTheRestoreSheetClosing() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let (_, _) = try await startFlowAtRestoreMatch(root: root, context: context, viewModel: viewModel)

        viewModel.dismissRestoreMatchAndAddAsNew()
        viewModel.restoreSheetDismissed(sessionID: viewModel.activeSessionID)
        try await Task.sleep(for: .milliseconds(100))

        #expect(viewModel.pendingImport != nil)
        #expect(viewModel.restoreMatch == nil)
        #expect(viewModel.importPhase == .reviewing)
        await viewModel.cancelImport()
    }

    @Test func cancelOnTheRestoreSheetEndsTheFlow() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        let (folder, _) = try await startFlowAtRestoreMatch(root: root, context: context, viewModel: viewModel)

        viewModel.cancelRestoreMatch()

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.restoreMatch == nil)
        #expect(log.stopCount(for: folder) == 1)
    }

    // MARK: - Sessions and cancel

    /// Fails when a dismissal that lands after its flow ended (the sheet's animation outlives a
    /// successful Save) cancels the next flow, an Open In that started in that window.
    @Test func aStaleCancelDoesNotTouchANewerSession() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try makeFolder(named: "First", in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        viewModel.handleImportSelection(.success([first]), modelContext: context)
        await waitForPreparation(viewModel)
        let firstSession = viewModel.activeSessionID
        await viewModel.cancelImport()
        #expect(viewModel.importPhase == .idle)

        let held = Gate()
        viewModel.importPrepareSeam = { _, _ in
            held.set()
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        }
        viewModel.receiveHandoff(ImportHandoff(urls: [first], accessedURLs: [], inboxURLs: []), modelContext: context)
        #expect(viewModel.activeSessionID != firstSession)

        await viewModel.cancelImport(sessionID: firstSession)

        #expect(viewModel.importPhase == .preparing(completed: 0, total: 0))
        await viewModel.cancelImport()
        #expect(viewModel.importPhase == .idle)
    }

    /// Fails when each Cancel tap starts its own cancel: three taps must share one.
    @Test func repeatedCancelTapsShareOneCancellation() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let prepareStarted = Gate()
        viewModel.importPrepareSeam = { _, _ in
            prepareStarted.set()
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        }
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        while !prepareStarted.isSet { await Task.yield() }

        viewModel.cancelPreparation()
        viewModel.cancelPreparation()
        viewModel.cancelPreparation()
        await viewModel.cancelImport()
        await waitUntil { viewModel.importPhase == .idle }

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.cancellationsStarted == 1)
    }

    /// The gap in the preparing phase: cancel while the prepare is running stops it, awaits it and
    /// releases access once.
    @Test func cancelDuringPrepareStopsItAndReleasesAccessOnce() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        let prepareStarted = Gate()
        let sawCancellation = Gate()
        viewModel.importPrepareSeam = { _, _ in
            prepareStarted.set()
            do {
                try await Task.sleep(for: .seconds(60))
            } catch {
                sawCancellation.set()
                throw error
            }
            throw CancellationError()
        }
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        while !prepareStarted.isSet { await Task.yield() }
        #expect(viewModel.importPhase == .preparing(completed: 0, total: 0))

        await viewModel.cancelImport()

        #expect(sawCancellation.isSet)
        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.pendingImport == nil)
        #expect(!viewModel.isShowingAlert)
        #expect(log.started == [folder])
        #expect(log.stopCount(for: folder) == 1)
        await viewModel.cancelImport()
        #expect(log.stopCount(for: folder) == 1)
    }

    // MARK: - Review sheet dismissal

    /// Fails when swiping the review sheet away (the binding's setter) strands the flow in `.reviewing`
    /// with no sheet, or releases access more than once.
    @Test func dismissingTheReviewSheetEndsTheFlowAndStopsAccessOnce() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.pendingImport != nil)

        viewModel.importSheetDismissed(sessionID: viewModel.activeSessionID)
        await waitUntil { viewModel.importPhase == .idle }

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.pendingImport == nil)
        #expect(log.stopCount(for: folder) == 1)
        await viewModel.cancelImport()
        #expect(log.stopCount(for: folder) == 1)
    }

    /// The dismissal that follows a Save or a Cancel finds the flow over: it changes nothing and
    /// does not start another cancel.
    @Test func dismissalAfterTheFlowEndedIsANoOp() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        let endedSession = viewModel.activeSessionID
        await viewModel.cancelImport()
        let cancels = viewModel.cancellationsStarted

        viewModel.importSheetDismissed(sessionID: endedSession)
        viewModel.restoreSheetDismissed(sessionID: endedSession)
        try await Task.sleep(for: .milliseconds(50))

        #expect(viewModel.importPhase == .idle)
        #expect(viewModel.cancellationsStarted == cancels)
        #expect(log.stopCount(for: folder) == 1)
        #expect(!viewModel.isShowingAlert)
    }

    /// Fails when a dismissal that belongs to an ended flow cancels the newer flow that is now
    /// `.reviewing` (an Open In that started while the old sheet was still animating away).
    @Test func dismissalFromAnEndedSessionLeavesANewerReviewingFlowAlone() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try makeFolder(named: "First", in: root)
        let second = try makeFolder(named: "Second", in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        viewModel.handleImportSelection(.success([first]), modelContext: context)
        await waitForPreparation(viewModel)
        let staleSession = viewModel.activeSessionID
        await viewModel.cancelImport()
        viewModel.handleImportSelection(.success([second]), modelContext: context)
        await waitForPreparation(viewModel)
        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.pendingImport != nil)

        viewModel.importSheetDismissed(sessionID: staleSession)
        try await Task.sleep(for: .milliseconds(100))

        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.pendingImport != nil)
        #expect(log.stopCount(for: second) == 0)
        await viewModel.cancelImport()
        #expect(log.stopCount(for: second) == 1)
    }

    /// The same rule for the restore sheet: an old flow's dismissal must not end the newer flow's.
    @Test func restoreDismissalFromAnEndedSessionLeavesANewerFlowAlone() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        let (folder, _) = try await startFlowAtRestoreMatch(root: root, context: context, viewModel: viewModel)
        let staleSession = viewModel.activeSessionID
        await viewModel.cancelImport()
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.restoreMatch != nil)

        viewModel.restoreSheetDismissed(sessionID: staleSession)
        try await Task.sleep(for: .milliseconds(100))

        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.restoreMatch != nil)
        await viewModel.cancelImport()
        #expect(log.stopCount(for: folder) == 2)
    }

    // MARK: - Save from a flow that has ended

    /// Fails when a Save that reaches the view model after Cancel starts a copy on a session whose access
    /// is already released: the book lands after Cancel, or the error path strands the flow in `.reviewing`.
    @Test func saveAfterCancelImportIsANoOpAndStaysIdle() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let copies = CopyCounter()
        viewModel.importMutationEnvironment = .live(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        viewModel.importCopySeam = { job, _ in
            copies.increment()
            try Data("x".utf8).write(to: job.destination)
        }
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        let pending = try #require(viewModel.pendingImport)
        let endedSession = viewModel.activeSessionID
        await viewModel.cancelImport()
        #expect(viewModel.importPhase == .idle)

        try await viewModel.importAudiobook(
            pending, tracks: pending.tracks, title: "Book", author: "", coverArtData: nil,
            sessionID: endedSession, modelContext: context
        )

        #expect(viewModel.importPhase == .idle)
        #expect(copies.count == 0)
        #expect(try context.fetch(FetchDescriptor<Audiobook>()).isEmpty)
    }

    /// Fails when a Save carrying an ended flow's id is accepted by a newer flow that is `.reviewing`:
    /// it would copy the old selection under the new flow's session.
    @Test func saveFromAnEndedSessionIsIgnoredByANewerReviewingFlow() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try makeFolder(named: "First", in: root)
        let second = try makeFolder(named: "Second", in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let copies = CopyCounter()
        viewModel.importMutationEnvironment = .live(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        viewModel.importCopySeam = { job, _ in
            copies.increment()
            try Data("x".utf8).write(to: job.destination)
        }
        viewModel.handleImportSelection(.success([first]), modelContext: context)
        await waitForPreparation(viewModel)
        let stalePending = try #require(viewModel.pendingImport)
        let staleSession = viewModel.activeSessionID
        await viewModel.cancelImport()
        viewModel.handleImportSelection(.success([second]), modelContext: context)
        await waitForPreparation(viewModel)
        #expect(viewModel.importPhase == .reviewing)
        #expect(viewModel.activeSessionID != staleSession)

        try await viewModel.importAudiobook(
            stalePending, tracks: stalePending.tracks, title: "Stale", author: "", coverArtData: nil,
            sessionID: staleSession, modelContext: context
        )

        #expect(viewModel.importPhase == .reviewing)
        #expect(copies.count == 0)
        await viewModel.cancelImport()
    }

    /// Fails when a Save is accepted while a cancel is still finishing the flow: the new copy starts
    /// after the cancel took its snapshot of the running tasks, so Cancel misses it and the book can land.
    @available(iOS 26, *)
    @Test func saveWhileACancelIsInFlightIsIgnored() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let copies = CopyCounter()
        viewModel.importMutationEnvironment = .live(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        viewModel.importCopySeam = { job, _ in
            copies.increment()
            try Data("x".utf8).write(to: job.destination)
        }
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        let pending = try #require(viewModel.pendingImport)
        let sessionID = viewModel.activeSessionID

        // Runs the cancel up to its first wait, before this test suspends. The task that finishes the
        // flow can't run until the Save below has been refused.
        let cancelling = Task.immediate { @MainActor in await viewModel.cancelImport() }
        #expect(viewModel.cancellationsStarted == 1)
        #expect(viewModel.importPhase == .reviewing)

        try await viewModel.importAudiobook(
            pending, tracks: pending.tracks, title: "Book", author: "", coverArtData: nil,
            sessionID: sessionID, modelContext: context
        )
        await cancelling.value

        #expect(copies.count == 0)
        #expect(viewModel.importPhase == .idle)
        #expect(try context.fetch(FetchDescriptor<Audiobook>()).isEmpty)
    }

    // MARK: - Refusals

    /// Fails when the refusal goes to the root alert while an import sheet is up: that alert can't
    /// present under the sheet and shows up stale later. The sheet gets it instead.
    @Test func refusedHandoffWhileASheetIsUpGoesToTheSheet() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let other = try TestAudio.writeWAV(to: root.appendingPathComponent("Other.wav"))
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        #expect(viewModel.pendingImport != nil)

        viewModel.receiveHandoff(ImportHandoff(urls: [other], accessedURLs: [other], inboxURLs: []), modelContext: context)

        #expect(viewModel.sheetNotice?.message == "Finish the current import first.")
        #expect(!viewModel.isShowingAlert)
        #expect(viewModel.pendingImport != nil)
        // The refused handoff's own access is released once; the running flow's is untouched.
        #expect(log.stopCount(for: other) == 1)
        #expect(log.stopCount(for: folder) == 0)

        await viewModel.cancelImport()
        #expect(viewModel.sheetNotice == nil)
        #expect(log.stopCount(for: folder) == 1)
        #expect(log.stopCount(for: other) == 1)
    }

    /// Fails when refusing a repeat delivery of a file the running flow holds deletes that flow's
    /// Inbox copy: the open sheet's Save would then fail to read its own track.
    @Test func refusedRepeatOfAHeldInboxFileKeepsTheRunningFlowsCopy() async throws {
        let documents = try #require(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first)
        let inbox = documents.appendingPathComponent("Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let file = try TestAudio.writeWAV(to: inbox.appendingPathComponent("Held-\(UUID().uuidString).wav"))
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(AppInbox.isAppOwned(file))
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        viewModel.receiveHandoff(ImportHandoff(urls: [file], accessedURLs: [], inboxURLs: [file]), modelContext: context)
        await waitForPreparation(viewModel)
        #expect(viewModel.pendingImport != nil)

        viewModel.receiveHandoff(ImportHandoff(urls: [file], accessedURLs: [file], inboxURLs: [file]), modelContext: context)

        #expect(FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
        #expect(log.stopCount(for: file) == 1)
        await viewModel.cancelImport()
        #expect(!FileManager.default.fileExists(atPath: file.path(percentEncoded: false)))
    }

    /// While the preparing banner is the only UI there is no sheet, so the root alert is right.
    @Test func refusedHandoffWhilePreparingUsesTheRootAlert() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let other = try TestAudio.writeWAV(to: root.appendingPathComponent("Other.wav"))
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let prepareStarted = Gate()
        viewModel.importPrepareSeam = { _, _ in
            prepareStarted.set()
            try await Task.sleep(for: .seconds(60))
            throw CancellationError()
        }
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        while !prepareStarted.isSet { await Task.yield() }

        viewModel.receiveHandoff(ImportHandoff(urls: [other], accessedURLs: [], inboxURLs: []), modelContext: context)

        #expect(viewModel.isShowingAlert)
        #expect(viewModel.alertMessage == "Finish the current import first.")
        #expect(viewModel.sheetNotice == nil)
        await viewModel.cancelImport()
    }

    // MARK: - Access balance

    @Test func pickerFlowStartsEachUrlOnceAndStopsEachOnceAfterCommit() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let file = try TestAudio.writeWAV(to: root.appendingPathComponent("Loose.wav"))
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        viewModel.importMutationEnvironment = .live(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        viewModel.handleImportSelection(.success([folder, file]), modelContext: context)
        await waitForPreparation(viewModel)
        let pending = try #require(viewModel.pendingImport)

        try await viewModel.importAudiobook(
            pending, tracks: pending.tracks, title: "Book", author: "", coverArtData: nil, sessionID: viewModel.activeSessionID, modelContext: context
        )

        #expect(log.started == [folder, file])
        #expect(log.stopCount(for: folder) == 1)
        #expect(log.stopCount(for: file) == 1)
        await viewModel.cancelImport()
        #expect(log.stopped.count == 2)
    }

    @Test func handoffFlowStopsTheRouterGrantedAccessOnceOnCancel() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try TestAudio.writeWAV(to: root.appendingPathComponent("Handed.wav"))
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)

        viewModel.receiveHandoff(ImportHandoff(urls: [file], accessedURLs: [file], inboxURLs: []), modelContext: context)
        await waitForPreparation(viewModel)
        // The router already started access; the view model must not start it a second time.
        #expect(log.started.isEmpty)
        await viewModel.cancelImport()
        await viewModel.cancelImport()

        #expect(log.stopCount(for: file) == 1)
    }

    @Test func cancelMidCopyStopsAccessExactlyOnce() async throws {
        let root = try TestAudio.makeTempDirectory("lifecycle")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = try makeFolder(in: root)
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        let log = AccessLog()
        log.attach(to: viewModel)
        let copying = Gate()
        viewModel.importMutationEnvironment = .live(rootURL: root.appendingPathComponent("Library", isDirectory: true))
        viewModel.importCopySeam = { job, _ in
            try Data("partial".utf8).write(to: job.destination)
            copying.set()
            while true {
                try Task.checkCancellation()
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        viewModel.handleImportSelection(.success([folder]), modelContext: context)
        await waitForPreparation(viewModel)
        let pending = try #require(viewModel.pendingImport)
        let importing = Task { @MainActor in
            try await viewModel.importAudiobook(
                pending, tracks: pending.tracks, title: "Book", author: "", coverArtData: nil, sessionID: viewModel.activeSessionID, modelContext: context
            )
        }
        while !copying.isSet { await Task.yield() }

        await viewModel.cancelImport()
        try await importing.value
        await viewModel.cancelImport()

        #expect(log.stopCount(for: folder) == 1)
        #expect(log.stopped.count == 1)
        #expect(viewModel.importPhase == .idle)
    }

    // MARK: - Inbox protection

    /// Fails when a file an import holds can be swept for being old: its Inbox copy would vanish
    /// under the flow that is still using it.
    @Test func inboxFilesHeldByAFlowSurviveASweepUntilTheFlowEnds() async throws {
        let sandbox = try TestAudio.makeTempDirectory("lifecycle-inbox")
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let tmp = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let held = try TestAudio.writeWAV(to: tmp.appendingPathComponent("andreibaludev.Pageless-Inbox/Held.wav"))
        let (_, context) = try makeContext()
        let viewModel = LibraryViewModel()
        viewModel.receiveHandoff(ImportHandoff(urls: [held], accessedURLs: [], inboxURLs: [held]), modelContext: context)
        await waitForPreparation(viewModel)

        AppInbox.sweep(
            documentsURL: sandbox.appendingPathComponent("Documents", isDirectory: true),
            temporaryURL: tmp,
            now: .now.addingTimeInterval(3_600)
        )
        #expect(FileManager.default.fileExists(atPath: held.path))

        await viewModel.cancelImport()
        #expect(!AppInbox.isProtected(held))
    }
}
