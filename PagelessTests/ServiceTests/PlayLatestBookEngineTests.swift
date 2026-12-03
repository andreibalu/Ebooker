//
//  PlayLatestBookEngineTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// The two pure rules the intents rely on and no E2E reaches (an intent can't be tapped from a
/// Simulator): which book "play latest" picks, and what a Play/Pause request does.
@MainActor
struct PlayLatestBookEngineTests {
    private func book(_ title: String, played: TimeInterval?, downloaded: Bool = true,
                      free: Bool = false, archived: Bool = false) -> Audiobook {
        let book = Audiobook(
            title: title, folderName: title,
            lastPlayedAt: played.map { Date(timeIntervalSince1970: $0) },
            isFreeBook: free, isDownloaded: downloaded
        )
        book.isArchived = archived
        return book
    }

    /// Fails if the engine goes back to `isInActiveLibrary` or sorts oldest first, or picks a
    /// book the Library tab hides (an own orphan with no files here, an archived free book).
    @Test func choosesTheNewestBookTheLibraryShows() {
        let older = book("Older", played: 100)
        let newest = book("Newest", played: 300)
        let orphan = book("Cloud only", played: 900, downloaded: false)
        let archived = book("Archived free", played: 800, free: true, archived: true)
        let chosen = PlayLatestBookEngine.latestBook(in: [older, orphan, newest, archived]) { _ in nil }
        #expect(chosen?.title == "Newest")
    }

    /// Fails if a streaming book (free, not downloaded) is skipped: it is in the Library grid.
    @Test func streamingBookCanBeTheLatest() {
        let streaming = book("Streaming", played: 500, downloaded: false, free: true)
        let downloaded = book("Downloaded", played: 100)
        #expect(PlayLatestBookEngine.latestBook(in: [downloaded, streaming]) { _ in nil }?.title == "Streaming")
    }

    @Test func nothingVisibleMeansNoBook() {
        let orphan = book("Cloud only", played: 900, downloaded: false)
        #expect(PlayLatestBookEngine.latestBook(in: [orphan]) { _ in nil } == nil)
    }

    /// Fails if a stale control (asked for Play while audio already runs) pauses, or a Pause
    /// tap on a paused player starts audio at a surprise moment.
    @Test func toggleTargetIsIdempotentAndNilFlips() {
        typealias E = PlayLatestBookEngine
        #expect(E.toggleAction(target: true, isPlaying: true) == .none)
        #expect(E.toggleAction(target: false, isPlaying: false) == .none)
        #expect(E.toggleAction(target: true, isPlaying: false) == .play)
        #expect(E.toggleAction(target: false, isPlaying: true) == .pause)
        #expect(E.toggleAction(target: nil, isPlaying: true) == .pause)
        #expect(E.toggleAction(target: nil, isPlaying: false) == .play)
    }
}
