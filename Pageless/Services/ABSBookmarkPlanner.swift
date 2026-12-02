//
//  ABSBookmarkPlanner.swift
//  Pageless
//

import Foundation

/// Decides what bookmark sync does with one Audiobookshelf item, from the moments and bookmarks it
/// is given. It performs nothing and calls nothing; `ABSBookmarkSync` executes the actions.
///
/// A moment is *linked* when it records a bookmark's exact server time under the current scope.
/// Nothing here ever deletes a server bookmark: only the service's outbox, fed by explicit user
/// deletes, does that.
nonisolated enum ABSBookmarkPlanner {
    /// How far apart a moment and a bookmark can be and still mean the same place.
    static let matchTolerance: Double = 1
    /// How far the track durations may sum from the item's duration before positions are distrusted.
    static let durationTolerance: Double = 1
    /// The server refuses an empty title.
    static let untitled = "Saved Moment"

    struct LocalMoment: Equatable, Sendable {
        var id: UUID
        var trackIndex: Int
        var time: Double
        var label: String
        var bookmarkTime: Double? = nil
        /// The title as last synced.
        var bookmarkTitle: String? = nil
        var bookmarkScope: String? = nil
        /// Created from a server bookmark.
        var isImported = false
        /// Lost its bookmark; never pushed again.
        var isDetached = false
        /// Anything the user added beyond the title: notes, categories, a quote, a pin and so on.
        var hasUserContent = false

        var title: String { ABSBookmarkPlanner.title(for: label) }

        /// An import nobody has worked on, which sync may remove without losing anything. A moment
        /// that was already kept once (detached) never counts.
        var isUntouched: Bool {
            isImported && !isDetached && !hasUserContent && title == ABSBookmarkPlanner.title(for: bookmarkTitle ?? "")
        }
    }

    enum Action: Equatable, Sendable {
        /// Record that the moment is this bookmark, with the server's exact time and title.
        case link(momentID: UUID, time: Double, title: String)
        /// Take a title that was changed on the server.
        case adoptTitle(momentID: UUID, title: String)
        /// Remove a moment locally. Never reaches the server.
        case delete(momentID: UUID)
        /// Unlink a moment and keep it out of future pushes.
        case detach(momentID: UUID)
        case importBookmark(time: Double, title: String, createdAt: Date?, trackIndex: Int, timeInTrack: Double)
        /// PATCH the bookmark at `time`.
        case updateTitle(momentID: UUID, time: Double, title: String)
        /// POST a bookmark at `time`, then link the moment to it.
        case create(momentID: UUID, time: Double, title: String)

        var needsServer: Bool {
            switch self {
            case .updateTitle, .create: true
            case .link, .adoptTitle, .delete, .detach, .importBookmark: false
            }
        }
    }

    static func title(for label: String) -> String {
        let trimmed = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? untitled : trimmed
    }

    /// An id for an imported moment. It sorts after the ids of saved moments, so when a bookmark
    /// ends up with both, keeping the lowest id keeps the user's own.
    static func importedMomentID() -> UUID {
        var bytes = UUID().uuid
        (bytes.0, bytes.1, bytes.2, bytes.3) = (0xFF, 0xFF, 0xFF, 0xFF)
        return UUID(uuid: bytes)
    }

    /// Whether positions can be mapped: every track has a duration and together they make up the
    /// item (when its duration is known). A half-synced track list fails here.
    static func isReliable(trackDurations: [Double], itemDuration: Double?) -> Bool {
        guard !trackDurations.isEmpty, trackDurations.allSatisfy({ $0.isFinite && $0 > 0 }) else { return false }
        guard let itemDuration, itemDuration.isFinite, itemDuration > 0 else { return true }
        return abs(trackDurations.reduce(0, +) - itemDuration) <= durationTolerance
    }

    /// - Parameters:
    ///   - moments: every moment of every library row of the item.
    ///   - bookmarks: the item's server bookmarks.
    ///   - scope: the fingerprint of the connected server and user.
    ///   - pendingDeletes: bookmark times the user deleted that the server hasn't been told about.
    static func plan(moments: [LocalMoment], bookmarks: [ABSBookmark], scope: String, trackDurations: [Double],
                     itemDuration: Double?, pendingDeletes: [Double] = []) -> [Action] {
        guard isReliable(trackDurations: trackDurations, itemDuration: itemDuration) else { return [] }
        let total = trackDurations.reduce(0, +)
        let server = Dictionary(bookmarks.map { ($0.time, $0) }, uniquingKeysWith: { first, _ in first })
        var actions: [Action] = []
        /// Bookmark times that already belong to a moment, or are on their way out.
        var taken = pendingDeletes

        // Moments already linked here. One per bookmark: every device keeps the lowest id.
        let linked = Dictionary(grouping: moments.filter { $0.bookmarkScope == scope && $0.bookmarkTime != nil },
                                by: { $0.bookmarkTime ?? 0 })
        var claimed = Set<Double>()
        for time in linked.keys.sorted() {
            let copies = (linked[time] ?? []).sorted { $0.id.uuidString < $1.id.uuidString }
            let keeper = copies[0]
            for copy in copies.dropFirst() {
                actions.append(copy.isUntouched ? .delete(momentID: copy.id) : .detach(momentID: copy.id))
            }
            guard let bookmark = server[time] else {
                // Deleted on the server.
                actions.append(keeper.isUntouched ? .delete(momentID: keeper.id) : .detach(momentID: keeper.id))
                continue
            }
            claimed.insert(time)
            taken.append(time)
            let synced = title(for: keeper.bookmarkTitle ?? "")
            let remote = title(for: bookmark.title)
            if keeper.title != synced {
                if keeper.title == remote {
                    actions.append(.link(momentID: keeper.id, time: time, title: bookmark.title))
                } else if !keeper.isDetached {
                    actions.append(.updateTitle(momentID: keeper.id, time: time, title: keeper.title))
                }
            } else if remote != synced {
                // A losing copy saved here may have POSTed over the keeper's bookmark. That is not a
                // rename on the server; an import's title came from there, so it proves nothing.
                if copies.dropFirst().contains(where: { !$0.isImported && title(for: $0.bookmarkTitle ?? "") == remote }) {
                    // Linking first records what the server holds, so a PATCH that fails is retried.
                    actions.append(.link(momentID: keeper.id, time: time, title: bookmark.title))
                    if !keeper.isDetached {
                        actions.append(.updateTitle(momentID: keeper.id, time: time, title: keeper.title))
                    }
                } else {
                    actions.append(.adoptTitle(momentID: keeper.id, title: bookmark.title))
                }
            }
        }

        func globalTime(_ moment: LocalMoment) -> Double? {
            guard trackDurations.indices.contains(moment.trackIndex), moment.time.isFinite else { return nil }
            return min(AudiobookshelfLibraryService.globalTime(trackIndex: moment.trackIndex, timeInTrack: moment.time,
                                                               trackDurations: trackDurations), total)
        }

        // Pair the rest one to one, nearest first.
        let unlinked: [(moment: LocalMoment, at: Double)] = moments
            .filter { $0.bookmarkTime == nil || $0.bookmarkScope == nil }
            .compactMap { moment in globalTime(moment).map { (moment, $0) } }
        let free = server.values
            .filter { !claimed.contains($0.time) && !pendingDeletes.contains($0.time) && $0.time.isFinite && $0.time >= 0 }
            .sorted { $0.time < $1.time }
        let candidates = unlinked.flatMap { entry in
            free.compactMap { bookmark -> (moment: LocalMoment, bookmark: ABSBookmark, distance: Double)? in
                let distance = abs(bookmark.time - entry.at)
                return distance <= matchTolerance ? (entry.moment, bookmark, distance) : nil
            }
        }.sorted {
            if $0.distance != $1.distance { return $0.distance < $1.distance }
            if $0.moment.isDetached != $1.moment.isDetached { return !$0.moment.isDetached }
            if $0.bookmark.time != $1.bookmark.time { return $0.bookmark.time < $1.bookmark.time }
            return $0.moment.id.uuidString < $1.moment.id.uuidString
        }
        var pairedMoments = Set<UUID>()
        var pairedTimes = Set<Double>()
        for candidate in candidates
        where !pairedMoments.contains(candidate.moment.id) && !pairedTimes.contains(candidate.bookmark.time) {
            pairedMoments.insert(candidate.moment.id)
            pairedTimes.insert(candidate.bookmark.time)
            taken.append(candidate.bookmark.time)
            actions.append(.link(momentID: candidate.moment.id, time: candidate.bookmark.time, title: candidate.bookmark.title))
            if !candidate.moment.isDetached, candidate.moment.title != title(for: candidate.bookmark.title) {
                actions.append(.updateTitle(momentID: candidate.moment.id, time: candidate.bookmark.time,
                                            title: candidate.moment.title))
            }
        }

        // Pull what nobody here has.
        for bookmark in free where !pairedTimes.contains(bookmark.time) && bookmark.time <= total {
            let position = AudiobookshelfLibraryService.position(forGlobalTime: bookmark.time, trackDurations: trackDurations)
            taken.append(bookmark.time)
            actions.append(.importBookmark(time: bookmark.time, title: bookmark.title, createdAt: bookmark.createdDate,
                                           trackIndex: position.trackIndex, timeInTrack: position.timeInTrack))
        }

        // Push what the server doesn't have, one bookmark per second.
        let pushable = unlinked
            .filter { !$0.moment.isDetached && !pairedMoments.contains($0.moment.id) }
            .sorted { $0.at == $1.at ? $0.moment.id.uuidString < $1.moment.id.uuidString : $0.at < $1.at }
        for entry in pushable where !taken.contains(where: { abs($0 - entry.at) <= matchTolerance }) {
            let time = entry.at.rounded(.down)
            taken.append(time)
            actions.append(.create(momentID: entry.moment.id, time: time, title: entry.moment.title))
        }
        return actions
    }
}
