//
//  BookDetailsEdit.swift
//  Pageless
//

import Foundation
import SwiftData

/// The four fields Edit Book Details changes. `apply(to:)` writes them and returns the values
/// they replaced, so a failed save can put all four back with `restore(to:)`.
struct BookDetailsEdit: Equatable {
    var title: String
    var author: String
    var seriesName: String
    var seriesSequence: String

    init(title: String, author: String, seriesName: String = "", seriesSequence: String = "") {
        self.title = title
        self.author = author
        self.seriesName = seriesName
        self.seriesSequence = seriesSequence
    }

    /// The book's current values.
    init(snapshotOf book: Audiobook) {
        self.init(
            title: book.title,
            author: book.author,
            seriesName: book.seriesName ?? "",
            seriesSequence: book.seriesSequence ?? ""
        )
    }

    /// Writes the edit: an empty title keeps the old one, the author may be empty, and an empty
    /// series name clears the series and its book number. Returns the previous values.
    @discardableResult
    func apply(to book: Audiobook) -> BookDetailsEdit {
        let previous = BookDetailsEdit(snapshotOf: book)
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTitle.isEmpty { book.title = trimmedTitle }
        book.author = author.trimmingCharacters(in: .whitespacesAndNewlines)
        book.seriesName = seriesName
        book.seriesSequence = (book.seriesName == nil) ? nil : seriesSequence
        return previous
    }

    /// Applies the edit and saves; a failed save restores all four fields and rethrows.
    func applyAndSave(to book: Audiobook, in context: ModelContext) throws {
        let previous = apply(to: book)
        do {
            try context.save()
        } catch {
            previous.restore(to: book)
            throw error
        }
    }

    /// Writes the four values back exactly (no empty-title rule), for a failed save.
    func restore(to book: Audiobook) {
        book.title = title
        book.author = author
        book.seriesName = seriesName
        book.seriesSequence = seriesSequence
    }
}
