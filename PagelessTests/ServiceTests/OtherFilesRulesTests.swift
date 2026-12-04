//
//  OtherFilesRulesTests.swift
//  PagelessTests
//

import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import Pageless

/// Settings → Other files deletes audio, so its rules decide whether a book's only copy survives.
/// The ways they can go wrong, written before the code:
/// 1. A folder some record still names (an archived or cloud-only one too) is offered for delete.
/// 2. A folder a LibriVox or older free-book job will write into is offered for delete.
/// 3. The player's current book's folder is offered for delete.
/// 4. A transaction still running in this launch is offered for delete.
/// 5. Audiobookshelf staging named by a manifest (a failed job's too) is offered for delete.
/// 6. Free-book staging is deletable while any job manifest exists.
/// 7. With sync on, a delete is offered before the first CloudKit import or with the account away,
///    when every book folder still looks like a leftover.
/// 8. An entry whose newest date anywhere in its tree is under a day old, or that has no date,
///    is deletable (a `moveItem` keeps old dates on the files, so the top level alone lies).
/// 9. A transaction backup that is a record's missing audio is offered for delete instead of
///    Restore; or a backup is matched to a record whose folder already has files (a restore would
///    overwrite them), or to a record only some of whose tracks are in it.
/// 10. Names: tags lose to the file name, the import's "001-" prefix and underscores show, an
///     entry with no audio reads blank, or a transaction with no audio shows no kind.
/// 11. The scan counts `.transactions` as one entry, or skips LibriVox staging, or reads only
///     the top level's dates and misses which files each backup holds.
/// The E2E suite seeds one of each case; these pin every branch and the order between them.
struct OtherFilesRulesTests {
    private static let now = Date(timeIntervalSince1970: 2_000_000_000)
    private static let old = now.addingTimeInterval(-3 * 24 * 60 * 60)
    private static let recent = now.addingTimeInterval(-60)
    private static let open = OtherFilesGate(syncOn: false, importSucceeded: false, accountAvailable: false)

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    private static func entry(
        _ name: String,
        in root: DownloadedAudioUsage.Root = .audiobooks,
        date: Date? = old,
        directory: Bool = true,
        audio: [String] = [],
        backups: [String: Set<String>] = [:]
    ) -> DownloadedAudioUsage.Entry {
        .init(
            root: root, name: name, bytes: 100, fileCount: 2, newestDate: date,
            audioFiles: audio, backupFiles: backups, isDirectory: directory
        )
    }

    private func status(
        _ entry: DownloadedAudioUsage.Entry,
        claims: OtherFilesClaims = .init(),
        gate: OtherFilesGate = open,
        restore: OtherFilesRestore? = nil
    ) -> OtherFileStatus {
        OtherFilesRules.status(of: entry, claims: claims, gate: gate, restore: restore, now: Self.now)
    }

    // 1–5

    @Test func everyClaimKeepsAnOldEntry() {
        let folder = Self.entry("Leftover")
        #expect(status(folder) == .deletable)
        #expect(status(folder, claims: .init(bookFolders: ["Leftover"])) == .inUse)
        #expect(status(folder, claims: .init(freeBookJobFolders: ["Leftover"])) == .inUse)
        #expect(status(folder, claims: .init(currentBookFolder: "Leftover")) == .inUse)

        let transaction = Self.entry(".transactions/T1")
        #expect(status(transaction) == .deletable)
        #expect(status(transaction, claims: .init(runningTransactions: ["T1"])) == .inUse)
        #expect(status(Self.entry(".transactions")) == .inUse)

        let staging = Self.entry("JOB", in: .absDownloads)
        #expect(status(staging) == .deletable)
        #expect(status(staging, claims: .init(absEntries: ["JOB"])) == .inUse)
    }

    // 6

    @Test func freeBookStagingWaitsForEveryJobManifest() {
        let staging = Self.entry("Staging/S1", in: .libriVoxJobs)
        let corrupt = Self.entry("Corrupt", in: .legacyFreeBookJobs)
        #expect(status(staging) == .deletable)
        #expect(status(staging, claims: .init(hasFreeBookJobs: true)) == .inUse)
        #expect(status(corrupt, claims: .init(hasFreeBookJobs: true)) == .inUse)
    }

    // 7

    @Test func syncOnWaitsForAnImportAndTheAccount() {
        let folder = Self.entry("Leftover")
        let before = OtherFilesGate(syncOn: true, importSucceeded: false, accountAvailable: true)
        let away = OtherFilesGate(syncOn: true, importSucceeded: true, accountAvailable: false)
        let ready = OtherFilesGate(syncOn: true, importSucceeded: true, accountAvailable: true)
        #expect(status(folder, gate: before) == .waitingForICloud)
        #expect(status(folder, gate: away) == .waitingForICloud)
        #expect(status(folder, gate: ready) == .deletable)
        // A claim still reads In use, not Waiting.
        #expect(status(folder, claims: .init(bookFolders: ["Leftover"]), gate: before) == .inUse)
    }

    // 8

