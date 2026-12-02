//
//  LibriVoxWishlist.swift
//  Pageless
//
//  Local-only, per-device "Saved for Later" list of LibriVox catalog IDs.
//  Stored in UserDefaults (no SwiftData, no CloudKit) so bookmarking a discovery
//  never clutters the active Library or touches the synced schema.
//

import Foundation
import Observation

@MainActor
@Observable
final class LibriVoxWishlist {
    static let shared = LibriVoxWishlist()
    static let storageKey = "librivox.wishlistIDs"
    static let maxCount = 200

    private let defaults: UserDefaults
    private let key: String
    private let maxCount: Int

    /// Saved LibriVox catalog IDs, newest first, deduplicated, capped at `maxCount`.
    private(set) var ids: [String]

    var isEmpty: Bool { ids.isEmpty }

    init(
        defaults: UserDefaults = .standard,
        key: String = LibriVoxWishlist.storageKey,
        maxCount: Int = LibriVoxWishlist.maxCount
    ) {
        self.defaults = defaults
        self.key = key
        self.maxCount = max(1, maxCount)
        let stored = defaults.stringArray(forKey: key) ?? []
        self.ids = Self.normalized(stored, maxCount: self.maxCount)
    }

    func contains(_ id: String) -> Bool {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        return ids.contains(trimmed)
    }

    func add(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = ids
        updated.removeAll { $0 == trimmed }
        updated.insert(trimmed, at: 0)
        if updated.count > maxCount {
            updated = Array(updated.prefix(maxCount))
        }
        guard updated != ids else { return }
        ids = updated
        persist()
    }

    func remove(_ id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var updated = ids
        updated.removeAll { $0 == trimmed }
        guard updated != ids else { return }
        ids = updated
        persist()
    }

    func toggle(_ id: String) {
        if contains(id) {
            remove(id)
        } else {
            add(id)
        }
    }

    private func persist() {
        defaults.set(ids, forKey: key)
    }

    private static func normalized(_ raw: [String], maxCount: Int) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        result.reserveCapacity(min(raw.count, maxCount))
        for item in raw {
            let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seen.insert(trimmed).inserted else { continue }
            result.append(trimmed)
            if result.count == maxCount { break }
        }
        return result
    }
}
