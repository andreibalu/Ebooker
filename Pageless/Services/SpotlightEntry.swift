//
//  SpotlightEntry.swift
//  Pageless
//

import CoreSpotlight
import CryptoKit
import Foundation
import SwiftData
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

/// Decides whether a `ModelContext.didSave` can have changed what Spotlight shows. Playback saves
/// the book's progress every 5 seconds; running a full pass for each (fetch every book, fault
/// moments, hash, read the record) would tax the main actor for the whole time someone listens.
enum SpotlightSaveFilter {
    nonisolated private static let indexedEntities: Set<String> = [
        String(describing: Audiobook.self), String(describing: Moment.self), String(describing: AudioTrack.self),
    ]

    nonisolated static func isIndexed(_ id: PersistentIdentifier) -> Bool {
        indexedEntities.contains(id.entityName)
    }

    nonisolated private static func isIndexedRecord(_ id: PersistentIdentifier) -> Bool {
        id.entityName != String(describing: AudioTrack.self) && isIndexed(id)
    }

    /// Inserting or deleting a book or moment always matters (a track insert or delete rides on its
    /// book's). A track update counts only through its book: a finished download rewrites the track's
    /// file name, and whether the book has audio on this device decides if it is indexed.
    ///
    /// Inserting or deleting a book or moment always matters. Updating one matters only when its
    /// entry, or whether it is in the index at all, differs from what was last sent.
    static func shouldReconcile(
        inserted: [PersistentIdentifier],
        updated: [PersistentIdentifier],
        deleted: [PersistentIdentifier],
        updateChangesIndex: (PersistentIdentifier) -> Bool
    ) -> Bool {
        if inserted.contains(where: isIndexedRecord) || deleted.contains(where: isIndexedRecord) { return true }
        return updated.contains { isIndexed($0) && updateChangesIndex($0) }
    }

    /// Whether `model` would be indexed differently from the `known` id → hash record.
    @MainActor
    static func differsFromIndex(_ model: any PersistentModel, known: [String: String]) -> Bool {
        if let track = model as? AudioTrack {
            guard let book = track.audiobook else { return false }
            return differsFromIndex(book, known: known)
        }
        if let book = model as? Audiobook {
            let id = SpotlightEntry.bookIdentifier(book.id)
            guard isVisible(book) else { return known[id] != nil }
            return known[id] != SpotlightEntry.book(book).contentHash
        }
        if let moment = model as? Moment {
            let id = SpotlightEntry.momentIdentifier(moment.id)
            guard let book = moment.audiobook, isVisible(book), let entry = SpotlightEntry.moment(moment) else {
                return known[id] != nil
            }
            return known[id] != entry.contentHash
        }
        return false
    }

    /// The live model for an indexed id, or nil when the row is gone. `existingModel` never
    /// returns a model for a deleted row, which `model(for:)` does.
    @MainActor
    static func existingIndexedModel(_ id: PersistentIdentifier, in context: ModelContext) -> (any PersistentModel)? {
        switch id.entityName {
        case String(describing: Audiobook.self): context.existingModel(Audiobook.self, id: id)
        case String(describing: Moment.self): context.existingModel(Moment.self, id: id)
        case String(describing: AudioTrack.self): context.existingModel(AudioTrack.self, id: id)
        default: nil
        }
    }

    @MainActor
    static func isVisible(_ book: Audiobook) -> Bool {
        LibraryBookVisibility.includes(book, tab: .allBooks, downloadEntry: nil)
    }

    /// Reads a `didSave` notification. A save that can't be read, or that invalidated everything,
    /// counts as relevant.
    ///
    /// Updated ids are resolved only in `mainContext`. Another context (the fingerprint backfill's
    /// detached one, say) may be in use on its own thread, so reading models through it from here
    /// would be a Core Data threading violation; an indexed update from it just counts as relevant.
    @MainActor
    static func shouldReconcile(
        for notification: Notification,
        known: [String: String]?,
        mainContext: ModelContext?
    ) -> Bool {
        guard let userInfo = notification.userInfo,
              let context = notification.object as? ModelContext
        else { return true }
        func ids(_ key: ModelContext.NotificationKey) -> [PersistentIdentifier] {
            userInfo[key.rawValue] as? [PersistentIdentifier] ?? []
        }
        if userInfo[ModelContext.NotificationKey.invalidatedAllIdentifiers.rawValue] != nil { return true }
        return shouldReconcile(
            inserted: ids(.insertedIdentifiers),
            updated: ids(.updatedIdentifiers),
            deleted: ids(.deletedIdentifiers)
        ) { id in
            guard let known, let mainContext, context === mainContext else {
                // Unread. A track update from another context is the fingerprint backfill (no
                // indexed field); track inserts and deletes already arrive through their book.
                return id.entityName != String(describing: AudioTrack.self)
            }
            // Delivered after the save: a later save may already have deleted the row, and
            // `model(for:)` would hand back a dead model. A missing one counts as a change.
            guard let model: any PersistentModel = existingIndexedModel(id, in: mainContext) else { return true }
            return differsFromIndex(model, known: known)
        }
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

    /// `resendAll` re-sends every current entry whatever `stored` says, for a new build (the system
    /// may have dropped the index during the update). Unique ids replace in place, so nothing is
    /// wiped first, and `stored` still tells which ids left.
    static func make(
        current: [SpotlightEntry],
        stored: [String: String],
        resendAll: Bool = false
    ) -> SpotlightReconcilePlan {
        var newState: [String: String] = [:]
        var index: [SpotlightEntry] = []
        for entry in current where newState[entry.uniqueIdentifier] == nil {
            let hash = entry.contentHash
            newState[entry.uniqueIdentifier] = hash
            if resendAll || stored[entry.uniqueIdentifier] != hash { index.append(entry) }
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
