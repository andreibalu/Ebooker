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
            ABSSeriesEntry(name: "Stormlight", sequence: "2.5"),
            ABSSeriesEntry(name: "Cosmere", sequence: nil),
        ])
        #expect(decoded.firstSeries == ABSSeriesEntry(name: "Stormlight", sequence: "2.5"))
    }

    /// A list filtered by `series.<id>` sends one object. Catches decoding only the array shape.
    @Test func seriesFilteredListSendsOneObject() throws {
        let decoded = try metadata(series: "{\"id\":\"s1\",\"name\":\"Dune\",\"sequence\":\"1\"}")
        #expect(decoded.firstSeries == ABSSeriesEntry(name: "Dune", sequence: "1"))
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
}