    @Test func recentOrUndatedEntriesStay() {
        #expect(status(Self.entry("A", date: Self.recent)) == .inUse)
        #expect(status(Self.entry("A", date: nil)) == .inUse)
        let edge = Self.now.addingTimeInterval(-OtherFilesRules.recencyWindow)
        #expect(status(Self.entry("A", date: edge)) == .deletable)
    }

    // 9

    @Test func aBackupGoesBackToTheRecordMissingItsAudio() {
        let backup = Self.entry(".transactions/T1", backups: ["backup": ["001-a.mp3", "002-b.mp3", "cover.jpg"]])
        let owner = OtherFilesRestoreCandidate(
            bookID: Self.id(1), title: "Owner", folderName: "F1", trackFileNames: ["001-a.mp3", "002-b.mp3"]
        )
        let partial = OtherFilesRestoreCandidate(
            bookID: Self.id(2), title: "Partial", folderName: "F2", trackFileNames: ["001-a.mp3", "003-c.mp3"]
        )

        let match = OtherFilesRules.restoreMatch(for: backup, candidates: [partial, owner], occupiedFolders: [])
        #expect(match == OtherFilesRestore(bookID: Self.id(1), title: "Owner", folderName: "F1", backupFolder: "backup"))
        // Restore wins over the gate and recency, and is never a delete.
        let waiting = OtherFilesGate(syncOn: true, importSucceeded: false, accountAvailable: true)
        #expect(status(backup, gate: waiting, restore: match) == .belongsTo(match!))

        // The record already has files in its folder: nothing to put back.
        #expect(OtherFilesRules.restoreMatch(for: backup, candidates: [owner], occupiedFolders: ["F1"]) == nil)
        // Only some of its tracks are there.
        #expect(OtherFilesRules.restoreMatch(for: backup, candidates: [partial], occupiedFolders: []) == nil)
        // A record with no stored names matches nothing.
        let streaming = OtherFilesRestoreCandidate(bookID: Self.id(3), title: "S", folderName: "F3", trackFileNames: [])
        #expect(OtherFilesRules.restoreMatch(for: backup, candidates: [streaming], occupiedFolders: []) == nil)
        // A leftover book folder is not a backup.
        let folder = Self.entry("Leftover", backups: ["backup": ["001-a.mp3", "002-b.mp3"]])
        #expect(OtherFilesRules.restoreMatch(for: folder, candidates: [owner], occupiedFolders: []) == nil)
    }

    @Test func twoMatchingRecordsPickTheVisibleOneThenTheLowerID() {
        let backup = Self.entry(".transactions/T1", backups: ["backup": ["a.mp3"]])
        let hidden = OtherFilesRestoreCandidate(
            bookID: Self.id(1), title: "Hidden", folderName: "F1", trackFileNames: ["a.mp3"], isInActiveLibrary: false
        )
        let visibleHigh = OtherFilesRestoreCandidate(bookID: Self.id(9), title: "V9", folderName: "F9", trackFileNames: ["a.mp3"])
        let visibleLow = OtherFilesRestoreCandidate(bookID: Self.id(5), title: "V5", folderName: "F5", trackFileNames: ["a.mp3"])
        let match = OtherFilesRules.restoreMatch(for: backup, candidates: [hidden, visibleHigh, visibleLow], occupiedFolders: [])
        #expect(match?.bookID == Self.id(5))
    }

    // 10

    @Test func namesFallBackFromTagsToTheFileNameToTheKind() {
        let folder = Self.entry("Leftover", audio: ["001-The_Long_Way.mp3"])
        #expect(OtherFilesRules.displayName(entry: folder, kind: .leftoverBook, tags: .init(album: "Album", title: "Title")) == "Album")
        #expect(OtherFilesRules.displayName(entry: folder, kind: .leftoverBook, tags: .init(album: "  ", title: "Title")) == "Title")
        #expect(OtherFilesRules.displayName(entry: folder, kind: .leftoverBook, tags: nil) == "The Long Way")
        #expect(OtherFilesRules.displayName(entry: Self.entry("X"), kind: .leftoverBook, tags: nil) == "Unknown audio")
        #expect(OtherFilesRules.displayName(entry: Self.entry(".transactions/T"), kind: .transaction, tags: nil) == "Unfinished library change")
        #expect(OtherFilesRules.displayName(entry: Self.entry("notes.txt", directory: false), kind: .looseFile, tags: .init(album: "A")) == "notes.txt")
        #expect(OtherFilesRules.readableStoredName("backup/12 - Part.m4b") == "Part")
        #expect(OtherFilesRules.readableStoredName("001-.mp3") == nil)
    }

    @Test func theDetailLeadsWithTheKindUnlessItIsTheName() {
        var transaction = Self.entry(".transactions/T", audio: ["backup/001-a.mp3"])
        transaction.fileCount = 1
        let named = OtherFilesRules.detail(entry: transaction, kind: .transaction, name: "A Book", tags: .init(artist: "Author"), now: Self.now)
        #expect(named.hasPrefix("Unfinished library change · Author · 1 file · "))
        let unnamed = OtherFilesRules.detail(entry: transaction, kind: .transaction, name: "Unfinished library change", tags: nil, now: Self.now)
        #expect(unnamed.hasPrefix("1 file · "))
    }

