//
//  LibraryLists.swift
//  Pageless
//

import Foundation
import SwiftData

enum LibraryListError: LocalizedError, Equatable {
    case emptyName
    /// "Up Next" is built in and can't be renamed or deleted.
    case reservedName

    var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a name for the list."
        case .reservedName: "Up Next is built in, so it can't be renamed or deleted."
        }
    }
}

/// The user's lists: names stored as a JSON array on each `Audiobook` (`listNames`), with no list
/// record of their own. A list exists while a visible book carries its name, and Up Next always.
enum LibraryLists {
    static let upNext = "Up Next"
    static let maxNameLength = 40

    /// The storage shape: trimmed, empty names dropped, each capped at `maxNameLength`, a name that
    /// folds to Up Next stored as the literal "Up Next", duplicates (by `MomentSearch.fold`) dropped
    /// with the first spelling kept.
    static func normalized(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for name in names {
            let trimmed = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = MomentSearch.fold(trimmed)
            guard seen.insert(key).inserted else { continue }
            result.append(key == MomentSearch.fold(upNext) ? upNext : trimmed)
        }
        return result
    }

    static func isUpNext(_ name: String) -> Bool {
        MomentSearch.fold(name.trimmingCharacters(in: .whitespacesAndNewlines)) == MomentSearch.fold(upNext)
    }

    /// Up Next first, then every name a visible book carries, A–Z. `visibleBooks` is the Library
    /// tab's set, so a name held only by archived or cloud-only rows doesn't appear.
    static func existingNames(in visibleBooks: [Audiobook]) -> [String] {
        var seen = Set([MomentSearch.fold(upNext)])
        var others: [String] = []
        for book in visibleBooks {
            for name in book.listNames where seen.insert(MomentSearch.fold(name)).inserted {
                others.append(name)
            }
        }
        others.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return [upNext] + others
    }

    /// How many of `books` carry the list.
    static func count(of name: String, in books: [Audiobook]) -> Int {
        books.filter { contains(name, in: $0) }.count
    }

    static func contains(_ name: String, in book: Audiobook) -> Bool {
        let key = MomentSearch.fold(name.trimmingCharacters(in: .whitespacesAndNewlines))
        return book.listNames.contains { MomentSearch.fold($0) == key }
    }

    static func add(_ name: String, to book: Audiobook) {
        guard !contains(name, in: book) else { return }
        book.listNames = book.listNames + [name]
    }

    static func remove(_ name: String, from book: Audiobook) {
        let key = MomentSearch.fold(name.trimmingCharacters(in: .whitespacesAndNewlines))
        book.listNames = book.listNames.filter { MomentSearch.fold($0) != key }
    }

    /// Adds the book when it isn't on the list, removes it when it is. Returns whether it is on it now.
    @discardableResult
    static func toggle(_ name: String, in book: Audiobook) -> Bool {
        if contains(name, in: book) {
            remove(name, from: book)
            return false
        }
        add(name, to: book)
        return true
    }

    /// Renames a list on every book that carries it, archived and cloud-only rows included so the
    /// change syncs, and saves once. A name that already exists merges the two lists (a book on both
    /// keeps one entry, under the existing spelling); a case-only change is a rename. Returns the
    /// spelling the rows now carry. On a failed save every row gets its old
    /// names back and the error is rethrown.
    @discardableResult
    static func rename(_ old: String, to new: String, context: ModelContext) throws -> String {
        let trimmedNew = String(new.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxNameLength))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNew.isEmpty else { throw LibraryListError.emptyName }
        guard !isUpNext(old) else { throw LibraryListError.reservedName }
        let oldKey = MomentSearch.fold(old.trimmingCharacters(in: .whitespacesAndNewlines))
        let newKey = MomentSearch.fold(trimmedNew)
        // Renaming onto another list merges into it under the spelling it already has on any row
        // (archived and cloud-only included), so one list never ends up with two spellings. The
        // typed spelling stands for a case-only rename and for a name nobody carries yet.
        var spelling = newKey == MomentSearch.fold(upNext) ? upNext : trimmedNew
        if newKey != oldKey {
            let existing = try context.fetch(FetchDescriptor<Audiobook>())
                .lazy.flatMap(\.listNames).first { MomentSearch.fold($0) == newKey }
            if let existing { spelling = existing }
        }
        try rewrite(context: context, carrying: oldKey) { names in
            names.map { MomentSearch.fold($0) == oldKey ? spelling : $0 }
        }
        return spelling
    }

    /// Removes a list from every book that carries it (the books stay), saved once, with the same
    /// rollback as `rename`.
    static func delete(_ name: String, context: ModelContext) throws {
        guard !isUpNext(name) else { throw LibraryListError.reservedName }
        let key = MomentSearch.fold(name.trimmingCharacters(in: .whitespacesAndNewlines))
        try rewrite(context: context, carrying: key) { names in
            names.filter { MomentSearch.fold($0) != key }
        }
    }

    private static func rewrite(
        context: ModelContext,
        carrying key: String,
        transform: ([String]) -> [String]
    ) throws {
        let affected = try context.fetch(FetchDescriptor<Audiobook>()).filter { book in
            book.listNames.contains { MomentSearch.fold($0) == key }
        }
        guard !affected.isEmpty else { return }
        let previous = affected.map { ($0, $0.listNames) }
        for book in affected { book.listNames = transform(book.listNames) }
        do {
            try context.save()
        } catch {
            for (book, names) in previous { book.listNames = names }
            throw error
        }
    }

    /// For the row-deleting paths (`OrphanRestoreService.merge`, `restoreFreeBackup`): the survivor
    /// keeps its lists and takes the deleted row's too, and takes the deleted row's series fields
    /// only where its own are empty. A sequence comes along only with its series.
    static func absorb(_ deleted: Audiobook, into survivor: Audiobook) {
        survivor.listNames = survivor.listNames + deleted.listNames
        if survivor.seriesName == nil, let name = deleted.seriesName {
            survivor.seriesName = name
            if survivor.seriesSequence == nil { survivor.seriesSequence = deleted.seriesSequence }
        } else if let name = survivor.seriesName, survivor.seriesSequence == nil,
                  let deletedName = deleted.seriesName,
                  MomentSearch.fold(name) == MomentSearch.fold(deletedName) {
            survivor.seriesSequence = deleted.seriesSequence
        }
    }
}
