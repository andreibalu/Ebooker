//
//  ImportSelectionExpanderTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

struct ImportSelectionExpanderTests {
    private func makeTree(_ files: [String], directories: [String] = []) throws -> URL {
        let root = try TestAudio.makeTempDirectory("expander")
        for directory in directories {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(directory, isDirectory: true),
                withIntermediateDirectories: true
            )
        }
        for file in files {
            let url = root.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: url)
        }
        return root
    }

    private func relativePaths(_ expansion: ImportExpansion, under root: URL) -> [String] {
        expansion.candidates.map { $0.sortComponents.dropFirst().joined(separator: "/") }
    }

    @Test func nestedDiscsSortNaturallyAndJunkIsDropped() throws {
        let root = try makeTree([
            "Disc 2/10.mp3", "Disc 2/01.mp3", "Disc 1/01.mp3", "Disc 2/9.mp3",
            ".DS_Store", "Disc 1/.DS_Store", "Disc 1/._01.mp3",
            "__MACOSX/Disc 1/._01.mp3", "notes.txt", "Disc 1/cover.jpg", ".hidden/05.mp3",
        ])
        defer { try? FileManager.default.removeItem(at: root) }

        let expansion = try ImportSelectionExpander.expand([root])

        #expect(relativePaths(expansion, under: root) == [
            "Disc 1/01.mp3", "Disc 2/01.mp3", "Disc 2/9.mp3", "Disc 2/10.mp3",
        ])
        #expect(expansion.folderName == root.lastPathComponent)
        #expect(expansion.candidates.allSatisfy { $0.fromFolder })
        #expect(expansion.candidates.map(\.subfolder) == [["Disc 1"], ["Disc 2"], ["Disc 2"], ["Disc 2"]])
    }

    @Test func chapterTwoPrecedesChapterTen() throws {
        let root = try makeTree(["Chapter 10.mp3", "Chapter 2.mp3", "Chapter 1.m4a"])
        defer { try? FileManager.default.removeItem(at: root) }

        let expansion = try ImportSelectionExpander.expand([root])

        #expect(relativePaths(expansion, under: root) == ["Chapter 1.m4a", "Chapter 2.mp3", "Chapter 10.mp3"])
    }

    @Test func m4bAndWavCountAsAudio() throws {
        let root = try makeTree(["Book.m4b", "a.wav", "b.aac", "c.flac", "d.zip", "e.pdf"])
        defer { try? FileManager.default.removeItem(at: root) }

        let names = try ImportSelectionExpander.expand([root]).candidates.map(\.url.lastPathComponent)

        #expect(names == ["a.wav", "b.aac", "Book.m4b", "c.flac"])
    }

    @Test func iCloudPlaceholderMapsToRealFileName() throws {
        let root = try makeTree([".Chapter 3.mp3.icloud", "Chapter 1.mp3", "..hidden.mp3.icloud"])
        defer { try? FileManager.default.removeItem(at: root) }

        let expansion = try ImportSelectionExpander.expand([root])

        #expect(expansion.candidates.map(\.url.lastPathComponent) == ["Chapter 1.mp3", "Chapter 3.mp3"])
        // The URL names the real file, not the placeholder, so a coordinated read downloads it.
        #expect(expansion.candidates[1].url == root.appendingPathComponent("Chapter 3.mp3"))
    }

    @Test func realFileWinsOverItsOwnPlaceholder() throws {
        let root = try makeTree(["Chapter 3.mp3", ".Chapter 3.mp3.icloud"])
        defer { try? FileManager.default.removeItem(at: root) }

        #expect(try ImportSelectionExpander.expand([root]).candidates.count == 1)
    }

    @Test func severalItemsFollowTopLevelNaturalOrder() throws {
        let root = try makeTree(["Part 10/01.mp3", "Part 2/01.mp3", "Part 3.mp3", "Intro.mp3"])
        defer { try? FileManager.default.removeItem(at: root) }
        let urls = [
            root.appendingPathComponent("Part 10"),
            root.appendingPathComponent("Part 3.mp3"),
            root.appendingPathComponent("Part 2"),
            root.appendingPathComponent("Intro.mp3"),
        ]

        let expansion = try ImportSelectionExpander.expand(urls)

        #expect(expansion.candidates.map { $0.sortComponents.joined(separator: "/") } == [
            "Intro.mp3", "Part 2/01.mp3", "Part 3.mp3", "Part 10/01.mp3",
        ])
        #expect(expansion.folderName == nil)
        #expect(expansion.folderCount == 2)
        #expect(expansion.candidates.map(\.fromFolder) == [false, true, false, true])
    }

    @Test func pickedFilesAreNotFilteredByExtension() throws {
        let root = try makeTree(["book.aax"])
        defer { try? FileManager.default.removeItem(at: root) }

        let expansion = try ImportSelectionExpander.expand([root.appendingPathComponent("book.aax")])

        #expect(expansion.candidates.count == 1)
        #expect(expansion.candidates[0].fromFolder == false)
        #expect(expansion.folderName == nil)
    }

    @Test func capAllowsFiveHundredAndRejectsMore() throws {
        let allowed = try makeTree((1...500).map { "\($0).mp3" })
        let rejected = try makeTree((1...501).map { "\($0).mp3" })
        defer {
            try? FileManager.default.removeItem(at: allowed)
            try? FileManager.default.removeItem(at: rejected)
        }

        #expect(try ImportSelectionExpander.expand([allowed]).candidates.count == 500)
        do {
            _ = try ImportSelectionExpander.expand([rejected])
            Issue.record("Expected tooManyFiles")
        } catch LibraryImportError.tooManyFiles(let limit) {
            #expect(limit == 500)
        }
    }

    @Test func emptyAndJunkOnlyFoldersThrowNoAudioFiles() throws {
        let empty = try makeTree([], directories: ["Disc 1"])
        let junk = try makeTree([".DS_Store", "readme.txt", "__MACOSX/x.mp3"])
        defer {
            try? FileManager.default.removeItem(at: empty)
            try? FileManager.default.removeItem(at: junk)
        }

        for folder in [empty, junk] {
            do {
                _ = try ImportSelectionExpander.expand([folder])
                Issue.record("Expected noAudioFiles")
            } catch LibraryImportError.noAudioFiles {
                // Expected.
            }
        }
    }

    @Test func missingFolderThrowsCouldNotRead() throws {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("no-such-\(UUID().uuidString)", isDirectory: true)
        // A directory URL that can't be listed is a read failure, not "no audio".
        let url = URL(fileURLWithPath: missing.path, isDirectory: true)
        do {
            _ = try ImportSelectionExpander.expand([url])
            Issue.record("Expected an error")
        } catch LibraryImportError.couldNotReadFile {
            // Expected.
        }
    }

    // MARK: - Duplicate titles

    @Test func duplicateTitlesGetTheirSubfolderPrefix() {
        let titles = ["01", "01", "10"]
        let subfolders = [["Disc 1"], ["Disc 2"], ["Disc 2"]]

        #expect(ImportSelectionExpander.disambiguatedTitles(titles, subfolders: subfolders)
            == ["Disc 1 · 01", "Disc 2 · 01", "Disc 2 · 10"])
    }

    @Test func rootLevelTracksKeepTheirTitleWhenOthersArePrefixed() {
        let titles = ["Intro", "01", "01"]
        let subfolders: [[String]] = [[], ["Disc 1"], ["Disc 2"]]

        #expect(ImportSelectionExpander.disambiguatedTitles(titles, subfolders: subfolders)
            == ["Intro", "Disc 1 · 01", "Disc 2 · 01"])
    }

    @Test func uniqueTitlesAreLeftAlone() {
        let titles = ["One", "Two"]

        #expect(ImportSelectionExpander.disambiguatedTitles(titles, subfolders: [["Disc 1"], ["Disc 2"]]) == titles)
    }

    @Test func duplicateCheckIgnoresCaseAndSurroundingSpace() {
        let result = ImportSelectionExpander.disambiguatedTitles(
            ["Chapter 1", " chapter 1 "],
            subfolders: [["A"], ["B"]]
        )

        #expect(result == ["A · Chapter 1", "B ·  chapter 1 "])
    }
}