    // 11

    @Test func theScanSplitsContainersAndReadsTheWholeTree() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let audiobooks = root.appendingPathComponent("Audiobooks")
        let abs = root.appendingPathComponent("ABSDownloads")
        let jobs = root.appendingPathComponent("DownloadJobs")
        func write(_ path: String, under base: URL, date: Date? = nil) throws {
            let url = base.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(repeating: 1, count: 4096).write(to: url)
            if let date {
                try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
            }
        }
        try write(".transactions/T1/backup/001-a.mp3", under: audiobooks)
        try write(".transactions/T2/staging/x.m4a", under: audiobooks)
        let longAgo = Date().addingTimeInterval(-3 * 24 * 60 * 60)
        try write("Book/001-a.mp3", under: audiobooks, date: longAgo)
        try write("Staging/S1/001.mp3", under: jobs)
        try write("Manifests/m.json", under: jobs)
        try FileManager.default.createDirectory(at: abs, withIntermediateDirectories: true)

        let usage = DownloadedAudioStorage.scan(audiobooks: audiobooks, absDownloads: abs, libriVoxJobs: jobs)
        let names = Set(usage.entries.map { "\($0.root.rawValue)/\($0.name)" })
        #expect(names == [
            "audiobooks/.transactions/T1", "audiobooks/.transactions/T2", "audiobooks/Book",
            "libriVoxJobs/Staging/S1", "libriVoxJobs/Manifests",
        ])
        let t1 = try #require(usage.entries.first { $0.name == ".transactions/T1" })
        #expect(t1.backupFiles == ["backup": ["001-a.mp3"]])
        #expect(t1.audioFiles == ["backup/001-a.mp3"])
        #expect(t1.fileCount == 1)
        // The folder holding old files was created just now, and the newest date says so.
        let book = try #require(usage.entries.first { $0.name == "Book" })
        #expect(try #require(book.newestDate) > Date().addingTimeInterval(-3600))
        #expect(usage.totalBytes == DownloadedAudioStorage.totalBytes(in: [audiobooks, abs, jobs]))
    }
}

/// The removal confirmation and its shared-folder rule. Failure modes, written first:
/// 1. A book whose folder another record shares loses that folder, taking the other book's audio.
/// 2. Downloaded audio's own-book, sync-off swipe offers "Remove from App", which keeps the bytes
///    and leaves them as Other files; or the Library loses its two choices.
/// 3. A LibriVox book removed from Downloaded audio keeps its files because it isn't "downloaded"
///    (archived or partial), leaving them as Other.
/// 4. An Audiobookshelf download in flight reads "Remove Download" instead of Cancel.
/// The E2E run swipes one book per source; these pin the variants it can't all reach.
struct BookRemovalPlanTests {
    private typealias Plan = BookRemovalPlan

    @Test func aSharedFolderKeepsItsFiles() {
        #expect(BookRemovalExecutor.mayDeleteFiles(action: .deleteBook(deleteFiles: true), sharesFolder: true) == false)
        #expect(BookRemovalExecutor.mayDeleteFiles(action: .softDelete, sharesFolder: true) == false)
        #expect(BookRemovalExecutor.mayDeleteFiles(action: .removeAudiobookshelfDownload, sharesFolder: true) == false)
        #expect(BookRemovalExecutor.mayDeleteFiles(action: .deleteBook(deleteFiles: true), sharesFolder: false))
        #expect(BookRemovalExecutor.mayDeleteFiles(action: .deleteBook(deleteFiles: false), sharesFolder: false) == false)

        var subject = Plan.Subject(source: .own, isDownloaded: true, isStreamingOnly: false)
        subject.sharesFolder = true
        #expect(Plan(subject: subject, context: .storage, syncOn: false).message.hasSuffix(Plan.sharedFolderNote))
    }

    @Test func ownBookSyncOffDiffersByContext() {
        let subject = Plan.Subject(source: .own, isDownloaded: true, isStreamingOnly: false)
        #expect(Plan(subject: subject, context: .storage, syncOn: false).choices.map(\.action) == [.deleteBook(deleteFiles: true)])
        #expect(Plan(subject: subject, context: .library, syncOn: false).choices.map(\.action) == [
            .deleteBook(deleteFiles: false), .deleteBook(deleteFiles: true),
        ])
        #expect(Plan(subject: subject, context: .storage, syncOn: true).choices.map(\.action) == [.softDelete])
    }

    @Test func libriVoxFromStorageAlwaysDeletesFiles() {
        let archived = Plan.Subject(source: .libriVox, isDownloaded: false, isStreamingOnly: true)
        #expect(Plan(subject: archived, context: .storage, syncOn: false).choices.map(\.action) == [.removeFreeBook(deleteFiles: true)])
        #expect(Plan(subject: archived, context: .library, syncOn: false).choices.map(\.action) == [.removeFreeBook(deleteFiles: false)])
    }

    @Test func audiobookshelfInFlightReadsCancel() {
        var subject = Plan.Subject(source: .audiobookshelf, isDownloaded: false, isStreamingOnly: true)
        subject.isDownloading = true
        let plan = Plan(subject: subject, context: .storage, syncOn: false)
        #expect(plan.choices == [.init(title: "Cancel Download", action: .removeAudiobookshelfDownload)])
        subject.isDownloading = false
        #expect(Plan(subject: subject, context: .storage, syncOn: false).choices.first?.title == "Remove Download")
    }
}

