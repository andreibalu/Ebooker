//
//  AppInboxTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

struct AppInboxTests {
    private let documents = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/AAA/Documents", isDirectory: true)
    private let temporary = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/AAA/tmp", isDirectory: true)

    private func owned(_ path: String) -> Bool {
        AppInbox.isAppOwned(URL(fileURLWithPath: path), documentsURL: documents, temporaryURL: temporary)
    }

    @Test func documentsInboxFilesAreOwnedUnderEitherPathSpelling() {
        #expect(owned("/var/mobile/Containers/Data/Application/AAA/Documents/Inbox/Book.mp3"))
        #expect(owned("/private/var/mobile/Containers/Data/Application/AAA/Documents/Inbox/Book.mp3"))
        #expect(owned("/private/var/mobile/Containers/Data/Application/AAA/Documents/Inbox/Disc 1/01.mp3"))
    }

    @Test func temporaryInboxFilesAreOwnedUnderEitherPathSpelling() {
        #expect(owned("/private/var/mobile/Containers/Data/Application/AAA/tmp/andreibaludev.Pageless-Inbox/Book.m4b"))
        #expect(owned("/var/mobile/Containers/Data/Application/AAA/tmp/andreibaludev.Pageless-Inbox/Book.m4b"))
    }

    @Test func otherLocationsAreNotOwned() {
        // The Inbox folder itself, siblings, other apps, the user's own files and other tmp folders.
        #expect(!owned("/var/mobile/Containers/Data/Application/AAA/Documents/Inbox"))
        #expect(!owned("/var/mobile/Containers/Data/Application/AAA/Documents/Book.mp3"))
        #expect(!owned("/var/mobile/Containers/Data/Application/AAA/Documents/Inbox2/Book.mp3"))
        #expect(!owned("/var/mobile/Containers/Data/Application/BBB/Documents/Inbox/Book.mp3"))
        #expect(!owned("/var/mobile/Containers/Data/Application/AAA/tmp/Book.mp3"))
        #expect(!owned("/var/mobile/Containers/Data/Application/AAA/tmp/work/Book.mp3"))
        #expect(!owned("/private/var/mobile/Containers/Shared/AppGroup/Files/Book.mp3"))
        #expect(!owned("/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Book.mp3"))
    }

    @Test func dotDotCannotEscapeOrEnterTheInbox() {
        #expect(!owned("/var/mobile/Containers/Data/Application/AAA/Documents/Inbox/../Book.mp3"))
        #expect(owned("/var/mobile/Containers/Data/Application/AAA/Documents/Other/../Inbox/Book.mp3"))
    }

    @Test func sweepEmptiesInboxFoldersAndKeepsEverythingElse() throws {
        let sandbox = try TestAudio.makeTempDirectory("inbox-sweep")
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let docs = sandbox.appendingPathComponent("Documents", isDirectory: true)
        let tmp = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let fm = FileManager.default
        let inboxFile = docs.appendingPathComponent("Inbox/Book.mp3")
        let nestedInboxFile = docs.appendingPathComponent("Inbox/Disc/01.mp3")
        let tmpInboxFile = tmp.appendingPathComponent("andreibaludev.Pageless-Inbox/x.m4b")
        let keptDocument = docs.appendingPathComponent("keep.txt")
        let keptTmp = tmp.appendingPathComponent("work/keep.tmp")
        for url in [inboxFile, nestedInboxFile, tmpInboxFile, keptDocument, keptTmp] {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }

        AppInbox.sweep(documentsURL: docs, temporaryURL: tmp, now: .now.addingTimeInterval(3_600))

        #expect(!fm.fileExists(atPath: inboxFile.path))
        #expect(!fm.fileExists(atPath: nestedInboxFile.path))
        #expect(!fm.fileExists(atPath: tmpInboxFile.path))
        #expect(fm.fileExists(atPath: keptDocument.path))
        #expect(fm.fileExists(atPath: keptTmp.path))
        #expect(fm.fileExists(atPath: docs.appendingPathComponent("Inbox").path))
    }

