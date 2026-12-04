#if DEBUG
import AVFoundation
import CryptoKit
import Foundation
import SwiftData

/// `-e2e-downloaded-audio`: real files in Application Support plus the records that do and don't
/// claim them, so Settings → Downloaded audio → Other files has every kind of entry on screen.
/// Slice 13. Lives beside `E2EFixtures` because that file is already large; `E2EFixtures` calls
/// `seedFiles()`, `seedRecords(_:)` and `launchHook()` and nothing else reaches in.
///
/// Every id is a fixed UUID so a test can find an entry on disk (`e2e/support/downloaded-audio.ts`
/// holds the same values; keep the two in step).
///
/// | Entry | Where | What the page should do |
/// | --- | --- | --- |
/// | `Leftover` | `Audiobooks/<id>/` | no record; one m4a tagged album "Leftover Saga"; 3 days old → deletable |
/// | `OldBackup` | `Audiobooks/.transactions/<id>/backup/` | matches no record; 3 days old → deletable "Unfinished library change" |
/// | `RestoreBackup` | `.transactions/<id>/backup/` | holds `E2E Restore Book`'s two files, its folder is empty → Restore, no delete, "Restore Part One" |
/// | `FreshBackup` | `.transactions/<id>/backup/` | old-dated files moved in just now (the transaction folder is new) → "In use", "Fresh Backup Chapter" |
/// | `E2E Twin One` / `Two` | `Audiobooks/E2E-Twin-Folder/` | two records, one folder → deleting one record keeps the files |
/// | `ClaimedDestination` | `Audiobooks/<id>/` | no record, but a finalizing LibriVox job's destination → claimed, never deletable |
/// | `AbandonedABS` | `ABSDownloads/<id>/` | `0.mp3`, `1.mp3` as the real download names them; no manifest, no book → deletable |
/// | `DownloadJobs/` | `DownloadJobs/Manifests`, `Staging` | the finalizing job's manifest and staged copy → "Free book download in progress", never deletable |
/// | books | `E2E The Listening Book` (own), `E2E LibriVox Book`, `E2E Audiobookshelf Book` | one of each source, files on disk |
///
/// `-e2e-downloaded-audio-sync-waiting` stands in for sync on before the first CloudKit import: it
/// skips the import marker, so a launch with `-e2e-icloud-account -iCloudSyncEnabled YES` keeps
/// the page's deletes off ("Waiting for iCloud…"). Without it, a sync-on launch also counts as
/// imported, so a test can compare the two.
@MainActor
enum E2EDownloadedAudioFixtures {
    static var enabled: Bool {
        E2EFixtures.enabled && ProcessInfo.processInfo.arguments.contains("-e2e-downloaded-audio")
    }

    static var syncWaiting: Bool {
        enabled && ProcessInfo.processInfo.arguments.contains("-e2e-downloaded-audio-sync-waiting")
    }

    enum ID {
        static let leftover = "E2E0DA01-0000-4000-8000-000000000001"
        static let oldBackup = "E2E0DA02-0000-4000-8000-000000000002"
        static let labelledBackup = "E2E0DA05-0000-4000-8000-000000000005"
        static let restoreBackup = "E2E0DA03-0000-4000-8000-000000000003"
        static let freshBackup = "E2E0DA04-0000-4000-8000-000000000004"
        static let claimedDestination = "E2E0DA06-0000-4000-8000-000000000006"
        static let abandonedABS = "E2E0DA07-0000-4000-8000-000000000007"
        static let finalizingAttempt = UUID(uuidString: "E2E0DA08-0000-4000-8000-000000000008")!
        static let finalizingStaging = "E2E0DA09-0000-4000-8000-000000000009"
    }

    /// How old the "old" entries are. Past the page's 24 hour recency window with room to spare.
    private static let oldAge: TimeInterval = 3 * 86_400

    /// Runs every launch with the flag: a sync-on launch counts as imported unless the test asks
    /// for the wait, because fixture launches never talk to CloudKit.
    static func launchHook() {
        guard enabled, !syncWaiting else { return }
        CloudKitImportStatus.shared.markImportSucceeded()
    }

    // MARK: - Files