/// What Other files may do to the disk when something it relies on fails. Failure modes, written
/// before the fixes:
/// 1. A failed fetch of the records reads as "no books", so every book folder is offered for
///    delete and Delete All removes a library's audio.
/// 2. A regular file at a book's folder, or a folder that can't be listed, reads as an empty
///    folder: a restore removes it, and restore candidates include it.
/// 3. A transaction folder whose listing fails is removed with a `backup*` still inside.
/// 4. An entry name with `..`, `.` or three parts walks out of its root.
/// 5. An account change leaves the import flag set, so deletes stay open while every book folder
///    looks like a leftover again.
/// 6. A rightward drag on a closed row starts the pan and steals the back swipe; a purely
///    vertical drag falls back to the velocity check; a bare number names a staging row.
/// 7. A delete leaves its bytes in the library, or a cut-short delete hides them from the page.
@MainActor
struct OtherFilesSafetyTests {
    private func locations(_ root: URL) -> OtherFilesLocations {
        OtherFilesLocations(
            audiobooks: root.appendingPathComponent("Audiobooks", isDirectory: true),
            absDownloads: root.appendingPathComponent("ABSDownloads", isDirectory: true),
            libriVoxJobs: root.appendingPathComponent("DownloadJobs", isDirectory: true),
            legacyFreeBookJobs: root.appendingPathComponent("LegacyFreeBookDownloadJobs", isDirectory: true)
        )
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Audiobook.self, AudioTrack.self, Moment.self, ReadingSession.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    private func write(_ path: String, under base: URL, age: TimeInterval = 3 * 24 * 60 * 60) throws {
        let url = base.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: url)
        let date = Date().addingTimeInterval(-age)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
    }

