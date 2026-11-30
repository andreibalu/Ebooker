//
//  ImportCopyAndCommitTests.swift
//  PagelessTests
//

import Foundation
import SwiftData
import Testing
@testable import Pageless

/// Thread-safe box for values a `@Sendable` copy seam records from a background thread.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
    func mutate(_ change: (inout Value) -> Void) { lock.withLock { change(&stored) } }
}

@MainActor
struct ImportCopyAndCommitTests {
    private struct SeamError: Error {}

    private final class BackgroundProbe {
        var begun = 0
        var ended = 0
        var expire: (@MainActor @Sendable () -> Void)?

        var starter: LibraryImportService.BackgroundTaskStarter {
            { [self] onExpiration in
                begun += 1
                expire = onExpiration
                return { [self] in ended += 1 }
            }
        }
    }

    private func makeRoot() throws -> URL { try TestAudio.makeTempDirectory("import-commit") }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Audiobook.self, AudioTrack.self, Moment.self, ReadingSession.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func makeTracks(in root: URL, names: [String], seconds: Double = 0.2) throws -> [TrackImportPreview] {
        try names.enumerated().map { index, name in
            let url = try TestAudio.writeWAV(to: root.appendingPathComponent("src/\(name)"), seconds: seconds)
            return TrackImportPreview(
                sourceURL: url,
                title: "Track \(name)",
                originalFileName: name,
                duration: seconds,
                contentFingerprint: "fp-\(name)-\(index)"
            )
        }
    }

    private func makePending(_ tracks: [TrackImportPreview]) -> PendingImportSelection {
        PendingImportSelection(
            sourceURLs: tracks.map(\.sourceURL),
            suggestedTitle: "Book",
            suggestedAuthor: "",
            coverArtData: nil,
            tracks: tracks
        )
    }

    private func transactionEntries(in root: URL) -> [URL] {
        let transactions = root.appendingPathComponent(".transactions", isDirectory: true)
        return (try? FileManager.default.contentsOfDirectory(at: transactions, includingPropertiesForKeys: nil)) ?? []
    }