    @Test func deleteRemovesOnlyOurOwnInboxFiles() throws {
        let sandbox = try TestAudio.makeTempDirectory("inbox-delete")
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let outside = sandbox.appendingPathComponent("Book.mp3")
        try Data("x".utf8).write(to: outside)

        AppInbox.delete([outside])

        #expect(FileManager.default.fileExists(atPath: outside.path))
    }

    @Test func deleteRemovesAFileInTheRealTemporaryInbox() throws {
        let inbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("unit-test-\(UUID().uuidString)-Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let file = inbox.appendingPathComponent("Book.mp3")
        try Data("x".utf8).write(to: file)

        #expect(AppInbox.isAppOwned(file))
        AppInbox.delete([file])

        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: - Age-aware sweep

    private func makeSandboxInbox() throws -> (sandbox: URL, documents: URL, temporary: URL, old: URL, fresh: URL, oldTmp: URL) {
        let sandbox = try TestAudio.makeTempDirectory("inbox-age")
        let docs = sandbox.appendingPathComponent("Documents", isDirectory: true)
        let tmp = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let old = docs.appendingPathComponent("Inbox/Old.mp3")
        let fresh = docs.appendingPathComponent("Inbox/Fresh.mp3")
        let oldTmp = tmp.appendingPathComponent("andreibaludev.Pageless-Inbox/OldTmp.m4b")
        for url in [old, fresh, oldTmp] {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        return (sandbox, docs, tmp, old, fresh, oldTmp)
    }

    /// Fails if a launch sweep empties the whole Inbox: a file that arrived moments ago (a late
    /// `onOpenURL`, or a resume from suspension) would lose its only copy.
    @Test func sweepRemovesOnlyEntriesOlderThanTheThreshold() throws {
        let fixture = try makeSandboxInbox()
        defer { try? FileManager.default.removeItem(at: fixture.sandbox) }
        let now = Date()

        AppInbox.sweep(
            documentsURL: fixture.documents,
            temporaryURL: fixture.temporary,
            olderThan: 600,
            now: now,
            addedDate: { url in
                url.lastPathComponent == "Fresh.mp3" ? now.addingTimeInterval(-30) : now.addingTimeInterval(-3_600)
            }
        )

        #expect(!FileManager.default.fileExists(atPath: fixture.old.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.oldTmp.path))
        #expect(FileManager.default.fileExists(atPath: fixture.fresh.path))
    }

    /// Fails if a file an import flow (or the router) still holds is swept because it is old.
    @Test func sweepNeverRemovesAProtectedFileEvenWhenOld() throws {
        let fixture = try makeSandboxInbox()
        defer { try? FileManager.default.removeItem(at: fixture.sandbox) }
        let now = Date()
        AppInbox.protect([fixture.old])
        defer { AppInbox.unprotect([fixture.old]) }

        AppInbox.sweep(
            documentsURL: fixture.documents,
            temporaryURL: fixture.temporary,
            now: now,
            addedDate: { _ in now.addingTimeInterval(-3_600) }
        )

        #expect(FileManager.default.fileExists(atPath: fixture.old.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.oldTmp.path))
    }

    /// Fails if the real date lookup reads a just-written file as old, which would make the sweep
    /// delete every Inbox file regardless of age.
    @Test func justWrittenFileIsFreshByTheRealDateLookup() throws {
        let fixture = try makeSandboxInbox()
        defer { try? FileManager.default.removeItem(at: fixture.sandbox) }

        AppInbox.sweep(documentsURL: fixture.documents, temporaryURL: fixture.temporary)

        #expect(FileManager.default.fileExists(atPath: fixture.fresh.path))
        #expect(FileManager.default.fileExists(atPath: fixture.old.path))
    }

    @Test func deleteReleasesTheProtectionOfWhatItRemoves() throws {
        let inbox = FileManager.default.temporaryDirectory
            .appendingPathComponent("unit-test-\(UUID().uuidString)-Inbox", isDirectory: true)
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let file = inbox.appendingPathComponent("Book.mp3")
        try Data("x".utf8).write(to: file)
        AppInbox.protect([file])
        #expect(AppInbox.isProtected(file))

        AppInbox.delete([file])

        #expect(!AppInbox.isProtected(file))
    }
}
