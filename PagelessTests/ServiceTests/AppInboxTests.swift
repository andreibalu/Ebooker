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

        AppInbox.sweep(documentsURL: docs, temporaryURL: tmp)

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
}
