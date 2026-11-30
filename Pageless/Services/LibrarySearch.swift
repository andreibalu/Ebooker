//
//  LibrarySearch.swift
//  Pageless
//

import Foundation

/// Book search over the Library tab's visible books: the pure rules, no view.
enum LibrarySearch {
    static let recentLimit = 20

    /// A book matches when every query word (folded like moment search) is part of its title,
    /// author, series name or a list name. Ranked title starts with the first word, then title
    /// contains it, then the rest; ties by recently played, then id. An empty query returns up to
    /// `recentLimit` recently played books.
    static func results(query: String, in books: [Audiobook]) -> [Audiobook] {
        let words = MomentSearch.words(query)
        guard !words.isEmpty else {
            return Array(books.sorted(by: moreRecent).prefix(recentLimit))
        }
        var ranked: [(book: Audiobook, tier: Int)] = []
        for book in books {
            let title = MomentSearch.fold(book.title)
            let fields = [title, MomentSearch.fold(book.author)]
                + [book.seriesName].compactMap { $0 }.map(MomentSearch.fold)
                + book.listNames.map(MomentSearch.fold)
            guard words.allSatisfy({ word in fields.contains { $0.contains(word) } }) else { continue }
            let tier = title.hasPrefix(words[0]) ? 0 : (title.contains(words[0]) ? 1 : 2)
            ranked.append((book, tier))
        }
        return ranked.sorted { lhs, rhs in
            lhs.tier != rhs.tier ? lhs.tier < rhs.tier : moreRecent(lhs.book, rhs.book)
        }.map(\.book)
    }

    private static func recencyKey(_ book: Audiobook) -> Date { book.lastPlayedAt ?? book.createdAt }

    private static func moreRecent(_ lhs: Audiobook, _ rhs: Audiobook) -> Bool {
        let left = recencyKey(lhs), right = recencyKey(rhs)
        return left != right ? left > right : lhs.id.uuidString < rhs.id.uuidString
    }
}
