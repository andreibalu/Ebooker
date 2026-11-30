//
//  LibraryImportPrepareTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

@MainActor
struct LibraryImportPrepareTests {
    @Test func folderOfDiscsPreparesInNaturalOrderWithFolderTitleAndDisambiguatedTracks() async throws {
        let root = try TestAudio.makeTempDirectory("prepare")
        defer { try? FileManager.default.removeItem(at: root) }
        let book = root.appendingPathComponent("My Book", isDirectory: true)
        try TestAudio.writeWAV(to: book.appendingPathComponent("Disc 2/10.wav"), seconds: 0.3)
        try TestAudio.writeWAV(to: book.appendingPathComponent("Disc 2/01.wav"), seconds: 0.2)
        try TestAudio.writeWAV(to: book.appendingPathComponent("Disc 1/01.wav"), seconds: 0.1)
        try Data("junk".utf8).write(to: book.appendingPathComponent(".DS_Store"))
        try Data("text".utf8).write(to: book.appendingPathComponent("notes.txt"))
        var reports: [[Int]] = []

        let pending = try await LibraryImportService.prepareImport(from: [book]) { completed, total in
            reports.append([completed, total])
        }

        #expect(pending.tracks.map(\.title) == ["Disc 1 · 01", "Disc 2 · 01", "Disc 2 · 10"])
        #expect(pending.tracks.map(\.originalFileName) == ["01.wav", "01.wav", "10.wav"])
        #expect(pending.suggestedTitle == "My Book")
        #expect(pending.folderName == "My Book")
        #expect(pending.skippedFileCount == 0)
        #expect(pending.sourceURLs == pending.tracks.map(\.sourceURL))
        #expect(pending.tracks.allSatisfy { $0.contentFingerprint != nil && $0.duration > 0 })
        #expect(reports.first == [0, 3])
        #expect(reports.last == [3, 3])
    }

    @Test func unreadableFolderFileIsSkippedAndCounted() async throws {
        let root = try TestAudio.makeTempDirectory("prepare")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Mixed", isDirectory: true)
        try TestAudio.writeWAV(to: folder.appendingPathComponent("01.wav"))
        try Data("this is not audio".utf8).write(to: folder.appendingPathComponent("02.mp3"))

        let pending = try await LibraryImportService.prepareImport(from: [folder])

        #expect(pending.tracks.map(\.originalFileName) == ["01.wav"])
        #expect(pending.skippedFileCount == 1)
    }

    @Test func folderWithOnlyUnreadableFilesThrowsNoAudio() async throws {
        let root = try TestAudio.makeTempDirectory("prepare")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Broken", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("nope".utf8).write(to: folder.appendingPathComponent("01.mp3"))

        do {
            _ = try await LibraryImportService.prepareImport(from: [folder])
            Issue.record("Expected noAudioFiles")
        } catch LibraryImportError.noAudioFiles {
            // Expected.
        }
    }

    @Test func explicitlyPickedUnplayableFileFailsTheWholeImport() async throws {
        let root = try TestAudio.makeTempDirectory("prepare")
        defer { try? FileManager.default.removeItem(at: root) }
        let good = try TestAudio.writeWAV(to: root.appendingPathComponent("good.wav"))
        let bad = root.appendingPathComponent("bad.mp3")
        try Data("this is not audio".utf8).write(to: bad)

        do {
            _ = try await LibraryImportService.prepareImport(from: [good, bad])
            Issue.record("Expected unsupportedFormat")
        } catch LibraryImportError.unsupportedFormat(let url) {
            #expect(url.lastPathComponent == "bad.mp3")
        }
    }

    @Test func singlePickedFilesKeepFilenameTitleAndHaveNoFolderName() async throws {
        let root = try TestAudio.makeTempDirectory("prepare")
        defer { try? FileManager.default.removeItem(at: root) }
        let first = try TestAudio.writeWAV(to: root.appendingPathComponent("Chapter 10.wav"))
        let second = try TestAudio.writeWAV(to: root.appendingPathComponent("Chapter 2.wav"))

        let pending = try await LibraryImportService.prepareImport(from: [first, second])

        #expect(pending.tracks.map(\.title) == ["Chapter 2", "Chapter 10"])
        #expect(pending.folderName == nil)
        #expect(pending.skippedFileCount == 0)
    }

    @Test func cancelledPrepareThrowsCancellation() async throws {
        let root = try TestAudio.makeTempDirectory("prepare")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("Book", isDirectory: true)
        for index in 1...6 {
            try TestAudio.writeWAV(to: folder.appendingPathComponent("\(index).wav"))
        }

        let task = Task { @MainActor in
            _ = try await LibraryImportService.prepareImport(from: [folder])
        }
        task.cancel()

        do {
            try await task.value
            Issue.record("Expected cancellation")
        } catch is CancellationError {
            // Expected: a cancelled prepare never reports a half-built selection.
        }
    }
}
