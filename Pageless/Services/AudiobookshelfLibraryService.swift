//
//  AudiobookshelfLibraryService.swift
//  Pageless
//

import Foundation
import SwiftData

/// Turns an Audiobookshelf library item into an Unpaged streaming `Audiobook`, and maps positions
/// between Unpaged's (track, time-in-track) pair and ABS's single book-global `currentTime`.
///
/// Invariant: every URL written here is token-less. The credential is appended only at play time
/// (`AudiobookshelfClient.playbackURL(forStoredURL:)`), because `Audiobook`/`AudioTrack` rows sync
/// to the user's iCloud.
enum AudiobookshelfLibraryService {
    /// The existing row for an ABS item, so adding the same item twice reuses it.
    static func existingBook(itemID: String, modelContext: ModelContext) throws -> Audiobook? {
        try modelContext.fetch(FetchDescriptor<Audiobook>()).first { $0.absItemID == itemID }
    }

    /// Adds (or returns the existing row for) an expanded ABS item as a streaming book.
    /// - Parameters:
    ///   - trackURLs: token-less absolute URLs, one per `item.media.playableTracks` entry, from
    ///     `AudiobookshelfClient.storedStreamURL(for:)`.
    ///   - progress: server progress; when present and the book is new, seeds the start position.
    @discardableResult
    static func addToLibrary(
        item: ABSLibraryItem,
        trackURLs: [URL],
        progress: ABSMediaProgress?,
        coverArtData: Data?,
        fallbackSequence: String? = nil,
        fallbackSeriesName: String? = nil,
        modelContext: ModelContext
    ) throws -> Audiobook {
        if let existing = try existingBook(itemID: item.id, modelContext: modelContext) {
            fillSeries(of: existing, from: item, fallbackSequence: fallbackSequence, fallbackSeriesName: fallbackSeriesName)
            if let progress { reconcile(progress, for: existing) }
            if existing.coverArtData == nil, let coverArtData { existing.coverArtData = coverArtData }
            try modelContext.save()
            return existing
        }

        let tracks = item.media.playableTracks
        guard !tracks.isEmpty, tracks.count == trackURLs.count else {
            throw AudiobookshelfError.invalidMediaURL
        }
        for url in trackURLs where containsCredential(url) {
            throw AudiobookshelfError.invalidMediaURL
        }

        let metadata = item.media.metadata
        let durations = tracks.map { max($0.duration, 0) }
        let total = item.media.duration.flatMap { $0 > 0 ? $0 : nil } ?? durations.reduce(0, +)

        let audiobook = Audiobook(
            title: metadata.displayTitle,
            author: (metadata.authorName ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            folderName: UUID().uuidString,
            coverArtData: coverArtData,
            totalDuration: total,
            absItemID: item.id,
            isDownloaded: false
        )
        AudioDefaults.apply(to: audiobook)
        fillSeries(of: audiobook, from: item, fallbackSequence: fallbackSequence, fallbackSeriesName: fallbackSeriesName)
        modelContext.insert(audiobook)

        let titles = trackTitles(tracks: tracks, chapters: item.media.chapters ?? [])
        for (offset, pair) in zip(tracks, trackURLs).enumerated() {
            let (track, url) = pair
            let audioTrack = AudioTrack(
                title: titles[offset],
                originalFileName: track.title,
                storedFileName: "",
                orderIndex: offset,
                duration: track.duration
            )
            audioTrack.remoteURLString = url.absoluteString
            audioTrack.audiobook = audiobook
            modelContext.insert(audioTrack)
            audiobook.tracks.append(audioTrack)
        }

        if let progress {
            if progress.isFinished {
                audiobook.isFinished = true
            } else if progress.currentTime > 0 {
                let position = position(forGlobalTime: progress.currentTime, trackDurations: durations)
                audiobook.currentTrackIndex = position.trackIndex
                audiobook.currentTime = position.timeInTrack
                audiobook.progressTrackIndex = position.trackIndex
                audiobook.progressTime = position.timeInTrack
                audiobook.progressUpdatedAt = .now
                audiobook.absProgressWrittenAt = progress.lastUpdate.map { Date(timeIntervalSince1970: $0 / 1000) }
            }
        }

        try modelContext.save()
        return audiobook
    }

    /// Fills a book's series from the item's first series when the book has none. A series the
    /// book already has (the user's edit, or an earlier fill) is never overwritten. The book number
    /// is the series entry's, else `fallbackSequence`: the number a series page gave the item,
    /// used only when that page's series (`fallbackSeriesName`) is the one being filled, since a
    /// book in two series has a different number in each. Returns whether it changed the book.
    @discardableResult
    static func fillSeries(of book: Audiobook, from item: ABSLibraryItem, fallbackSequence: String? = nil, fallbackSeriesName: String? = nil) -> Bool {
        guard book.seriesName == nil, let first = item.media.metadata.firstSeries else { return false }
        book.seriesName = first.name
        var sequence = first.sequence
        if sequence == nil, let fallbackSeriesName,
           MomentSearch.fold(fallbackSeriesName.trimmingCharacters(in: .whitespacesAndNewlines)) == MomentSearch.fold(first.name) {
            sequence = fallbackSequence
        }
        book.seriesSequence = sequence
        return true
    }

    @MainActor
    @discardableResult
    static func reconcile(_ progress: ABSMediaProgress, for book: Audiobook) -> Bool {
        guard let updated = progress.lastUpdate, updated.isFinite,
              progress.currentTime.isFinite, progress.currentTime >= 0 else { return false }
        let serverDate = Date(timeIntervalSince1970: updated / 1000)
        let pending = book.absItemID.flatMap { ABSProgressReporter.pendingTimestamp(itemID: $0) }
        // Books saved before `absProgressWrittenAt` existed fall back to their last local playback.
        let written = book.absProgressWrittenAt ?? book.lastPlayedAt ?? .distantPast
        let localDate = max(written, pending ?? .distantPast)
        let durations = book.sortedTracks.map(\.duration)
        let localTime = globalTime(trackIndex: book.currentTrackIndex, timeInTrack: book.currentTime,
                                   trackDurations: durations)
        guard serverDate > localDate, abs(progress.currentTime - localTime) > 30 else { return false }
        let position = position(forGlobalTime: progress.currentTime, trackDurations: durations)
        book.currentTrackIndex = position.trackIndex
        book.currentTime = position.timeInTrack
        book.progressTrackIndex = position.trackIndex
        book.progressTime = position.timeInTrack
        book.progressUpdatedAt = serverDate
        book.absProgressWrittenAt = serverDate
        book.isFinished = progress.isFinished
        book.clearProgressRecap()
        return true
    }

    @MainActor
    static func reconcileBeforeResume(_ book: Audiobook, context: ModelContext?) async -> Bool {
        guard let itemID = book.absItemID, NetworkMonitor.shared.isConnected,
              isOnConnectedServer(book),
              let progress = try? await ABSAccount.shared.client.mediaProgress(itemID: itemID, timeout: 2)
        else { return false }
        let changed = reconcile(progress, for: book)
        if changed { try? context?.save() }
        return changed
    }

    // MARK: - Server origin

    /// True when the row streams from the connected server, so its item id and positions mean
    /// something there. False when nothing is connected or the row stores no stream URL.
    static func isOnConnectedServer(_ book: Audiobook) -> Bool {
        guard let server = ABSAccount.shared.summary?.baseURL else { return false }
        return isStored(book, onServer: server)
    }

    static func isStored(_ book: Audiobook, onServer server: URL) -> Bool {
        guard let stored = book.sortedTracks.first?.remoteURL else { return false }
        return stored.host() == server.host() && stored.port == server.port && stored.scheme == server.scheme
            && stored.path.hasPrefix(server.path.hasSuffix("/") ? server.path : server.path + "/")
    }

    // MARK: - Track titles

    /// Listener-facing titles for an item's playable tracks, taken from the book's chapter metadata
    /// when it maps onto the files: one chapter per file (same count), or a chapter that starts
    /// where the file starts. Anything unmapped falls back to the file's title tag, then its name
    /// without the extension (`ABSAudioTrack.displayTitle`).
    static func trackTitles(tracks: [ABSAudioTrack], chapters: [ABSChapter]) -> [String] {
        let usable = chapters
            .filter { !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { $0.start < $1.start }
        if !usable.isEmpty, usable.count == tracks.count {
            return usable.map { $0.title.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        var start = 0.0
        return tracks.map { track in
            let trackStart = track.startOffset ?? start
            start = trackStart + max(track.duration, 0)
            if let chapter = usable.first(where: { abs($0.start - trackStart) < 1.5 }) {
                return chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return track.displayTitle
        }
    }

    // MARK: - Chapters

    /// Maps the server's book-global chapters onto Unpaged's (track, time-in-track) positions so a
    /// single-file book (or a chapter that starts mid-file) gets real chapter navigation. Returns
    /// an empty list when the server has fewer than two usable chapters; the player then falls
    /// back to one chapter per file.
    static func playbackChapters(from chapters: [ABSChapter], trackDurations: [Double]) -> [PlaybackChapter] {
        let durations = trackDurations.map { $0.isFinite && $0 > 0 ? $0 : 0 }
        let total = durations.reduce(0, +)
        let usable = chapters
            .filter { $0.start.isFinite && $0.start >= 0 && (total <= 0 || $0.start < total - 0.5) }
            .sorted { $0.start < $1.start }
        var deduped: [ABSChapter] = []
        for chapter in usable {
            if let last = deduped.last, chapter.start - last.start < 0.5 { continue }
            deduped.append(chapter)
        }
        guard deduped.count >= 2, !durations.isEmpty else { return [] }

        return deduped.enumerated().map { offset, chapter in
            let globalStart = offset == 0 ? 0 : chapter.start
            var position = position(forGlobalTime: globalStart, trackDurations: durations)
            // A chapter that starts a few frames before a file boundary belongs to the next file;
            // otherwise a jump would play a sliver of the previous file and then auto-advance.
            if position.trackIndex + 1 < durations.count,
               durations[position.trackIndex] - position.timeInTrack < 0.5 {
                position = (position.trackIndex + 1, 0)
            }
            let nextStart = offset + 1 < deduped.count ? deduped[offset + 1].start : nil
            let globalEnd = nextStart ?? (chapter.end.isFinite && chapter.end > globalStart ? chapter.end : total)
            let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            return PlaybackChapter(
                index: offset,
                title: title.isEmpty ? "Chapter \(offset + 1)" : title,
                trackIndex: position.trackIndex,
                start: position.timeInTrack,
                duration: max(globalEnd - globalStart, 0)
            )
        }
    }

    // MARK: - Position mapping

    nonisolated static func globalTime(trackIndex: Int, timeInTrack: Double, trackDurations: [Double]) -> Double {
        let before = trackDurations.prefix(max(0, min(trackIndex, trackDurations.count))).reduce(0, +)
        return max(0, before + max(timeInTrack, 0))
    }

    nonisolated static func position(forGlobalTime time: Double, trackDurations: [Double]) -> (trackIndex: Int, timeInTrack: Double) {
        guard !trackDurations.isEmpty else { return (0, 0) }
        var remaining = max(time, 0)
        for (index, duration) in trackDurations.enumerated() {
            if remaining < duration || index == trackDurations.count - 1 {
                return (index, min(remaining, max(duration, 0)))
            }
            remaining -= duration
        }
        return (trackDurations.count - 1, 0)
    }

    static func progressSnapshot(
        for audiobook: Audiobook,
        trackIndex: Int,
        timeInTrack: Double,
        isFinished: Bool
    ) -> ABSProgressSnapshot? {
        guard let itemID = audiobook.absItemID, !itemID.isEmpty else { return nil }
        // A row with nothing to compare (no connection, no stored URL) still reports; the outbox is
        // scoped by account.
        if ABSAccount.shared.summary != nil, audiobook.sortedTracks.first?.remoteURL != nil,
           !isOnConnectedServer(audiobook) { return nil }
        let durations = audiobook.sortedTracks.map(\.duration)
        let total = audiobook.totalDuration > 0 ? audiobook.totalDuration : durations.reduce(0, +)
        guard total > 0 else { return nil }
        let current = isFinished ? total : min(globalTime(trackIndex: trackIndex, timeInTrack: timeInTrack,
                                                           trackDurations: durations), total)
        return ABSProgressSnapshot(itemID: itemID, currentTime: current, duration: total, isFinished: isFinished)
    }

    /// True when a URL carries anything that looks like a credential. Used as a last-line guard
    /// before a URL is written to a synced row.
    static func containsCredential(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return true }
        if components.user != nil || components.password != nil { return true }
        guard let items = components.queryItems else { return false }
        return items.contains { ["token", "api_key", "apikey", "access_token"].contains($0.name.lowercased()) }
    }
}
