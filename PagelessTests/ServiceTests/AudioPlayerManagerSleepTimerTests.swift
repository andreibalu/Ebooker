//
//  AudioPlayerManagerSleepTimerTests.swift
//  PagelessTests
//

import AVFoundation
import Foundation
import Testing
@testable import Pageless

/// Sleep timer rules at the manager level that E2E can't observe: the Smart Rewind break must
/// survive the expiry rewind on both paths (the rewind's seek or track load used to clear it, so
/// the next morning's Play skipped Smart Rewind), and a call that outlives the timer must not
/// restart the book when it ends. The pure fade, extend and shake rules have their own suites.
@MainActor
@Suite(.serialized)
struct AudioPlayerManagerSleepTimerTests {

    // MARK: - Expiry rewind keeps the break

    // Catches: the same-track expiry rewind going through `seek`, which clears the break anchor,
    // so the Play after a night's sleep resumes with no Smart Rewind.
    @Test func sameTrackExpiryRewindKeepsTheBreak() async {
        let (player, _) = await loadedPlayer(trackCount: 1, trackIndex: 0, time: 50)
        player.play(reconcileABS: false)

        player.expireSleepTimerForTesting()

        #expect(player.currentTime == 20) // 50 − the 30 s default
        #expect(player.hasSmartRewindAnchorForTesting)
    }

    // Catches: the cross-track expiry rewind going through `navigate`/`load` with no break start,
    // which clears the anchor at the commit, so Smart Rewind is skipped after a rewind that crossed
    // a file boundary.
    @Test func crossTrackExpiryRewindKeepsTheBreak() async {
        let (player, book) = await loadedPlayer(trackCount: 2, trackIndex: 1, time: 10)
        player.play(reconcileABS: false)

        player.expireSleepTimerForTesting()

        #expect(player.pendingPlaybackTarget == PendingPlaybackTarget(
            bookID: book.id, trackIndex: 0, time: 40, autoplay: false
        ))
        await settle(player)
        #expect(player.currentTrackIndex == 0)
        #expect(player.currentTime == 40)
        #expect(!player.isPlaying)
        #expect(player.hasSmartRewindAnchorForTesting)
    }

    // MARK: - Interruption after expiry

    // Catches: a timer expiring during a phone call, then the call's `.ended` (with shouldResume)
    // calling play() and starting the book while the listener sleeps.
    @Test func callEndingAfterTheTimerExpiredDoesNotResume() async throws {
        let player = AudioPlayerManager()
        player.play()
        postInterruption(type: .began)
        try await Task.sleep(nanoseconds: 50_000_000)
        #expect(player.hasSmartRewindAnchorForTesting) // the call's pause recorded the break

        player.expireSleepTimerForTesting()
        postInterruption(type: .ended, options: .shouldResume)
        try await Task.sleep(nanoseconds: 50_000_000)

        // play() would have consumed the break anchor and set isPlaying.
        #expect(player.hasSmartRewindAnchorForTesting)
        #expect(!player.isPlaying)
    }

    // MARK: - Shake grace

    // Catches: a timer the listener had already paused by hand expiring later and still opening
    // the 30 s shake grace, so picking up the phone starts a book they stopped on purpose.
    @Test func expiryWhilePausedOpensNoShakeGrace() async {
        let detector = FakeShakeDetector()
        let (player, _) = await loadedPlayer(trackCount: 1, trackIndex: 0, time: 50, shakeDetector: detector)
        player.settingsDefaults.set(true, forKey: SleepTimerSettingsKey.shakeToExtend.rawValue)

        player.expireSleepTimerForTesting()

        #expect(!detector.isRunning)
        #expect(player.currentTime == 50) // nothing was playing, so no rewind either
    }

    // Catches: the fix above also closing the grace for a listener who drifted off while playing.
    @Test func expiryWhilePlayingOpensTheShakeGrace() async {
        let detector = FakeShakeDetector()
        let (player, _) = await loadedPlayer(trackCount: 1, trackIndex: 0, time: 50, shakeDetector: detector)
        player.settingsDefaults.set(true, forKey: SleepTimerSettingsKey.shakeToExtend.rawValue)
        player.play(reconcileABS: false)

        player.expireSleepTimerForTesting()

        #expect(detector.isRunning)
        player.setSleepTimer(seconds: nil) // closes the grace and its background task
        #expect(!detector.isRunning)
    }

    // MARK: - Helpers

    private func postInterruption(
        type: AVAudioSession.InterruptionType,
        options: AVAudioSession.InterruptionOptions = []
    ) {
        var userInfo: [AnyHashable: Any] = [AVAudioSessionInterruptionTypeKey: UInt(type.rawValue)]
        if !options.isEmpty {
            userInfo[AVAudioSessionInterruptionOptionKey] = UInt(options.rawValue)
        }
        NotificationCenter.default.post(
            name: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            userInfo: userInfo
        )
    }

    private func makePlayer(shakeDetector: SleepTimerShakeDetecting? = nil) -> AudioPlayerManager {
        let prep = AudioPlayerLoadPreparation(
            isNetworkAvailable: { true },
            makeAudioMix: { _ in nil },
            loadDuration: { _ in CMTime(seconds: 60, preferredTimescale: 600) },
            prepareSeek: { _, _ in true }
        )
        let player = AudioPlayerManager(loadPreparation: prep, shakeDetector: shakeDetector ?? FakeShakeDetector())
        // An empty suite: the rewind setting reads as unset (30 s), whatever the host app stored.
        player.settingsDefaults = UserDefaults(suiteName: "sleep-timer-tests-\(UUID().uuidString)")!
        player.applyPlaybackDefaults(resumeBacktrack: 30, skipBack: 30, skipForward: 30)
        return player
    }

    private func loadedPlayer(
        trackCount: Int, trackIndex: Int, time: Double, shakeDetector: SleepTimerShakeDetecting? = nil
    ) async -> (AudioPlayerManager, Audiobook) {
        let player = makePlayer(shakeDetector: shakeDetector)
        let book = makeBook(trackCount: trackCount)
        await player.playTrack(at: trackIndex, in: book, time: time, autoplay: false)
        player.persistence.seekPenaltyRemaining = 0
        return (player, book)
    }

    private func makeBook(trackCount: Int) -> Audiobook {
        let tracks = (0..<trackCount).map { index in
            let track = AudioTrack(
                title: "T\(index)",
                originalFileName: "t\(index).m4a",
                storedFileName: "t\(index).m4a",
                orderIndex: index,
                duration: 60
            )
            track.remoteURLString = "https://example.com/t\(index).m4a"
            return track
        }
        return Audiobook(title: "Sleep", folderName: "sleep", isFreeBook: true, isDownloaded: false, tracks: tracks)
    }

    private func settle(_ player: AudioPlayerManager) async {
        for _ in 0..<500 where player.pendingPlaybackTarget != nil {
            await Task.yield()
        }
    }
}

@MainActor
private final class FakeShakeDetector: SleepTimerShakeDetecting {
    var onShake: (@MainActor () -> Void)?
    private(set) var isRunning = false
    func start() { isRunning = true }
    func stop() { isRunning = false }
}