    /// Dates the folder itself old too, so the whole entry reads as old.
    private func age(_ folder: URL, by seconds: TimeInterval = 3 * 24 * 60 * 60) throws {
        let date = Date().addingTimeInterval(-seconds)
        try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: folder.path)
    }

    private func entry(_ name: String, in locations: OtherFilesLocations) throws -> DownloadedAudioUsage.Entry {
        let usage = DownloadedAudioStorage.scan(audiobooks: locations.audiobooks, absDownloads: locations.absDownloads)
        return try #require(usage.entries.first { $0.name == name })
    }

    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    // 4

    @Test func anEntryNameCannotLeaveItsRoot() {
        func url(_ name: String) -> URL? {
            OtherFilesActions.url(of: .init(root: .audiobooks, name: name, bytes: 1))
        }
        #expect(url("..") == nil)
        #expect(url(".") == nil)
        #expect(url("../Other") == nil)
        #expect(url(".transactions/..") == nil)
        #expect(url("a/b/c") == nil)
        #expect(url("") == nil)
        #expect(url("a//b") == nil)
        #expect(url("Book")?.lastPathComponent == "Book")
        #expect(url(".transactions/T1")?.lastPathComponent == "T1")
    }

    // 2

    @Test func aRegularFileOrAFolderWithFilesIsNeverAnEmptyDestination() throws {
        let root = try TestAudio.makeTempDirectory("other-files-restore")
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("backup", isDirectory: true)
        try write("001-a.mp3", under: source)

        let file = root.appendingPathComponent("AFile")
        try Data([1]).write(to: file)
        #expect(throws: OtherFilesActions.RestoreError.folderInUse) { try OtherFilesActions.placeBackup(from: source, to: file) }
        #expect(try Data(contentsOf: file) == Data([1]))

        let occupied = root.appendingPathComponent("Occupied", isDirectory: true)
        try write("keep.mp3", under: occupied)
        #expect(throws: OtherFilesActions.RestoreError.folderInUse) { try OtherFilesActions.placeBackup(from: source, to: occupied) }
        #expect(exists(occupied.appendingPathComponent("keep.mp3")))
        #expect(exists(source.appendingPathComponent("001-a.mp3")))
    }

    @Test func aDestinationThatCannotBeListedIsLeftAlone() throws {
        let root = try TestAudio.makeTempDirectory("other-files-unreadable")
        let sealed = root.appendingPathComponent("Sealed", isDirectory: true)
        try write("hidden.mp3", under: sealed)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sealed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path)
            try? FileManager.default.removeItem(at: root)
        }
        let source = root.appendingPathComponent("backup", isDirectory: true)
        try write("001-a.mp3", under: source)

        #expect(OtherFilesFiles.occupancy(of: sealed) == .occupied)
        #expect(throws: OtherFilesActions.RestoreError.folderInUse) { try OtherFilesActions.placeBackup(from: source, to: sealed) }
        #expect(exists(source.appendingPathComponent("001-a.mp3")))
    }

    @Test func emptyOrMissingDestinationsTakeTheBackup() throws {
        let root = try TestAudio.makeTempDirectory("other-files-place")
        defer { try? FileManager.default.removeItem(at: root) }
        let empty = root.appendingPathComponent("Empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)

        for (index, destination) in [empty, root.appendingPathComponent("Missing", isDirectory: true)].enumerated() {
            let source = root.appendingPathComponent("backup\(index)", isDirectory: true)
            try write("001-a.mp3", under: source)
            try OtherFilesActions.placeBackup(from: source, to: destination)
            #expect(exists(destination.appendingPathComponent("001-a.mp3")))
            #expect(!exists(source))
        }
    }

    @Test func folderHasFilesTreatsWhatItCannotReadAsOccupied() throws {
        let root = try TestAudio.makeTempDirectory("other-files-occupied")
        let sealed = root.appendingPathComponent("Sealed", isDirectory: true)
        try write("hidden.mp3", under: sealed)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sealed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path)
            try? FileManager.default.removeItem(at: root)
        }
        try Data([1]).write(to: root.appendingPathComponent("AFile"))
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Empty"), withIntermediateDirectories: true)

        #expect(OtherFilesFiles.folderHasFiles("Sealed", root: root))
        #expect(OtherFilesFiles.folderHasFiles("AFile", root: root))
        // A name that can't be a folder name proves nothing, so it is occupied too.
        #expect(OtherFilesFiles.folderHasFiles("../Escape", root: root))
        #expect(!OtherFilesFiles.folderHasFiles("Empty", root: root))
        #expect(!OtherFilesFiles.folderHasFiles("Missing", root: root))
    }

    // 3

    @Test func aTransactionThatCannotBeListedKeepsItsBackup() throws {
        let root = try TestAudio.makeTempDirectory("other-files-transaction")
        let sealed = root.appendingPathComponent("Sealed", isDirectory: true)
        try write("backup/001-a.mp3", under: sealed)
        let done = root.appendingPathComponent("Done", isDirectory: true)
        try write("staging/x.mp3", under: done)
        let withBackup = root.appendingPathComponent("WithBackup", isDirectory: true)
        try write("backup-1/001-a.mp3", under: withBackup)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sealed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path)
            try? FileManager.default.removeItem(at: root)
        }
        #expect(!OtherFilesFiles.transactionHoldsNoBackup(sealed))
        #expect(!OtherFilesFiles.transactionHoldsNoBackup(withBackup))
        #expect(OtherFilesFiles.transactionHoldsNoBackup(done))
    }

    // 1

    @Test func deleteFailsClosedWhenTheRecordsCannotBeRead() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-failclosed")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        try write("Leftover/001-a.mp3", under: places.audiobooks)
        try age(places.audiobooks.appendingPathComponent("Leftover"))
        let leftover = try entry("Leftover", in: places)
        let container = try makeContainer()
        let context = container.mainContext
        let broken: OtherFilesActions.BookFetch = { _ in throw CocoaError(.fileReadUnknown) }

        await #expect(throws: OtherFilesActions.ActionError.self) {
            try await OtherFilesActions.delete([leftover], modelContext: context, currentBook: { nil }, locations: places, fetchBooks: broken)
        }
        await #expect(throws: OtherFilesActions.ActionError.self) {
            _ = try await OtherFilesActions.statuses(for: [leftover], modelContext: context, currentBook: { nil }, locations: places, fetchBooks: broken)
        }
        await #expect(throws: OtherFilesActions.ActionError.self) {
            try await OtherFilesActions.restore(leftover, modelContext: context, currentBook: { nil }, locations: places, fetchBooks: broken)
        }
        #expect(exists(places.audiobooks.appendingPathComponent("Leftover/001-a.mp3")))
    }

    @Test func aJobFolderThatCannotBeListedFailsClosedToo() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-jobs")
        let places = locations(root)
        try write("Leftover/001-a.mp3", under: places.audiobooks)
        try age(places.audiobooks.appendingPathComponent("Leftover"))
        try write("x.json", under: places.absDownloads)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: places.absDownloads.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: places.absDownloads.path)
            try? FileManager.default.removeItem(at: root)
        }
        let leftover = try entry("Leftover", in: places)
        let container = try makeContainer()
        let context = container.mainContext

        await #expect(throws: OtherFilesActions.ActionError.self) {
            try await OtherFilesActions.delete([leftover], modelContext: context, currentBook: { nil }, locations: places)
        }
        #expect(exists(places.audiobooks.appendingPathComponent("Leftover/001-a.mp3")))
    }

    // 7

    @Test func deleteRemovesOnlyUnclaimedOldEntriesAndLeavesNoTrash() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-delete")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        try write("Leftover/001-a.mp3", under: places.audiobooks)
        try write("Kept/001-a.mp3", under: places.audiobooks)
        try write("Fresh/001-a.mp3", under: places.audiobooks, age: 60)
        try age(places.audiobooks.appendingPathComponent("Leftover"))
        try age(places.audiobooks.appendingPathComponent("Kept"))
        let entries = [try entry("Leftover", in: places), try entry("Kept", in: places), try entry("Fresh", in: places)]
        let container = try makeContainer()
        let context = container.mainContext
        context.insert(Audiobook(title: "Kept Book", folderName: "Kept", isDownloaded: true))
        try context.save()

        let removed = try await OtherFilesActions.delete(entries, modelContext: context, currentBook: { nil }, locations: places)

        #expect(removed == 1)
        #expect(!exists(places.audiobooks.appendingPathComponent("Leftover")))
        #expect(exists(places.audiobooks.appendingPathComponent("Kept/001-a.mp3")))
        #expect(exists(places.audiobooks.appendingPathComponent("Fresh/001-a.mp3")))
        let names = try FileManager.default.contentsOfDirectory(atPath: places.audiobooks.path)
        #expect(!names.contains { $0.hasPrefix(OtherFilesRules.trashPrefix) })
        #expect(OtherFilesActions.runningTrash.isEmpty)
    }

    @Test func aCutShortDeleteShowsItsTrashAsDeletable() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-trash")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        let victim = places.audiobooks.appendingPathComponent("Victim", isDirectory: true)
        try write("001-a.mp3", under: victim)
        let moved = try #require(OtherFilesActions.moveToTrash([victim], in: places.audiobooks))
        #expect(moved.moved == 1)
        #expect(!exists(victim))
        let usage = DownloadedAudioStorage.scan(audiobooks: places.audiobooks, absDownloads: places.absDownloads)
        let trash = try #require(usage.entries.first { OtherFilesRules.isTrash($0) })
        #expect(trash.bytes > 0)

        // The folder is minutes old, which the recency backstop would hide for a day.
        let now = Date()
        let open = OtherFilesGate(syncOn: false, importSucceeded: false, accountAvailable: false)
        func status(_ claims: OtherFilesClaims) -> OtherFileStatus {
            OtherFilesRules.status(of: trash, claims: claims, gate: open, restore: nil, now: now)
        }
        #expect(status(.init()) == .deletable)
        // While this launch's purge is still running, it is claimed.
        #expect(status(.init(runningTrash: [trash.name])) == .inUse)
        #expect(OtherFilesActions.runningTrash.contains(trash.name))
        await OtherFilesActions.purgeTrash(moved.trash)
        #expect(!exists(moved.trash))
        #expect(OtherFilesActions.runningTrash.isEmpty)
    }

    // Round 2

    /// Evidence is read before the awaits and the decision after them, so a test makes something
    /// "arrive during the suspension" from the second fetch, which is the first call after them.
    private func fetchThat(
        firstReturns first: [Audiobook] = [],
        thenReturns later: @escaping () -> [Audiobook],
        onSecond: @escaping () throws -> Void = {}
    ) -> OtherFilesActions.BookFetch {
        var calls = 0
        return { _ in
            calls += 1
            if calls == 1 { return first }
            try onSecond()
            return later()
        }
    }

    private func oldBackupTransaction(in places: OtherFilesLocations) throws -> DownloadedAudioUsage.Entry {
        try write(".transactions/T1/backup/001-a.mp3", under: places.audiobooks)
        try age(places.audiobooks.appendingPathComponent(".transactions/T1/backup"))
        try age(places.audiobooks.appendingPathComponent(".transactions/T1"))
        return try entry(".transactions/T1", in: places)
    }

    private static let openGate = OtherFilesGate(syncOn: false, importSucceeded: false, accountAvailable: false)

    // 1 (round 2)

    @Test func aFolderCountThatCannotBeReadCountsAsShared() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let book = Audiobook(title: "Solo", folderName: "Solo")
        context.insert(book)
        try context.save()

        #expect(!BookRemovalExecutor.sharesFolder(book, modelContext: context))
        let broken: BookRemovalExecutor.FolderCount = { _, _ in throw CocoaError(.fileReadUnknown) }
        let shared = BookRemovalExecutor.sharesFolder(book, modelContext: context, count: broken)
        #expect(shared)
        #expect(!BookRemovalExecutor.mayDeleteFiles(action: .deleteBook(deleteFiles: true), sharesFolder: shared))
    }

    // 2 (round 2)

    @Test func aRecordThatArrivesMidDeleteKeepsItsOnlyBackup() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-late-record")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        let transaction = try oldBackupTransaction(in: places)
        let container = try makeContainer()
        let context = container.mainContext
        let track = AudioTrack(title: "A", originalFileName: "a.mp3", storedFileName: "001-a.mp3", orderIndex: 0, duration: 1)
        let late = Audiobook(title: "Late", folderName: "Late", isDownloaded: false, tracks: [track])
        context.insert(late)
        try context.save()

        // No record when the evidence is read, one by the time of the decision.
        let removed = try await OtherFilesActions.delete(
            [transaction], modelContext: context, currentBook: { nil }, locations: places,
            fetchBooks: fetchThat(thenReturns: { [late] })
        )
        #expect(removed == 0)
        #expect(exists(places.audiobooks.appendingPathComponent(".transactions/T1/backup/001-a.mp3")))

        let statuses = try await OtherFilesActions.statuses(
            for: [transaction], modelContext: context, currentBook: { nil }, locations: places,
            fetchBooks: fetchThat(thenReturns: { [late] })
        )
        guard case .belongsTo(let restore)? = statuses[transaction.id] else {
            Issue.record("expected Belongs to, got \(String(describing: statuses[transaction.id]))")
            return
        }
        #expect(restore.bookID == late.id)
    }

    @Test func aLateRecordWhoseFolderHasFilesLeavesTheBackupDeletable() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-late-occupied")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        let transaction = try oldBackupTransaction(in: places)
        try write("Late/001-a.mp3", under: places.audiobooks)
        let container = try makeContainer()
        let context = container.mainContext
        let track = AudioTrack(title: "A", originalFileName: "a.mp3", storedFileName: "001-a.mp3", orderIndex: 0, duration: 1)
        let late = Audiobook(title: "Late", folderName: "Late", tracks: [track])
        context.insert(late)
        try context.save()

        // The decision step looks at the new folder itself: it has files, so the backup is a spare.
        let statuses = try await OtherFilesActions.statuses(
            for: [transaction], modelContext: context, currentBook: { nil }, locations: places,
            fetchBooks: fetchThat(thenReturns: { [late] })
        )
        #expect(statuses[transaction.id] == .deletable)
    }

    // 3 (round 2)

    @Test func anUnreadableAudiobookshelfManifestClaimsEveryStagingEntry() async throws {
        for sealed in [false, true] {
            let root = try TestAudio.makeTempDirectory("other-files-abs-manifest")
            let places = locations(root)
            try write("JOB/0.mp3", under: places.absDownloads)
            try age(places.absDownloads.appendingPathComponent("JOB"))
            try write("broken.json", under: places.absDownloads)
            let manifest = places.absDownloads.appendingPathComponent("broken.json")
            if sealed {
                try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: manifest.path)
            } else {
                try Data("not json".utf8).write(to: manifest)
            }
            defer {
                try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: manifest.path)
                try? FileManager.default.removeItem(at: root)
            }
            let job = try entry("JOB", in: places)
            let container = try makeContainer()
            let context = container.mainContext

            let removed = try await OtherFilesActions.delete(
                [job], modelContext: context, currentBook: { nil }, locations: places
            )
            #expect(removed == 0, "sealed: \(sealed)")
            #expect(exists(places.absDownloads.appendingPathComponent("JOB/0.mp3")), "sealed: \(sealed)")
        }
    }

    @Test func anUnreadableFreeBookManifestKeepsEveryLeftoverFolder() async throws {
        for legacy in [false, true] {
            let root = try TestAudio.makeTempDirectory("other-files-free-manifest")
            defer { try? FileManager.default.removeItem(at: root) }
            let places = locations(root)
            try write("Leftover/001-a.mp3", under: places.audiobooks)
            try age(places.audiobooks.appendingPathComponent("Leftover"))
            let jobs = legacy ? places.legacyFreeBookJobs : places.libriVoxJobs
            try FileManager.default.createDirectory(
                at: jobs.appendingPathComponent("Manifests"), withIntermediateDirectories: true
            )
            try Data("not json".utf8).write(to: jobs.appendingPathComponent("Manifests/job.json"))
            let leftover = try entry("Leftover", in: places)
            let container = try makeContainer()
            let context = container.mainContext

            let removed = try await OtherFilesActions.delete(
                [leftover], modelContext: context, currentBook: { nil }, locations: places
            )
            #expect(removed == 0, "legacy: \(legacy)")
            #expect(exists(places.audiobooks.appendingPathComponent("Leftover/001-a.mp3")), "legacy: \(legacy)")
        }
    }

    // 4 (round 2)

    @Test func aFreeBookJobThatStartsMidDeleteProtectsEveryLeftoverFolder() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-late-job")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        try write("Leftover/001-a.mp3", under: places.audiobooks)
        try age(places.audiobooks.appendingPathComponent("Leftover"))
        let leftover = try entry("Leftover", in: places)
        let container = try makeContainer()
        let context = container.mainContext

        // The manifest lands after the evidence was read and before the decision.
        let removed = try await OtherFilesActions.delete(
            [leftover], modelContext: context, currentBook: { nil }, locations: places,
            fetchBooks: fetchThat(thenReturns: { [] }, onSecond: {
                try FileManager.default.createDirectory(
                    at: places.libriVoxJobs.appendingPathComponent("Manifests"), withIntermediateDirectories: true
                )
                try Data("{}".utf8).write(to: places.libriVoxJobs.appendingPathComponent("Manifests/new.json"))
            })
        )
        #expect(removed == 0)
        #expect(exists(places.audiobooks.appendingPathComponent("Leftover/001-a.mp3")))
    }

    @Test func theCurrentBookIsReadAfterTheLastSuspension() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-late-player")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        try write("Leftover/001-a.mp3", under: places.audiobooks)
        try age(places.audiobooks.appendingPathComponent("Leftover"))
        let leftover = try entry("Leftover", in: places)
        let container = try makeContainer()
        let context = container.mainContext
        let playing = Audiobook(title: "Playing", folderName: "Leftover")
        var current: Audiobook?

        // Playback starts while the delete is suspended: nothing was playing when it began.
        let removed = try await OtherFilesActions.delete(
            [leftover], modelContext: context, currentBook: { current }, locations: places,
            fetchBooks: fetchThat(thenReturns: { [] }, onSecond: { current = playing })
        )
        #expect(removed == 0)
        #expect(exists(places.audiobooks.appendingPathComponent("Leftover/001-a.mp3")))
    }

    // 5 (round 2)

    @Test func aSubtreeThatCannotBeReadHasNoDate() throws {
        let root = try TestAudio.makeTempDirectory("other-files-unreadable-walk")
        let places = locations(root)
        let book = places.audiobooks.appendingPathComponent("Book")
        try write("001-a.mp3", under: book)
        try write("Sealed/hidden.mp3", under: book)
        try age(book.appendingPathComponent("Sealed"))
        try age(book)
        let readable = try entry("Book", in: places)
        #expect(readable.newestDate != nil)
        #expect(OtherFilesRules.status(
            of: readable, claims: .init(), gate: Self.openGate, restore: nil, now: .now
        ) == .deletable)

        let sealed = book.appendingPathComponent("Sealed")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: sealed.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: sealed.path)
            try? FileManager.default.removeItem(at: root)
        }
        let unreadable = try entry("Book", in: places)
        #expect(unreadable.newestDate == nil)
        #expect(OtherFilesRules.status(
            of: unreadable, claims: .init(), gate: Self.openGate, restore: nil, now: .now
        ) == .inUse)
    }

    // 8 (round 2)

    @Test func anEmptyTrashFolderIsPurgedAndANonEmptyOneIsKept() async throws {
        let root = try TestAudio.makeTempDirectory("other-files-empty-trash")
        defer { try? FileManager.default.removeItem(at: root) }
        let places = locations(root)
        let empty = places.audiobooks.appendingPathComponent("\(OtherFilesRules.trashPrefix)EMPTY", isDirectory: true)
        try FileManager.default.createDirectory(at: empty.appendingPathComponent("0"), withIntermediateDirectories: true)
        let full = places.audiobooks.appendingPathComponent("\(OtherFilesRules.trashPrefix)FULL", isDirectory: true)
        try write("0/001-a.mp3", under: full)
        let usage = DownloadedAudioStorage.scan(audiobooks: places.audiobooks, absDownloads: places.absDownloads)

        await OtherFilesActions.purgeEmptyTrash(in: usage, locations: places)

        #expect(!exists(empty))
        #expect(exists(full.appendingPathComponent("0/001-a.mp3")))
    }

    // 5

    @Test func anAccountChangeClearsTheImportFlag() {
        let status = CloudKitImportStatus.shared
        status.markImportSucceeded()
        #expect(status.importSucceededThisLaunch)
        status.accountDidChange()
        #expect(!status.importSucceededThisLaunch)
    }

    // 6

    @Test func aClosedRowBeginsOnlyOnALeftwardHorizontalDrag() {
        func begins(_ translation: CGPoint, velocity: CGPoint = .zero, open: Bool = false) -> Bool {
            SwipeRowGesture.shouldBegin(translation: translation, velocity: velocity, isOpen: open)
        }
        #expect(begins(CGPoint(x: -20, y: 2)))
        #expect(!begins(CGPoint(x: 20, y: 2)))
        // An open row takes a rightward drag, to close.
        #expect(begins(CGPoint(x: 20, y: 2), open: true))
        // Mostly vertical, either way.
        #expect(!begins(CGPoint(x: -10, y: 30)))
        #expect(!begins(CGPoint(x: -10, y: 30), open: true))
        // Only vertical travel: the velocity must not stand in for the translation.
        #expect(!begins(CGPoint(x: 0, y: 14), velocity: CGPoint(x: -400, y: 10)))
        // No travel yet: the velocity decides.
        #expect(begins(.zero, velocity: CGPoint(x: -400, y: 10)))
        #expect(!begins(.zero, velocity: CGPoint(x: 400, y: 10)))
    }

    @Test func aBareNumberDoesNotNameARow() {
        let staging = DownloadedAudioUsage.Entry(
            root: .absDownloads, name: "JOB", bytes: 1, fileCount: 2, audioFiles: ["0.mp3", "1.mp3"], isDirectory: true
        )
        #expect(OtherFilesRules.displayName(entry: staging, kind: .audiobookshelfStaging, tags: nil) == "Unfinished Audiobookshelf download")
        let leftover = DownloadedAudioUsage.Entry(root: .audiobooks, name: "L", bytes: 1, audioFiles: ["7.mp3"], isDirectory: true)
        #expect(OtherFilesRules.displayName(entry: leftover, kind: .leftoverBook, tags: nil) == "Unknown audio")
        let named = DownloadedAudioUsage.Entry(root: .audiobooks, name: "L", bytes: 1, audioFiles: ["01-Part 2.mp3"], isDirectory: true)
        #expect(OtherFilesRules.displayName(entry: named, kind: .leftoverBook, tags: nil) == "Part 2")
    }
}
