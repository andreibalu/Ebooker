//
//  ImportFileAccessTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// Stands in for `NSFileCoordinator` while a File Provider downloads: blocks until `cancel()`.
private final class BlockingCoordinator: ImportFileCoordinating, @unchecked Sendable {
    private let released = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var entered = false
    private var cancelCalls = 0

    var isBlocking: Bool { lock.withLock { entered } }
    var cancelCount: Int { lock.withLock { cancelCalls } }

    func coordinateRead(at url: URL, accessor: (URL) -> Void) throws {
        lock.withLock { entered = true }
        // The 5 s ceiling only keeps an unfixed build from hanging the suite.
        if released.wait(timeout: .now() + 5) == .timedOut {
            throw CocoaError(.fileReadUnknown)
        }
        throw CocoaError(.userCancelled)
    }

    func cancel() {
        lock.withLock { cancelCalls += 1 }
        released.signal()
    }
}

private struct PassthroughCoordinator: ImportFileCoordinating {
    func coordinateRead(at url: URL, accessor: (URL) -> Void) throws { accessor(url) }
    func cancel() {}
}

private struct FailingCoordinator: ImportFileCoordinating {
    func coordinateRead(at url: URL, accessor: (URL) -> Void) throws { throw CocoaError(.fileReadNoPermission) }
    func cancel() {}
}

struct ImportFileAccessTests {
    /// Fails when cancelling the task leaves the coordinated read blocked: a File Provider download
    /// then holds `cancelImport` (which awaits the prepare task) for as long as the download takes.
    @Test func cancelStopsABlockedCoordinatedReadPromptly() async throws {
        let root = try TestAudio.makeTempDirectory("access")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try TestAudio.writeWAV(to: root.appendingPathComponent("Book.wav"))
        let coordinator = BlockingCoordinator()
        let task = Task { try await ImportFileAccess.makeReadable(file, coordinator: coordinator) }
        while !coordinator.isBlocking { try await Task.sleep(for: .milliseconds(2)) }

        let start = ContinuousClock.now
        task.cancel()
        do {
            try await task.value
            Issue.record("Expected the cancelled read to throw")
        } catch is CancellationError {
            // expected
        } catch {
            Issue.record("Expected CancellationError, got \(error)")
        }

        #expect(ContinuousClock.now - start < .seconds(2))
        #expect(coordinator.cancelCount == 1)
    }

    @Test func readableFileCoordinatesAndReturns() async throws {
        let root = try TestAudio.makeTempDirectory("access")
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try TestAudio.writeWAV(to: root.appendingPathComponent("Book.wav"))

        try await ImportFileAccess.makeReadable(file, coordinator: PassthroughCoordinator())
    }

    @Test func coordinationFailureNamesTheFile() async throws {
        let file = URL(fileURLWithPath: "/tmp/does-not-matter/Chapter 1.mp3")
        do {
            try await ImportFileAccess.makeReadable(file, coordinator: FailingCoordinator())
            Issue.record("Expected a failure")
        } catch LibraryImportError.couldNotReadFile(let url) {
            #expect(url == file)
        }
    }
}
