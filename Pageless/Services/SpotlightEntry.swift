//
//  SpotlightEntry.swift
//  Pageless
//

import CoreSpotlight
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// What one book or moment puts into the on-device Spotlight index, built from the model with no
/// side effects so the privacy rule can be tested.
///
/// Privacy (slice 10, decision 5): only what the user sees as the book's or moment's name goes in.
/// Never a transcript, a `contentURL`, an Audiobookshelf server, username or item id, a remote
/// track URL or a file path. A new attribute goes through `attributeValues` so the privacy test
/// sees it.
struct SpotlightEntry: Equatable, Sendable {
    static let booksDomain = "books"

    static func momentsDomain(bookID: UUID) -> String { "moments.\(bookID.uuidString)" }
    static func bookIdentifier(_ id: UUID) -> String { "book.\(id.uuidString)" }
    static func momentIdentifier(_ id: UUID) -> String { "moment.\(id.uuidString)" }

    enum Kind: Equatable, Sendable {
        case book
        case moment(bookID: UUID)
    }

    let kind: Kind
    let uniqueIdentifier: String
    let domainIdentifier: String
    let title: String
    let contentDescription: String?
    let authorNames: [String]
    let keywords: [String]
    /// The cover's byte count, a cheap change marker for the thumbnail. Moments use their book's.
    let coverFingerprint: Int?
    /// The title a generated cover is drawn from when the book has no cover art.
    let coverTitle: String

    /// Every string the entry hands to Spotlight.
    var attributeValues: [String] {
        [uniqueIdentifier, domainIdentifier, title] + [contentDescription].compactMap { $0 } + authorNames + keywords
    }

    /// A stable digest of everything indexed, kept on this device so an unchanged item isn't re-sent.
    /// SHA-256 rather than `Hasher`, whose seed changes per launch.
    var contentHash: String {
        var parts = attributeValues
        parts.append("cover:\(coverFingerprint.map(String.init) ?? "-")")
        parts.append("v\(Self.schemaVersion)")
        let digest = SHA256.hash(data: Data(parts.joined(separator: "\u{1F}").utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Bump when the attribute shape changes, so every item is re-sent once.
    static let schemaVersion = 1

    @MainActor
    static func book(_ book: Audiobook) -> SpotlightEntry {
        let series = book.seriesName.map { name in
            book.seriesSequence.map { "\(name) #\($0)" } ?? name
        }
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        return SpotlightEntry(
            kind: .book,
            uniqueIdentifier: bookIdentifier(book.id),
            domainIdentifier: booksDomain,
            title: book.title,
            contentDescription: [author.isEmpty ? nil : author, series].compactMap { $0 }.joined(separator: " · ")
                .nilIfEmpty,
            authorNames: author.isEmpty ? [] : [author],
            keywords: [book.seriesName].compactMap { $0 },
            coverFingerprint: book.coverArtData?.count,
            coverTitle: book.title
        )
    }

    /// Nil for a moment with no book.
    @MainActor
    static func moment(_ moment: Moment) -> SpotlightEntry? {
        guard let book = moment.audiobook else { return nil }
        let label = moment.label.trimmingCharacters(in: .whitespacesAndNewlines)
        let quote = moment.quoteLine?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let notes = moment.notes?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let description = [quote.map { "“\($0)”" }, notes, book.title].compactMap { $0 }.joined(separator: " — ")
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        return SpotlightEntry(
            kind: .moment(bookID: book.id),
            uniqueIdentifier: momentIdentifier(moment.id),
            domainIdentifier: momentsDomain(bookID: book.id),
            title: label.isEmpty ? book.title : label,
            contentDescription: description.nilIfEmpty,
            authorNames: author.isEmpty ? [] : [author],
            keywords: [book.title],
            coverFingerprint: book.coverArtData?.count,
            coverTitle: book.title
        )
    }

    func attributeSet(thumbnailData: Data?) -> CSSearchableItemAttributeSet {
        let attributes = CSSearchableItemAttributeSet(contentType: kind == .book ? .audio : .text)
        attributes.title = title
        attributes.displayName = title
        attributes.contentDescription = contentDescription
        if !authorNames.isEmpty { attributes.authorNames = authorNames }
        if !keywords.isEmpty { attributes.keywords = keywords }
        attributes.thumbnailData = thumbnailData
        return attributes
    }

    func searchableItem(thumbnailData: Data?) -> CSSearchableItem {
        CSSearchableItem(
            uniqueIdentifier: uniqueIdentifier,
            domainIdentifier: domainIdentifier,
            attributeSet: attributeSet(thumbnailData: thumbnailData)
        )
    }
}

/// What a reconcile pass sends to Spotlight, given what is indexed now and what this device
/// recorded sending last time.
struct SpotlightReconcilePlan: Equatable {
    /// Entries that are new or whose content changed.
    var index: [SpotlightEntry]
    /// Indexed ids no longer in the current set.
    var deleteIdentifiers: [String]
    /// Moment domains of books that left the index (deleted, archived, hidden), dropped whole.
    var deleteDomains: [String]
    /// The id → hash record to store once Spotlight accepts the plan.
    var newState: [String: String]

    var isEmpty: Bool { index.isEmpty && deleteIdentifiers.isEmpty && deleteDomains.isEmpty }

    static func make(current: [SpotlightEntry], stored: [String: String]) -> SpotlightReconcilePlan {
        var newState: [String: String] = [:]
        var index: [SpotlightEntry] = []
        for entry in current where newState[entry.uniqueIdentifier] == nil {
            let hash = entry.contentHash
            newState[entry.uniqueIdentifier] = hash
            if stored[entry.uniqueIdentifier] != hash { index.append(entry) }
        }
        let stale = stored.keys.filter { newState[$0] == nil }.sorted()
        let staleBookDomains = stale.compactMap { id -> String? in
            guard case .book(let bookID)? = UnpagedRoute(spotlightIdentifier: id) else { return nil }
            return SpotlightEntry.momentsDomain(bookID: bookID)
        }
        return SpotlightReconcilePlan(
            index: index,
            deleteIdentifiers: stale,
            deleteDomains: staleBookDomains,
            newState: newState
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