    private func bookFolders(in root: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.lastPathComponent != ".transactions" && $0.lastPathComponent != "src" }
    }

    // MARK: - Off main, chunked, cancellable

    @Test func copyRunsOffTheMainThread() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try makeContainer()
        let context = ModelContext(container)
        let tracks = try makeTracks(in: root, names: ["a.wav", "b.wav"])
        let sawMainThread = Locked([Bool]())

        _ = try await LibraryImportService.importAudiobook(
            from: makePending(tracks),
            title: "Book",
            author: "",
            modelContext: context,
            mutationEnvironment: .live(rootURL: root),
            copy: { job, onBytes in
                sawMainThread.mutate { $0.append(Thread.isMainThread) }
                try FileManager.default.copyItem(at: job.source, to: job.destination)
                onBytes(1)
            }
        )

        #expect(sawMainThread.value == [false, false])
    }

    @Test func defaultCopyIsByteIdenticalAcrossChunkBoundaries() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("big.bin")
        let payload = Data((0..<10_007).map { UInt8($0 % 251) })
        try payload.write(to: source)
        let destination = root.appendingPathComponent("copy.bin")

        try await ImportCopyWorker.copyAll(
            [StagedCopyJob(source: source, destination: destination)],
            chunkSize: 1_000,
            progress: { _, _, _ in }
        )

        #expect(try Data(contentsOf: destination) == payload)
    }

    @Test func cancelBetweenChunksStopsMidFile() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("big.bin")
        try Data(count: 400_000).write(to: source)
        let destination = root.appendingPathComponent("copy.bin")
        let holder = Locked<Task<Void, Error>?>(nil)
        let job = StagedCopyJob(source: source, destination: destination)

        let task = Task {
            try await ImportCopyWorker.copyAll(
                [job],
                chunkSize: 1_024,
                progress: { fraction, _, _ in
                    if fraction >= 0.05 { holder.value?.cancel() }
                }
            )
        }
        holder.value = task

        do {
            try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        }
        let written = (try? FileManager.default.attributesOfItem(atPath: destination.path)[.size] as? Int) ?? 0
        #expect(written > 0)
        #expect(written < 400_000)
    }

    @Test func progressIsMonotonicAndEndsComplete() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        var jobs: [StagedCopyJob] = []
        for index in 0..<3 {
            let source = root.appendingPathComponent("s\(index).bin")
            try Data(count: 20_000 + index * 7_000).write(to: source)
            jobs.append(StagedCopyJob(source: source, destination: root.appendingPathComponent("d\(index).bin")))
        }
        let reports = Locked([(Double, Int, Int)]())

        try await ImportCopyWorker.copyAll(jobs, chunkSize: 100) { fraction, completed, total in
            reports.mutate { $0.append((fraction, completed, total)) }
        }

        let values = reports.value
        #expect(values.first?.0 == 0)
        #expect(values.last?.0 == 1)
        #expect(values.last?.1 == 3)
        #expect(values.allSatisfy { $0.2 == 3 && (0...1).contains($0.0) })
        #expect(zip(values, values.dropFirst()).allSatisfy { $0.0 <= $1.0 && $0.1 <= $1.1 })
        // Throttled to about one report per percent, not one per 100-byte chunk (~540 chunks).
        #expect(values.count < 130)
    }

    @Test func zeroByteFilesStillReportCompletion() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("empty.bin")
        try Data().write(to: source)
        let reports = Locked([(Double, Int, Int)]())

        try await ImportCopyWorker.copyAll(
            [StagedCopyJob(source: source, destination: root.appendingPathComponent("out.bin"))]
        ) { fraction, completed, total in
            reports.mutate { $0.append((fraction, completed, total)) }
        }

        #expect(reports.value.last?.0 == 1)
        #expect(reports.value.last?.1 == 1)
    }

    // MARK: - Rollback

    @Test func cancelDuringCopyRollsBackStagingAndLeavesNoBook() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try makeContainer()
        let context = ModelContext(container)
        let tracks = try makeTracks(in: root, names: ["a.wav"])
        let probe = BackgroundProbe()
        let started = Locked(false)

        let task = Task { @MainActor in
            _ = try await LibraryImportService.importAudiobook(
                from: makePending(tracks),
                tracks: tracks,
                title: "Book",
                author: "",
                coverArtData: nil,
                modelContext: context,
                mutationEnvironment: .live(rootURL: root),
                backgroundTask: probe.starter,
                copy: { job, _ in
                    try Data("partial".utf8).write(to: job.destination)
                    started.value = true
                    while true {
                        try Task.checkCancellation()
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                }
            )
        }
        while !started.value { await Task.yield() }
        task.cancel()

        do {
            try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected.
        }

        #expect(transactionEntries(in: root).isEmpty)
        #expect(bookFolders(in: root).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Audiobook>()).isEmpty)
        #expect(probe.begun == 1 && probe.ended == 1)
    }

    @Test func copyFailureRollsBackTransactionButKeepsUnrelatedUnsavedChanges() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try makeContainer()
        let context = ModelContext(container)
        let unrelated = Audiobook(title: "Unsaved Edit", folderName: "unrelated", isDownloaded: true)
        context.insert(unrelated)
        let tracks = try makeTracks(in: root, names: ["a.wav"])
        let probe = BackgroundProbe()

        do {
            _ = try await LibraryImportService.importAudiobook(
                from: makePending(tracks),
                tracks: tracks,
                title: "Book",
                author: "",
                coverArtData: nil,
                modelContext: context,
                mutationEnvironment: .live(rootURL: root),
                backgroundTask: probe.starter,
                copy: { _, _ in throw SeamError() }
            )
            Issue.record("Expected the seam error")
        } catch is SeamError {
            // Expected.
        }

        #expect(transactionEntries(in: root).isEmpty)
        let titles = try context.fetch(FetchDescriptor<Audiobook>()).map(\.title)
        #expect(titles == ["Unsaved Edit"])
        #expect(probe.begun == 1 && probe.ended == 1)
    }

    @Test func backgroundTimeExpiryCancelsCopyAndReportsInterrupted() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try makeContainer()
        let context = ModelContext(container)
        let tracks = try makeTracks(in: root, names: ["a.wav"])
        let probe = BackgroundProbe()
        let started = Locked(false)

        let task = Task { @MainActor in
            _ = try await LibraryImportService.importAudiobook(
                from: makePending(tracks),
                tracks: tracks,
                title: "Book",
                author: "",
                coverArtData: nil,
                modelContext: context,
                mutationEnvironment: .live(rootURL: root),
                backgroundTask: probe.starter,
                copy: { _, _ in
                    started.value = true
                    while true {
                        try Task.checkCancellation()
                        Thread.sleep(forTimeInterval: 0.005)
                    }
                }
            )
        }
        while !started.value { await Task.yield() }
        probe.expire?()

        do {
            try await task.value
            Issue.record("Expected an interrupted import")
        } catch LibraryImportError.interrupted {
            // Expected: the sheet can say "Tap Save to try again".
        }

        #expect(transactionEntries(in: root).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Audiobook>()).isEmpty)
        #expect(probe.ended == 1)
    }

    @Test func duplicateThatAppearsDuringCopyIsCaughtAfterIt() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try makeContainer()
        let context = ModelContext(container)
        let tracks = try makeTracks(in: root, names: ["a.wav"])
        let fingerprint = try #require(tracks[0].contentFingerprint)

        do {
            _ = try await LibraryImportService.importAudiobook(
                from: makePending(tracks),
                tracks: tracks,
                title: "Book",
                author: "",
                coverArtData: nil,
                modelContext: context,
                mutationEnvironment: .live(rootURL: root),
                copy: { job, onBytes in
                    try FileManager.default.copyItem(at: job.source, to: job.destination)
                    onBytes(1)
                    // A CloudKit merge lands on the main actor while the copy is still running.
                    DispatchQueue.main.sync {
                        MainActor.assumeIsolated {
                            let book = Audiobook(title: "Synced", folderName: "synced", isDownloaded: true)
                            let track = AudioTrack(
                                title: "t", originalFileName: "a.wav", storedFileName: "001-a.wav",
                                orderIndex: 0, duration: 0.2, audiobook: book
                            )
                            track.contentFingerprint = fingerprint
                            book.tracks.append(track)
                            context.insert(book)
                            context.insert(track)
                        }
                    }
                }
            )
            Issue.record("Expected alreadyInLibrary")
        } catch LibraryImportError.alreadyInLibrary {
            // Expected.
        }

        #expect(transactionEntries(in: root).isEmpty)
        #expect(bookFolders(in: root).isEmpty)
        #expect(try context.fetch(FetchDescriptor<Audiobook>()).map(\.title) == ["Synced"])
    }

    // MARK: - Edited list

    @Test func editedOrderAndRemovalDriveStoredNamesIndexesDurationAndCover() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = try makeContainer()
        let context = ModelContext(container)
        let prepared = try makeTracks(in: root, names: ["a.wav", "b.wav", "c.wav"], seconds: 0.5)
        // The user dragged c above a and removed b.
        let edited = [prepared[2], prepared[0]]
        let cover = Data([1, 2, 3])
        let probe = BackgroundProbe()

        let book = try await LibraryImportService.importAudiobook(
            from: makePending(prepared),
            tracks: edited,
            title: "  Edited  ",
            author: " Author ",
            coverArtData: cover,
            modelContext: context,
            mutationEnvironment: .live(rootURL: root),
            backgroundTask: probe.starter
        )

        #expect(book.title == "Edited")
        #expect(book.author == "Author")
        #expect(book.coverArtData == cover)
        #expect(book.totalDuration == 1.0)
        #expect(book.sortedTracks.map(\.originalFileName) == ["c.wav", "a.wav"])
        #expect(book.sortedTracks.map(\.orderIndex) == [0, 1])
        #expect(book.sortedTracks.map(\.storedFileName) == ["001-c.wav", "002-a.wav"])
        let folder = root.appendingPathComponent(book.folderName, isDirectory: true)
        for name in book.sortedTracks.map(\.storedFileName) {
            #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path))
        }
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("002-b.wav").path))
        #expect(transactionEntries(in: root).isEmpty)
        #expect(probe.begun == 1 && probe.ended == 1)
        // Originals are never touched.
        #expect(FileManager.default.fileExists(atPath: prepared[1].sourceURL.path))
    }

    @Test func sameFileNameOnTwoDiscsStaysUniqueInStorage() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let context = ModelContext(try makeContainer())
        let first = try TestAudio.writeWAV(to: root.appendingPathComponent("src/Disc 1/01.wav"))
        let second = try TestAudio.writeWAV(to: root.appendingPathComponent("src/Disc 2/01.wav"))
        let tracks = [first, second].enumerated().map { index, url in
            TrackImportPreview(
                sourceURL: url, title: "01", originalFileName: "01.wav",
                duration: 0.2, contentFingerprint: "disc-\(index)"
            )
        }

        let book = try await LibraryImportService.importAudiobook(
            from: makePending(tracks), title: "Book", author: "",
            modelContext: context, mutationEnvironment: .live(rootURL: root)
        )

        #expect(book.sortedTracks.map(\.storedFileName) == ["001-01.wav", "002-01.wav"])
    }

    @Test func emptyTrackListThrowsBeforeTouchingStorage() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let context = ModelContext(try makeContainer())

        do {
            _ = try await LibraryImportService.importAudiobook(
                from: makePending([]), tracks: [], title: "Book", author: "", coverArtData: nil,
                modelContext: context, mutationEnvironment: .live(rootURL: root)
            )
            Issue.record("Expected noAudioFiles")
        } catch LibraryImportError.noAudioFiles {
            // Expected.
        }
        #expect(transactionEntries(in: root).isEmpty)
    }
}