    /// Empties every download root first: files an earlier test run left behind would show up as
    /// recent leftovers and change the totals. Runs before the standard fixture book is written.
    static func resetRoots() throws {
        let fileManager = FileManager.default
        let support = try applicationSupport()
        for name in ["Audiobooks", "ABSDownloads", "DownloadJobs", "LegacyFreeBookDownloadJobs"] {
            let url = support.appendingPathComponent(name, isDirectory: true)
            if fileManager.fileExists(atPath: url.path) { try fileManager.removeItem(at: url) }
        }
    }

    /// The entries no record owns, written on first seeding only.
    static func seedFiles() throws {
        let fileManager = FileManager.default
        let support = try applicationSupport()
        let audiobooks = LibraryMutationTransaction.defaultAudiobooksRoot()
        let transactions = audiobooks.appendingPathComponent(".transactions", isDirectory: true)

        // A leftover book folder: no record, one tagged audio file.
        let leftover = audiobooks.appendingPathComponent(ID.leftover, isDirectory: true)
        try fileManager.createDirectory(at: leftover, withIntermediateDirectories: true)
        try taggedM4A(album: "Leftover Saga", artist: "Leftover Narrator")
            .write(to: leftover.appendingPathComponent("001-leftover-saga.m4a"))
        try age(leftover)

        // A backup no book matches.
        let oldBackup = transactions.appendingPathComponent(ID.oldBackup, isDirectory: true)
        try writeBackup(oldBackup, files: [("001-Orphan_Backup_Chapter.wav", 30), ("002-Orphan_Backup_Chapter_Two.wav", 30)])
        try age(oldBackup)

        // A backup with nothing to name it by (no audio file): the row reads as its kind.
        let labelled = transactions.appendingPathComponent(ID.labelledBackup, isDirectory: true)
        try writeBackup(labelled, files: [])
        try Data(repeating: 1, count: 40_000).write(to: labelled.appendingPathComponent("backup/notes.dat"))
        try age(labelled)

        // A backup holding `E2E Restore Book`'s files, whose folder is empty.
        let restoreBackup = transactions.appendingPathComponent(ID.restoreBackup, isDirectory: true)
        try writeBackup(restoreBackup, files: restoreFiles)
        try age(restoreBackup)
        try fileManager.createDirectory(
            at: audiobooks.appendingPathComponent(restoreFolder, isDirectory: true),
            withIntermediateDirectories: true
        )

        // A backup moved just now, holding old-dated files: `moveItem` keeps the files' dates, and
        // only the transaction folder's own creation date says it is new. Not aged on purpose.
        let freshBackup = transactions.appendingPathComponent(ID.freshBackup, isDirectory: true)
        try writeBackup(freshBackup, files: [("001-Fresh_Backup_Chapter.wav", 20)])
        try age(freshBackup.appendingPathComponent("backup", isDirectory: true))

        // The destination of a finalizing LibriVox job: no record yet, claimed by the manifest.
        let destination = audiobooks.appendingPathComponent(ID.claimedDestination, isDirectory: true)
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let claimedAudio = try taggedM4A(album: "Claimed Saga", artist: "Claimed Narrator")
        try claimedAudio.write(to: destination.appendingPathComponent("001-claimed-saga.m4a"))
        try age(destination)
        try seedFinalizingJob(under: support, audio: claimedAudio)

        // Abandoned Audiobookshelf staging: no manifest, no book.
        let staging = support.appendingPathComponent("ABSDownloads/\(ID.abandonedABS)", isDirectory: true)
        try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
        for index in 0..<2 {
            try Data(repeating: 7, count: 150_000).write(to: staging.appendingPathComponent("\(index).mp3"))
        }
        try age(staging)
    }

    private static let restoreFolder = "E2E-Restore-Book"
    private static let restoreFiles: [(name: String, seconds: Int)] = [
        ("001-Restore_Part_One.wav", 30), ("002-Restore_Part_Two.wav", 30),
    ]

    private static func writeBackup(_ transaction: URL, files: [(name: String, seconds: Int)]) throws {
        let backup = transaction.appendingPathComponent("backup", isDirectory: true)
        try FileManager.default.createDirectory(at: backup, withIntermediateDirectories: true)
        for file in files {
            try E2EFixtures.silenceWAV(seconds: file.seconds).write(to: backup.appendingPathComponent(file.name))
        }
    }

