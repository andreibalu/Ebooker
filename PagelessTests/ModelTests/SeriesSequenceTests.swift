//
//  SeriesSequenceTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

struct SeriesSequenceTests {
    private func ordered(_ values: [String?]) -> [String?] {
        values.sorted { SeriesSequence.compare($0, $1) == .orderedAscending }
    }

    /// Catches text ordering of numbers: "10" before "2" and "2.5" after "2" only sort right numerically.
    @Test func numbersOrderNumericallyFractionsIncluded() {
        #expect(ordered(["10", "2.5", "2", "1", "11"]) == ["1", "2", "2.5", "10", "11"])
    }

    /// Catches a book with no number landing before numbered volumes, or two missing numbers not tying.
    @Test func missingSequenceComesAfterPresentAndTiesWithMissing() {
        #expect(SeriesSequence.compare("1", nil) == .orderedAscending)
        #expect(SeriesSequence.compare(" ", "3") == .orderedDescending)
        #expect(SeriesSequence.compare(nil, "") == .orderedSame)
    }

    /// Catches non-numeric labels (a prequel, "Book 10") ordering as plain text.
    @Test func nonNumericTextOrdersNumericallyInsideAndCaseInsensitive() {
        #expect(SeriesSequence.compare("Book 2", "Book 10") == .orderedAscending)
        #expect(SeriesSequence.compare("a", "B") == .orderedAscending)
        #expect(SeriesSequence.compare("A", "a") == .orderedSame)
    }

    /// Catches `ABSBookGroup.readingOrder` drifting from the shared comparator: same sequences
    /// give the same order, then a tie breaks on title.
    @Test func readingOrderFollowsTheSharedComparator() throws {
        let sequences: [String?] = ["10", "2", nil, "2.5", "1", "Prequel", "1.0", ""]
        let books = sequences.enumerated().map { index, sequence in
            "{\"id\":\"b\(index)\",\"libraryId\":\"l\",\"mediaType\":\"book\"\(sequence.map { ",\"sequence\":\"\($0)\"" } ?? ""),"
                + "\"media\":{\"metadata\":{\"title\":\"Title \(index)\",\"authorName\":null,\"narratorName\":null,\"description\":null},"
                + "\"duration\":1,\"audioTracks\":null,\"chapters\":null}}"
        }
        let json = "{\"id\":\"g\",\"name\":\"G\",\"books\":[\(books.joined(separator: ","))]}"
        let group = try JSONDecoder().decode(ABSBookGroup.self, from: Data(json.utf8))
        let actual = group.readingOrder.map(\.sequence)
        let expected = sequences.sorted { lhs, rhs in
            let order = SeriesSequence.compare(lhs, rhs)
            return order == .orderedAscending
        }
        // Compare the sequence order only; ties on equal sequences fall to title, which this
        // data keeps distinct.
        #expect(actual.map { $0 ?? "" }.map { $0.isEmpty ? "" : $0 } == expected.map { $0 ?? "" })
        #expect(actual.prefix(6).compactMap { $0 } == ["1", "1.0", "2", "2.5", "10", "Prequel"])
    }
}
