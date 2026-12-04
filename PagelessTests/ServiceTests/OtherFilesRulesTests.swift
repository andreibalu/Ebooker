//
//  OtherFilesRulesTests.swift
//  PagelessTests
//

import Foundation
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
