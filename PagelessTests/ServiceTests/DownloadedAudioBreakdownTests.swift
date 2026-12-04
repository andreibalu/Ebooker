//
//  DownloadedAudioBreakdownTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// Settings → Downloaded audio lists which books make up the total. The ways it can go wrong,
/// written before the code:
/// 1. A book's `Audiobooks/<folderName>` folder lands on the wrong book, or on none.
/// 2. An in-flight Audiobookshelf download (`ABSDownloads/<jobID>/` plus its `<bookID>.json`
///    manifest) shows as "Other files" instead of under its book, or isn't marked as downloading.
/// 3. A book with both a finished folder and staging files shows twice.
/// 4. A folder or stray file nothing claims is dropped, so the rows no longer add up to the header.
/// 5. Staging for a book that no longer exists is credited to nobody and vanishes.
/// 6. The scan sizes folders differently from the total, so rows and header disagree.
/// 7. A failed Audiobookshelf job (manifest and partial files kept until retry) reads "Downloading".
/// 8. Two records sharing a folder credit it to whichever the fetch returned first, so the row
///    flips between visits or shows a hidden duplicate.
/// The E2E suite only sees the total and one row, so it misses 1–5 with several books.
struct DownloadedAudioBreakdownTests {
    private typealias Usage = DownloadedAudioUsage
    private typealias Row = DownloadedAudioBreakdown.Row

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    private static let books = [
        DownloadedAudioBreakdown.BookRef(id: id(1), folderName: "Imported-Book"),
        DownloadedAudioBreakdown.BookRef(id: id(2), folderName: "LibriVox-Book"),
        DownloadedAudioBreakdown.BookRef(id: id(3), folderName: "ABS-Book"),
    ]

