//
//  PlayLatestBookEngine.swift
//  Pageless
//
//  The one play-latest path. The `intent.playLatestBook` flag (`unpaged://resume`, E2E), the
//  Siri/Shortcuts/widget/control intents and `PlayAudiobookIntent` all end here, through
//  `AppDelegate`. App-only: it touches SwiftData and `AudioPlayerManager`.
//

import SwiftData
import UIKit

@MainActor
enum PlayLatestBookEngine {
    /// Set when a link or an older widget asks for the last book before the app can play it.
    static let intentFlagKey = "intent.playLatestBook"

    /// What a Play/Pause request does to the player right now.
    enum ToggleAction: Equatable {
        case play
        case pause
        /// The player is already in the requested state.
        case none
    }

    /// `target` nil flips the current state. A stale control or widget (which asked for a state the
    /// player is already in) must not invert it, so a matching target does nothing.
    static func toggleAction(target: Bool?, isPlaying: Bool) -> ToggleAction {
        switch target {
        case nil: isPlaying ? .pause : .play
        case true?: isPlaying ? .none : .play
        case false?: isPlaying ? .pause : .none
        }
    }

    /// The most recently played book the Library tab shows. Uses `LibraryBookVisibility`, not
    /// `isInActiveLibrary`, so the choice agrees with the Library grid and book search: cloud-only
    /// orphans and archived free books never play, a streaming book does.
    static func latestBook(
        in books: [Audiobook],
        downloadEntry: (Audiobook) -> LibriVoxDownloadManager.Entry?
    ) -> Audiobook? {
        let recentFirst = books.sorted {
            ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast)
        }
        return LibraryBookVisibility.visibleBooks(in: recentFirst, downloadEntry: downloadEntry).first
    }

    /// Before SwiftData or a book file is touched: before the first unlock after a restart the
    /// store can't be read, and an intent launched in the background hits exactly that.
    static func requireUnlocked() throws {
        guard UIApplication.shared.isProtectedDataAvailable else { throw PlaybackIntentError.deviceLocked }
    }

    /// Resumes the loaded book when it is the latest one, otherwise loads the latest from its saved
    /// progress. Does nothing when playback is already running.
    static func playLatest(
        player: AudioPlayerManager,
        context: ModelContext,
        isConnected: Bool,
        downloadEntry: (Audiobook) -> LibriVoxDownloadManager.Entry?
    ) async throws {
        try requireUnlocked()
        guard !player.isPlaying else { return }
        guard let books = try? context.fetch(FetchDescriptor<Audiobook>()),
              let latest = latestBook(in: books, downloadEntry: downloadEntry)
        else { throw PlaybackIntentError.nothingToPlay }
        try requirePlayable(latest, isConnected: isConnected)
        if player.currentAudiobook?.id == latest.id {
            player.play()
        } else {
            await player.startPlaybackFromSavedProgress(for: latest)
        }
    }

    /// Starts one chosen book from its saved progress (Siri's "play <book>").
    static func play(
        _ book: Audiobook,
        player: AudioPlayerManager,
        isConnected: Bool
    ) async throws {
        try requireUnlocked()
        try requirePlayable(book, isConnected: isConnected)
        if player.currentAudiobook?.id == book.id {
            if !player.isPlaying { player.play() }
        } else {
            await player.startPlaybackFromSavedProgress(for: book)
        }
    }

    static func setPlayback(
        target: Bool?,
        player: AudioPlayerManager,
        context: ModelContext,
        isConnected: Bool,
        downloadEntry: (Audiobook) -> LibriVoxDownloadManager.Entry?
    ) async throws {
        try requireUnlocked()
        switch toggleAction(target: target, isPlaying: player.isPlaying) {
        case .none: return
        case .pause: player.pause()
        case .play:
            try await playLatest(player: player, context: context, isConnected: isConnected, downloadEntry: downloadEntry)
        }
    }

    /// The reason the Library's own Play button would be disabled, so an intent never starts a
    /// stream that can't load (offline, or an Audiobookshelf server that isn't connected).
    private static func requirePlayable(_ book: Audiobook, isConnected: Bool) throws {
        if let reason = BookPlayAvailability.streamingReason(
            book, trackIndex: book.currentTrackIndex, isConnected: isConnected
        ) {
            throw PlaybackIntentError.unavailable(reason: reason)
        }
    }

    /// Cancels the running sleep timer, else arms the last-used one (End of chapter is -1; unset
    /// falls back to 15 minutes). Arming needs playback, because a timer on a paused book would
    /// start counting down at the next Play.
    static func toggleSleepTimer(player: AudioPlayerManager) throws {
        if player.sleepTimerEndsAt != nil || player.sleepAtChapterEnd {
            player.setSleepTimer(seconds: nil)
            return
        }
        guard player.isPlaying else { throw PlaybackIntentError.nothingPlaying }
        let last = player.settingsDefaults.value(for: AppSettings.lastSleepTimerSeconds)
        let usable = last == SleepTimerOption.endOfChapter.rawValue || (last.isFinite && last > 0)
        player.setSleepTimer(seconds: usable ? last : SleepTimerOption.fifteenMinutes.rawValue)
    }
}
