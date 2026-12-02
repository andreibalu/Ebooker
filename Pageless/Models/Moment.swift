//
//  Moment.swift
//  Pageless
//

import Foundation
import SwiftData

@Model
final class Moment {
    // CloudKit-backed SwiftData stores cannot declare @Attribute(.unique);
    // app-level UUID uniqueness is enforced by `id` semantics.
    var id: UUID = UUID()
    var trackIndex: Int = 0
    var time: Double = 0
    var label: String = ""
    var createdAt: Date = Date.distantPast
    var audiobook: Audiobook?
    var transcript: String?
    var aiGeneratedName: Bool = false
    var notes: String?
    var isPinned: Bool = false

    // Nullable backing fields for lightweight migration
    private var _categoriesRaw: String?
    private var _quoteLine: String?
    private var _charactersRaw: String?
    private var _moodRaw: String?

    // Audiobookshelf bookmark link (`ABSBookmarkSync`). Synced, so linking, detaching and dedupe
    // agree on every device and survive a reinstall.
    private var _absBookmarkTime: Double?
    private var _absBookmarkTitle: String?
    private var _absBookmarkScope: String?
    private var _absBookmarkImported: Bool?
    private var _absBookmarkDetached: Bool?

    /// The linked bookmark's time on the server, exactly as the server holds it.
    var absBookmarkTime: Double? {
        get { _absBookmarkTime }
        set { _absBookmarkTime = newValue }
    }

    /// The bookmark title as last synced.
    var absBookmarkTitle: String? {
        get { _absBookmarkTitle }
        set { _absBookmarkTitle = newValue }
    }

    /// A token-free fingerprint of the server and user the link belongs to.
    var absBookmarkScope: String? {
        get { _absBookmarkScope }
        set { _absBookmarkScope = newValue }
    }

    /// The moment was created from a server bookmark.
    var isABSBookmarkImported: Bool {
        get { _absBookmarkImported ?? false }
        set { _absBookmarkImported = newValue }
    }

    /// The moment lost its bookmark and is never pushed again.
    var isABSBookmarkDetached: Bool {
        get { _absBookmarkDetached ?? false }
        set { _absBookmarkDetached = newValue }
    }

    var categories: [MomentCategory] {
        get {
            guard let raw = _categoriesRaw,
                  let data = raw.data(using: .utf8),
                  let strings = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return strings.compactMap { MomentCategory(rawValue: $0) }
        }
        set {
            let strings = newValue.map(\.rawValue)
            _categoriesRaw = (try? String(data: JSONEncoder().encode(strings), encoding: .utf8)) ?? nil
        }
    }

    var quoteLine: String? {
        get { _quoteLine }
        set { _quoteLine = newValue }
    }

    var characters: [String] {
        get {
            guard let raw = _charactersRaw,
                  let data = raw.data(using: .utf8),
                  let strings = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return strings
        }
        set {
            _charactersRaw = (try? String(data: JSONEncoder().encode(newValue), encoding: .utf8)) ?? nil
        }
    }

    var mood: MomentMood? {
        get { _moodRaw.flatMap { MomentMood(rawValue: $0) } }
        set { _moodRaw = newValue?.rawValue }
    }

    init(
        trackIndex: Int,
        time: Double,
        label: String,
        audiobook: Audiobook,
        transcript: String? = nil,
        aiGeneratedName: Bool = false,
        notes: String? = nil,
        categories: [MomentCategory] = [],
        quoteLine: String? = nil,
        characters: [String] = [],
        mood: MomentMood? = nil,
        isPinned: Bool = false
    ) {
        self.id = UUID()
        self.trackIndex = trackIndex
        self.time = time
        self.label = label
        self.createdAt = .now
        self.audiobook = audiobook
        self.transcript = transcript
        self.aiGeneratedName = aiGeneratedName
        self.notes = notes
        self.isPinned = isPinned
        self.categories = categories
        self.quoteLine = quoteLine
        self.characters = characters
        self.mood = mood
    }
}
