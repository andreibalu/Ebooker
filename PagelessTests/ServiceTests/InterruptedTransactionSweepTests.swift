//
//  InterruptedTransactionSweepTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

@MainActor
struct InterruptedTransactionSweepTests {
    private func makeEntry(in root: URL, children: [String], committed: Bool = false) throws -> URL {
        let entry = root
            .appendingPathComponent(".transactions", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        for child in children {
            let directory = entry.appendingPathComponent(child, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("audio".utf8).write(to: directory.appendingPathComponent("001.mp3"))
        }
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: true)
        if committed { try Data("committed".utf8).write(to: entry.appendingPathComponent("committed")) }
        return entry
    }

    @Test func stagingOnlyTransactionIsRemoved() throws {
        let root = try TestAudio.makeTempDirectory("sweep")
        defer { try? FileManager.default.removeItem(at: root) }
        let interrupted = try makeEntry(in: root, children: ["staging"])

        LibraryMutationTransaction.sweepInterruptedTransactions(rootURL: root)

        #expect(!FileManager.default.fileExists(atPath: interrupted.path))
    }

    @Test func backupBearingTransactionsAreKept() throws {
        let root = try TestAudio.makeTempDirectory("sweep")
        defer { try? FileManager.default.removeItem(at: root) }
        let withBackup = try makeEntry(in: root, children: ["staging", "backup"])
        let withSecondBackup = try makeEntry(in: root, children: ["staging", "backup", "backup-1"])
        let backupOnly = try makeEntry(in: root, children: ["backup"])

        LibraryMutationTransaction.sweepInterruptedTransactions(rootURL: root)

        for entry in [withBackup, withSecondBackup, backupOnly] {
            #expect(FileManager.default.fileExists(atPath: entry.path))
        }
    }

    @Test func committedAndAlreadyPromotedTransactionsAreKept() throws {
        let root = try TestAudio.makeTempDirectory("sweep")
        defer { try? FileManager.default.removeItem(at: root) }
        let committed = try makeEntry(in: root, children: ["staging"], committed: true)
        // Staging was moved into the library: nothing of this import is left to sweep here.
        let promoted = try makeEntry(in: root, children: [])

        LibraryMutationTransaction.sweepInterruptedTransactions(rootURL: root)

        #expect(FileManager.default.fileExists(atPath: committed.path))
        #expect(FileManager.default.fileExists(atPath: promoted.path))
    }

    @Test func missingTransactionsFolderIsFine() throws {
        let root = try TestAudio.makeTempDirectory("sweep")
        defer { try? FileManager.default.removeItem(at: root) }

        LibraryMutationTransaction.sweepInterruptedTransactions(rootURL: root)

        #expect(FileManager.default.fileExists(atPath: root.path))
    }
}
