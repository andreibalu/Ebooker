//
//  ABSSeriesDecodingTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

struct ABSSeriesDecodingTests {
    private func metadata(series: String?) throws -> ABSBookMetadata {
        let seriesField = series.map { ",\"series\":\($0)" } ?? ""
        let json = "{\"title\":\"T\",\"authorName\":\"A\",\"narratorName\":null,\"description\":null\(seriesField)}"
        return try JSONDecoder().decode(ABSBookMetadata.self, from: Data(json.utf8))
    }

    /// `items/<id>?expanded=1` sends an array of `{id, name, sequence}`.
    @Test func expandedItemSendsAnArray() throws {
        let decoded = try metadata(series: "[{\"id\":\"s1\",\"name\":\"Stormlight\",\"sequence\":\"2.5\"},{\"id\":\"s2\",\"name\":\"Cosmere\",\"sequence\":null}]")
        #expect(decoded.series?.entries == [
            ABSSeriesEntry(name: "Stormlight", sequence: "2.5", id: "s1"),
            ABSSeriesEntry(name: "Cosmere", sequence: nil, id: "s2"),
        ])
        #expect(decoded.firstSeries == ABSSeriesEntry(name: "Stormlight", sequence: "2.5", id: "s1"))
    }

    /// A list filtered by `series.<id>` sends one object. Catches decoding only the array shape.
    @Test func seriesFilteredListSendsOneObject() throws {
        let decoded = try metadata(series: "{\"id\":\"s1\",\"name\":\"Dune\",\"sequence\":\"1\"}")
        #expect(decoded.firstSeries == ABSSeriesEntry(name: "Dune", sequence: "1", id: "s1"))
    }

    /// Other list responses carry no `series` at all (only the `seriesName` string).
    @Test func missingOrNullSeriesIsNil() throws {
        #expect(try metadata(series: nil).series == nil)
        #expect(try metadata(series: "null").series == nil)
        #expect(try metadata(series: nil).firstSeries == nil)
    }

    /// Catches an odd shape failing the whole page: every one of these must still decode the book.
    @Test func oddShapesNeverFailTheMetadata() throws {
        for odd in ["\"Dune #1\"", "5", "true", "[]", "{}", "[1, \"x\", null]", "{\"name\":5}", "{\"name\":\"  \"}"] {
            let decoded = try metadata(series: odd)
            #expect(decoded.title == "T")
            #expect(decoded.firstSeries == nil, "series \(odd) should give no usable entry")
        }
    }

    /// One unusable element must not hide the usable ones after it, and a numeric sequence keeps its value.
    @Test func skipsBadElementsAndAcceptsNumericSequence() throws {
        let decoded = try metadata(series: "[7, {\"name\":\"Good\",\"sequence\":3}, {\"name\":\"Half\",\"sequence\":1.5}]")
        #expect(decoded.series?.entries == [
            ABSSeriesEntry(name: "Good", sequence: "3"),
            ABSSeriesEntry(name: "Half", sequence: "1.5"),
        ])
    }

    /// Catches a series link to nowhere: a blank, missing or non-string id leaves the name usable
    /// with no id.
    @Test func unusableSeriesIDKeepsTheNameAndDropsTheID() throws {
        let decoded = try metadata(series: "[{\"id\":\"  \",\"name\":\"Blank\"}, {\"id\":7,\"name\":\"Number\"}, {\"name\":\"Missing\"}, {\"id\":\" s9 \",\"name\":\"Padded\"}]")
        #expect(decoded.series?.entries.map(\.name) == ["Blank", "Number", "Missing", "Padded"])
        #expect(decoded.series?.entries.map(\.id) == [nil, nil, nil, "s9"])
    }

    private func item(series: String) throws -> ABSLibraryItem {
        let json = "{\"id\":\"i1\",\"libraryId\":\"l1\",\"mediaType\":\"book\",\"media\":{\"metadata\":{\"title\":\"T\",\"series\":\(series)},\"duration\":10}}"
        return try JSONDecoder().decode(ABSLibraryItem.self, from: Data(json.utf8))
    }

    /// Catches a series page's book number landing on a different series: a book in two series
    /// (first "Dune", opened from "Cosmere") must not take Cosmere's number for Dune.
    @MainActor
    @Test func groupSequenceFillsOnlyTheSeriesItBelongsTo() throws {
        let noNumber = "[{\"name\":\"Dune\",\"sequence\":null}]"
        let other = Audiobook(title: "T", folderName: "a")
        AudiobookshelfLibraryService.fillSeries(of: other, from: try item(series: noNumber),
                                                fallbackSequence: "7", fallbackSeriesName: "Cosmere")
        #expect(other.seriesName == "Dune" && other.seriesSequence == nil)

        let same = Audiobook(title: "T", folderName: "b")
        AudiobookshelfLibraryService.fillSeries(of: same, from: try item(series: noNumber),
                                                fallbackSequence: "7", fallbackSeriesName: " dune ")
        #expect(same.seriesName == "Dune" && same.seriesSequence == "7")

        let ungrouped = Audiobook(title: "T", folderName: "c")
        AudiobookshelfLibraryService.fillSeries(of: ungrouped, from: try item(series: noNumber), fallbackSequence: "7")
        #expect(ungrouped.seriesSequence == nil)

        let own = Audiobook(title: "T", folderName: "d")
        AudiobookshelfLibraryService.fillSeries(of: own, from: try item(series: "[{\"name\":\"Dune\",\"sequence\":\"2\"}]"),
                                                fallbackSequence: "7", fallbackSeriesName: "Dune")
        #expect(own.seriesSequence == "2")
    }
}