    /// A finalizing job: every track staged and checked, the destination named, no book yet. Goes
    /// in the default `DownloadJobs` root, which Downloaded audio counts. Fixture launches run the
    /// scripted coordinator's own store under `E2EFixtures/`, so nothing resumes this job.
    private static func seedFinalizingJob(under support: URL, audio: Data) throws {
        let root = support.appendingPathComponent("DownloadJobs", isDirectory: true)
        let store = LibriVoxDownloadManifestStore(rootURL: root)
        let stagingName = ID.finalizingStaging
        let track = LibriVoxDownloadTrack(
            title: "Claimed Saga", remoteURL: URL(string: "http://127.0.0.1:9/claimed-saga.mp3")!,
            durationSeconds: 2, storedFileName: "001-claimed-saga.m4a", orderIndex: 0
        )
        let digest = SHA256.hash(data: audio).map { String(format: "%02x", $0) }.joined()
        let job = LibriVoxDownloadJob(
            catalogID: "e2e-da-finalizing", attemptID: ID.finalizingAttempt, title: "Claimed Saga",
            target: .fresh, stagingFolderName: stagingName, tracks: [track], completedIndexes: [0],
            phase: .finalizing, lastError: nil, destinationFolderName: ID.claimedDestination,
            fileMetadata: [0: LibriVoxDownloadFileMetadata(byteCount: Int64(audio.count), sha256: digest)]
        )
        try store.save(job)
        let staging = root.appendingPathComponent("Staging/\(stagingName)", isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        // Not an audio file: a staged copy would name its row "Claimed Saga" a second time.
        try Data(repeating: 2, count: 30_000).write(to: staging.appendingPathComponent("001-claimed-saga.part"))
        try age(root)
    }

    // MARK: - Records

    /// The books with files from each source, and the records that share or restore a folder.
    /// `E2E The Listening Book` (own import) is the standard fixture's.
    static func seedRecords(_ context: ModelContext) throws {
        let audiobooks = LibraryMutationTransaction.defaultAudiobooksRoot()

        @discardableResult
        func book(_ title: String, folder: String, files: [(name: String, seconds: Int)], writeFiles: Bool = true,
                  isDownloaded: Bool = true, setUp: (Audiobook) -> Void = { _ in }) throws -> Audiobook {
            let book = Audiobook(title: title, author: "Downloaded Audio Author", folderName: folder,
                                 totalDuration: Double(files.reduce(0) { $0 + $1.seconds }),
                                 isDownloaded: isDownloaded)
            setUp(book)
            context.insert(book)
            let directory = audiobooks.appendingPathComponent(folder, isDirectory: true)
            if writeFiles { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
            for (index, file) in files.enumerated() {
                if writeFiles {
                    try E2EFixtures.silenceWAV(seconds: file.seconds).write(to: directory.appendingPathComponent(file.name))
                }
                let track = AudioTrack(title: "\(title) \(index + 1)", originalFileName: file.name,
                                       storedFileName: file.name, orderIndex: index,
                                       duration: Double(file.seconds), audiobook: book)
                if book.isAudiobookshelfBook {
                    track.remoteURLString = "http://127.0.0.1:9/api/items/e2e-da-abs/file/\(index)"
                }
                context.insert(track)
                book.tracks.append(track)
            }
            return book
        }

        try book("E2E LibriVox Book", folder: "E2E-DA-LibriVox",
                 files: [("001-librivox-a.wav", 40), ("002-librivox-b.wav", 40)]) {
            $0.isFreeBook = true
            $0.catalogId = "e2e-da-librivox"
        }
        try book("E2E Audiobookshelf Book", folder: "E2E-DA-ABS",
                 files: [("0.wav", 40), ("1.wav", 40)]) {
            $0.absItemID = "e2e-da-abs"
        }
        // The folder is empty; `restoreBackup` holds the files.
        try book("E2E Restore Book", folder: restoreFolder, files: restoreFiles, writeFiles: false, isDownloaded: false)
        // Two records, one folder: the case a delete must not take the other record's audio in.
        for title in ["E2E Twin One", "E2E Twin Two"] {
            try book(title, folder: "E2E-Twin-Folder", files: [("001-twin.wav", 30)], writeFiles: title == "E2E Twin One")
        }
    }

    // MARK: - Helpers

    private static func applicationSupport() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    /// Sets creation and modification dates `oldAge` back on everything under `url` and on `url`
    /// itself, children first so a parent's date isn't touched afterwards.
    private static func age(_ url: URL) throws {
        let date = Date.now.addingTimeInterval(-oldAge)
        var all: [URL] = [url]
        if let enumerator = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil) {
            all += enumerator.compactMap { $0 as? URL }
        }
        for item in all.reversed() {
            try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date],
                                                  ofItemAtPath: item.path)
        }
    }

    /// A two-second silent AAC m4a with an album and an artist tag, which is what the page reads
    /// to name a leftover folder. `AVAudioFile` writes the m4a with a `free` padding box after
    /// `moov`, so the tags replace the encoder's own `udta` inside `moov` and the size difference
    /// moves to `free`: `mdat` keeps its offset and no chunk table needs a rewrite.
    private static func taggedM4A(album: String, artist: String) throws -> Data {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("e2e-\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            let file = try AVAudioFile(forWriting: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 22_050.0, AVNumberOfChannelsKey: 1,
            ])
            let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 22_050, channels: 1, interleaved: false)!
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44_100)!
            buffer.frameLength = buffer.frameCapacity
            try file.write(from: buffer)
        }
        var data = try Data(contentsOf: url)

        func bigEndian(_ value: Int) -> Data {
            var encoded = UInt32(value).bigEndian
            return withUnsafeBytes(of: &encoded) { Data($0) }
        }
        func box(_ type: [UInt8], _ payload: Data) -> Data {
            bigEndian(8 + payload.count) + Data(type) + payload
        }
        func boxes(in data: Data) -> [(type: String, start: Int, size: Int)] {
            var found: [(String, Int, Int)] = []
            var index = 0
            while index + 8 <= data.count {
                let size = data[index..<(index + 4)].reduce(0) { $0 << 8 | Int($1) }
                guard size >= 8 else { break }
                found.append((String(decoding: data[(index + 4)..<(index + 8)], as: UTF8.self), index, size))
                index += size
            }
            return found
        }
        func text(_ key: [UInt8], _ value: String) -> Data {
            box(key, box(Array("data".utf8), Data([0, 0, 0, 1, 0, 0, 0, 0]) + Data(value.utf8)))
        }

        let top = boxes(in: data)
        guard let moovIndex = top.firstIndex(where: { $0.type == "moov" }),
              top.indices.contains(moovIndex + 1), top[moovIndex + 1].type == "free" else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let moov = top[moovIndex], free = top[moovIndex + 1]
        let inner = boxes(in: Data(data[(moov.start + 8)..<(moov.start + moov.size)]))
        guard let oldTags = inner.first(where: { $0.type == "udta" }) else { throw CocoaError(.fileReadCorruptFile) }

        let items = text([0xA9, 0x61, 0x6C, 0x62], album) + text([0xA9, 0x41, 0x52, 0x54], artist)
        let handler = box(Array("hdlr".utf8), Data(count: 8) + Data("mdir".utf8) + Data("appl".utf8) + Data(count: 9))
        let tags = box(Array("udta".utf8),
                       box(Array("meta".utf8), Data(count: 4) + handler + box(Array("ilst".utf8), items)))
        let delta = tags.count - oldTags.size
        guard free.size - delta >= 8 else { throw CocoaError(.fileReadCorruptFile) }

        let oldStart = moov.start + 8 + oldTags.start
        data.replaceSubrange(free.start..<(free.start + 4), with: bigEndian(free.size - delta))
        if delta > 0 {
            data.removeSubrange((free.start + free.size - delta)..<(free.start + free.size))
        } else if delta < 0 {
            data.insert(contentsOf: Data(count: -delta), at: free.start + free.size)
        }
        data.replaceSubrange(oldStart..<(oldStart + oldTags.size), with: tags)
        data.replaceSubrange(moov.start..<(moov.start + 4), with: bigEndian(moov.size + delta))
        return data
    }
}
#endif