    @Test func folderNameMatchesItsBookAndRowsSortLargestFirst() {
        let usage = Usage(entries: [
            .init(root: .audiobooks, name: "Imported-Book", bytes: 100),
            .init(root: .audiobooks, name: "LibriVox-Book", bytes: 300),
        ], absOwners: [:])

        let breakdown = DownloadedAudioBreakdown.attribute(usage, books: Self.books)

        #expect(breakdown.rows == [
            Row(owner: .book(Self.id(2)), bytes: 300, isDownloading: false),
            Row(owner: .book(Self.id(1)), bytes: 100, isDownloading: false),
        ])
        #expect(breakdown.totalBytes == 400)
    }

    @Test func audiobookshelfStagingAndManifestBelongToTheDownloadingBook() {
        let jobID = Self.id(90).uuidString
        let usage = Usage(entries: [
            .init(root: .absDownloads, name: jobID, bytes: 500),
            .init(root: .absDownloads, name: "\(Self.id(3).uuidString).json", bytes: 2),
        ], absOwners: [jobID: Self.id(3), "\(Self.id(3).uuidString).json": Self.id(3)])

        let breakdown = DownloadedAudioBreakdown.attribute(usage, books: Self.books)

        #expect(breakdown.rows == [Row(owner: .book(Self.id(3)), bytes: 502, isDownloading: true)])
    }

    @Test func aFailedAudiobookshelfJobStaysWithItsBookButIsNotDownloading() {
        let jobID = Self.id(92).uuidString
        let manifest = "\(Self.id(3).uuidString).json"
        let usage = Usage(
            entries: [
                .init(root: .absDownloads, name: jobID, bytes: 70),
                .init(root: .absDownloads, name: manifest, bytes: 2),
            ],
            absOwners: [jobID: Self.id(3), manifest: Self.id(3)],
            absFailed: [jobID, manifest]
        )

        let breakdown = DownloadedAudioBreakdown.attribute(usage, books: Self.books)

        #expect(breakdown.rows == [Row(owner: .book(Self.id(3)), bytes: 72, isDownloading: false)])
    }

    @Test func aSharedFolderGoesToTheActiveBookWhateverTheFetchOrder() {
        let hidden = DownloadedAudioBreakdown.BookRef(id: Self.id(4), folderName: "Shared", isInActiveLibrary: false)
        let active = DownloadedAudioBreakdown.BookRef(id: Self.id(5), folderName: "Shared")
        let usage = Usage(entries: [.init(root: .audiobooks, name: "Shared", bytes: 10)], absOwners: [:])

        for books in [[hidden, active], [active, hidden]] {
            let breakdown = DownloadedAudioBreakdown.attribute(usage, books: books)
            #expect(breakdown.rows == [Row(owner: .book(Self.id(5)), bytes: 10, isDownloading: false)])
        }
    }

    @Test func aBookWithFilesAndStagingShowsOnceAsDownloading() {
        let jobID = Self.id(91).uuidString
        let usage = Usage(entries: [
            .init(root: .audiobooks, name: "ABS-Book", bytes: 40),
            .init(root: .absDownloads, name: jobID, bytes: 60),
        ], absOwners: [jobID: Self.id(3)])

        let breakdown = DownloadedAudioBreakdown.attribute(usage, books: Self.books)

        #expect(breakdown.rows == [Row(owner: .book(Self.id(3)), bytes: 100, isDownloading: true)])
    }

    @Test func unclaimedFoldersFilesAndOrphanStagingGoToOneOtherRowLast() {
        let orphanJob = Self.id(92).uuidString
        let usage = Usage(entries: [
            .init(root: .audiobooks, name: "Imported-Book", bytes: 10),
            .init(root: .audiobooks, name: "Deleted-Book", bytes: 700),
            .init(root: .audiobooks, name: ".transactions", bytes: 5),
            .init(root: .absDownloads, name: "stray.bin", bytes: 20),
            // A job whose book was deleted: its owner is known but the book is gone.
            .init(root: .absDownloads, name: orphanJob, bytes: 30),
        ], absOwners: [orphanJob: Self.id(77)])

        let breakdown = DownloadedAudioBreakdown.attribute(usage, books: Self.books)

        // "Other" is the largest here but still sits last, after every book.
        #expect(breakdown.rows == [
            Row(owner: .book(Self.id(1)), bytes: 10, isDownloading: false),
            Row(owner: .other, bytes: 755, isDownloading: false),
        ])
        #expect(breakdown.rows.reduce(0) { $0 + $1.bytes } == breakdown.totalBytes)
        #expect(breakdown.totalBytes == usage.totalBytes)
    }

    @Test func emptyFoldersAddNoRows() {
        let usage = Usage(entries: [
            .init(root: .audiobooks, name: "Imported-Book", bytes: 0),
            .init(root: .audiobooks, name: "Unknown", bytes: 0),
        ], absOwners: [:])

        let breakdown = DownloadedAudioBreakdown.attribute(usage, books: Self.books)

        #expect(breakdown.rows.isEmpty)
        #expect(breakdown.totalBytes == 0)
    }

    /// The real scan: sizes each top-level entry with the total's keys, reads the Audiobookshelf
    /// manifests for owners, and its rows add up to `totalBytes(in:)` byte for byte.
    @Test func scanOfRealFoldersAddsUpToTheTotal() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("DownloadedAudioBreakdownTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let audiobooks = root.appendingPathComponent("Audiobooks", isDirectory: true)
        let abs = root.appendingPathComponent("ABSDownloads", isDirectory: true)
        let bookFolder = audiobooks.appendingPathComponent("Imported-Book", isDirectory: true)
        let job = ABSDownloadJob(
            id: Self.id(93), bookID: Self.id(3), title: "ABS Book",
            server: URL(string: "https://abs.example")!, username: nil,
            tracks: [.init(id: Self.id(94), url: URL(string: "https://abs.example/a.m4b")!, name: "0.m4b")]
        )
        let staging = abs.appendingPathComponent(job.id.uuidString, isDirectory: true)
        for folder in [bookFolder, staging] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data(count: 120_000).write(to: bookFolder.appendingPathComponent("0.mp3"))
        try Data(count: 50_000).write(to: bookFolder.appendingPathComponent("1.mp3"))
        try Data(count: 80_000).write(to: staging.appendingPathComponent("0.m4b"))
        try JSONEncoder().encode(job).write(to: abs.appendingPathComponent("\(job.bookID.uuidString).json"))
        try Data(count: 9_000).write(to: abs.appendingPathComponent("stray.bin"))

        let usage = DownloadedAudioStorage.scan(audiobooks: audiobooks, absDownloads: abs)
        let breakdown = DownloadedAudioBreakdown.attribute(usage, books: Self.books)

        #expect(usage.totalBytes == DownloadedAudioStorage.totalBytes(in: [audiobooks, abs]))
        #expect(breakdown.totalBytes == usage.totalBytes)
        #expect(breakdown.rows.reduce(0) { $0 + $1.bytes } == usage.totalBytes)
        #expect(breakdown.rows.map(\.owner) == [.book(Self.id(1)), .book(Self.id(3)), .other])
        #expect(breakdown.rows[1].isDownloading)
        #expect(breakdown.rows[0].bytes >= 170_000)
    }
}
