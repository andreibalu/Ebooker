//
//  WelcomeBackMomentPicker.swift
//  Pageless
//

import Foundation

/// Picks the moment the welcome-back card shows: the newest one saved at or before the
/// listener's saved position, so the card never previews a passage they haven't reached.
nonisolated enum WelcomeBackMomentPicker {
    struct Candidate: Equatable, Sendable {
        let id: UUID
        let trackIndex: Int
        let time: Double
        let createdAt: Date
    }

    /// Newest by `createdAt` among candidates at or before (`trackIndex`, `time`); equal
    /// `createdAt` prefers the later position.
    static func latest(in candidates: [Candidate], trackIndex: Int, time: Double) -> Candidate? {
        candidates
            .filter { $0.trackIndex < trackIndex || ($0.trackIndex == trackIndex && $0.time <= time) }
            .max { lhs, rhs in
                if lhs.createdAt != rhs.createdAt { return lhs.createdAt < rhs.createdAt }
                if lhs.trackIndex != rhs.trackIndex { return lhs.trackIndex < rhs.trackIndex }
                return lhs.time < rhs.time
            }
    }

    /// The quote line when it has text, else the notes, else nil. Both are trimmed.
    static func preview(quoteLine: String?, notes: String?) -> String? {
        for value in [quoteLine, notes] {
            if let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return nil
    }
}
