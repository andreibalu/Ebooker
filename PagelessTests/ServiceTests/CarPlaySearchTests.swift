//
//  CarPlaySearchTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

struct CarPlaySearchTests {
    /// Catches ranking regressions where external sources outrank the user's own library
    /// or where LibriVox outranks cached Audiobookshelf items (CarPlay cannot be E2E-driven).
    @Test func ranksLibraryThenABSThenCatalogThenLibriVox() {
        let libraryID = UUID()
        let results = CarPlaySearch.rank(
            query: "dune",
            libraryMatches: [
                .init(id: libraryID, title: "Dune (Library)", subtitle: "Frank Herbert", coverData: nil)
            ],
            libraryABSItemIDs: [],
            libraryCatalogIDs: [],
            audiobookshelf: [
                .init(
                    id: "abs-dune",
                    title: "Dune Messiah",
                    author: "Frank Herbert",
                    subtitle: nil,
                    narrator: nil,
                    seriesNames: ["Dune"],
                    durationSeconds: 3600
                )
            ],
            catalog: [
                .init(id: "cat-dune", title: "Dune Seed", author: "Seed Author", durationSeconds: 1800)
            ],
            librivox: [
                .init(id: "lv-dune", title: "Dune Public", author: "LV Author", durationSeconds: 2400)
            ]
        )

        #expect(results.map(\.source) == [
            .library(id: libraryID),
            .audiobookshelf(itemID: "abs-dune"),
            .catalog(catalogID: "cat-dune"),
            .librivox(id: "lv-dune")
        ])
    }

    /// Catches duplicate rows when an ABS or LibriVox/catalog book is already in the library.
    @Test func collapsesDuplicatesAlreadyInLibrary() {
        let libABS = UUID()
        let libCatalog = UUID()
        let libLV = UUID()

        let results = CarPlaySearch.rank(
            query: "ody",
            libraryMatches: [
                .init(id: libABS, title: "Odyssey (ABS)", subtitle: "Homer", coverData: nil),
                .init(id: libCatalog, title: "Odyssey (Seed)", subtitle: "Homer", coverData: nil),
                .init(id: libLV, title: "Odyssey (LV)", subtitle: "Homer", coverData: nil)
            ],
            libraryABSItemIDs: ["abs-1"],
            libraryCatalogIDs: ["cat-1", "lv-1"],
            audiobookshelf: [
                .init(id: "abs-1", title: "Odyssey", author: "Homer", subtitle: nil, narrator: nil, seriesNames: [], durationSeconds: 1000),
                .init(id: "abs-2", title: "Odyssey Unowned", author: "Homer", subtitle: nil, narrator: nil, seriesNames: [], durationSeconds: 1000)
            ],
            catalog: [
                .init(id: "cat-1", title: "Odyssey", author: "Homer", durationSeconds: 1000)
            ],
            librivox: [
                .init(id: "lv-1", title: "Odyssey", author: "Homer", durationSeconds: 1000),
                .init(id: "lv-2", title: "Odyssey Extra", author: "Homer", durationSeconds: 1000)
            ]
        )

        #expect(results.map(\.source) == [
            .library(id: libABS),
            .library(id: libCatalog),
            .library(id: libLV),
            .audiobookshelf(itemID: "abs-2"),
            .librivox(id: "lv-2")
        ])
    }

    /// Catches multi-word or diacritic-folded queries failing on ABS metadata fields.
    @Test func matchesFoldedMultiWordQueriesOnABSFields() {
        let results = CarPlaySearch.rank(
            query: "café herbert",
            libraryMatches: [],
            libraryABSItemIDs: [],
            libraryCatalogIDs: [],
            audiobookshelf: [
                .init(
                    id: "abs-cafe",
                    title: "The Cafe Chronicles",
                    author: "Frank Herbert",
                    subtitle: nil,
                    narrator: nil,
                    seriesNames: [],
                    durationSeconds: 1200
                )
            ],
            catalog: [],
            librivox: []
        )

        #expect(results.map(\.source) == [.audiobookshelf(itemID: "abs-cafe")])
    }
}
