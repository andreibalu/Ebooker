//
//  DownloadLiveActivityHubTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

@MainActor
struct DownloadLiveActivityHubTests {
    /// Catches premature Live Activity dismissal when one source (LibriVox) finishes while
    /// another source (ABS) is still downloading, and verifies combined track-weighted progress.
    @Test func activityStaysAliveWhenLibriVoxFinishesWhileABSRuns() async {
        let client = HubMockActivityClient()
        let controller = DownloadLiveActivityController(client: client, successDelay: .zero)
        let hub = DownloadLiveActivityHub(controller: controller, isAppActive: { true })

        let lvEntry = DownloadActivityItem(
            activityTitle: "LibriVox Book",
            activityPhase: .downloading,
            completedTracks: 1,
            totalTracks: 2,
            currentTrackFraction: 0.5,
            errorMessage: nil
        )
        let absEntry = DownloadActivityItem(
            activityTitle: "ABS Book",
            activityPhase: .downloading,
            completedTracks: 1,
            totalTracks: 4,
            currentTrackFraction: 0,
            errorMessage: nil
        )

        await hub.updateAndSynchronize(source: .librivox, entries: [lvEntry])
        await hub.updateAndSynchronize(source: .audiobookshelf, entries: [absEntry])

        // Combined: (1.5 + 1.0) / (2 + 4) = 2.5 / 6
        #expect(client.hasActivity == true)
        #expect(client.lastState?.activeBookCount == 2)
        #expect(client.lastState?.completedTracks == 2)
        #expect(client.lastState?.totalTracks == 6)

        // LibriVox finishes and clears its entries while ABS is still running -> activity MUST stay.
        await hub.updateAndSynchronize(source: .librivox, entries: [])
        #expect(client.hasActivity == true)
        #expect(client.endCount == 0)
        #expect(client.lastState?.title == "ABS Book")
        #expect(client.lastState?.activeBookCount == 1)
        #expect(client.lastState?.progress == 0.25)

        // ABS clears too -> now the activity ends.
        await hub.updateAndSynchronize(source: .audiobookshelf, entries: [])
        #expect(client.hasActivity == false)
        #expect(client.endCount == 1)
    }

    /// Catches ABS job -> entry mapping bugs and ensures URLs, server hosts, or usernames
    /// never leak into Lock Screen `failureMessage`.
    @Test func absJobMappingTracksProgressErrorsAndSanitizesCredentials() {
        let server = URL(string: "https://abs.example.com:8443")!
        let tracks = [
            ABSDownloadJob.Track(id: UUID(), url: server.appendingPathComponent("t0.m4b"), name: "0.m4b"),
            ABSDownloadJob.Track(id: UUID(), url: server.appendingPathComponent("t1.m4b"), name: "1.m4b"),
            ABSDownloadJob.Track(id: UUID(), url: server.appendingPathComponent("t2.m4b"), name: "2.m4b"),
            ABSDownloadJob.Track(id: UUID(), url: server.appendingPathComponent("t3.m4b"), name: "3.m4b")
        ]
        var job = ABSDownloadJob(
            id: UUID(),
            bookID: UUID(),
            title: "Project Hail Mary",
            server: server,
            username: "andrei",
            tracks: tracks,
            completed: [0, 1],
            error: nil
        )

        let running = ABSDownloadManager.activityEntry(for: job, fraction: 0.5)
        #expect(running.activityPhase == .downloading)
        #expect(running.completedTracks == 2)
        #expect(running.totalTracks == 4)
        #expect(running.currentTrackFraction == 0.5)
        #expect(running.errorMessage == nil)

        job.error = "Failed to fetch https://abs.example.com:8443/api/items/123?token=secret for andrei"
        let failed = ABSDownloadManager.activityEntry(for: job, fraction: 0)
        #expect(failed.activityPhase == .failed)
        #expect(failed.errorMessage != nil)
        #expect(failed.errorMessage?.contains("https://") == false)
        #expect(failed.errorMessage?.contains("abs.example.com") == false)
        #expect(failed.errorMessage?.contains("andrei") == false)

        let complete = ABSDownloadManager.activityEntry(for: job, fraction: 0, isComplete: true)
        #expect(complete.activityPhase == .complete)
        #expect(complete.completedTracks == 4)
        #expect(complete.totalTracks == 4)
        #expect(complete.errorMessage == nil)
    }

    private func absJob(error: String?) -> ABSDownloadJob {
        let server = URL(string: "https://abs.example.com")!
        return ABSDownloadJob(
            id: UUID(), bookID: UUID(), title: "Old ABS Book", server: server, username: nil,
            tracks: [.init(id: UUID(), url: server.appendingPathComponent("t0.m4b"), name: "0.m4b")],
            completed: [], error: error
        )
    }

    /// Catches a days-old Audiobookshelf failure, restored from its manifest at launch, hijacking
    /// the Live Activity: `.failed` outranks `.complete`, so when a LibriVox download then finished
    /// the activity flipped to "Download paused" and was never ended.
    @Test func restoredAbsFailureDoesNotPinTheActivityAfterLibriVoxCompletes() async {
        let client = HubMockActivityClient()
        let controller = DownloadLiveActivityController(client: client, successDelay: .zero)
        let hub = DownloadLiveActivityHub(controller: controller, isAppActive: { true })

        // Launch: the failed job is restored, nothing failed this session.
        let restored = absJob(error: "The server couldn't send this audio.")
        let restoredEntries = ABSDownloadManager.activityEntries(
            jobs: [restored], fractions: [:], completed: [:], failedThisSession: []
        )
        #expect(restoredEntries.isEmpty)
        await hub.updateAndSynchronize(source: .audiobookshelf, entries: restoredEntries)

        let running = DownloadActivityItem(activityTitle: "LibriVox Book", activityPhase: .downloading,
                                           completedTracks: 0, totalTracks: 1, currentTrackFraction: 0.5,
                                           errorMessage: nil)
        await hub.updateAndSynchronize(source: .librivox, entries: [running])
        #expect(client.hasActivity == true)
        #expect(client.lastState?.phase == .downloading)

        let done = DownloadActivityItem(activityTitle: "LibriVox Book", activityPhase: .complete,
                                        completedTracks: 1, totalTracks: 1, currentTrackFraction: 0,
                                        errorMessage: nil)
        await hub.updateAndSynchronize(source: .librivox, entries: [done])
        #expect(client.lastState?.phase == .complete)
        #expect(client.hasActivity == false)
        #expect(client.endCount == 1)
    }

    /// A failure from this launch still reaches the Lock Screen, and a retried restored job is
    /// reported again: the filter must not hide real, current failures.
    @Test func failuresFromThisSessionAndRetriedJobsAreReported() {
        let failed = absJob(error: "Download interrupted.")
        let live = ABSDownloadManager.activityEntries(
            jobs: [failed], fractions: [:], completed: [:], failedThisSession: [failed.id]
        )
        #expect(live.map(\.activityPhase) == [.failed])

        var retried = failed
        retried.error = nil
        let afterRetry = ABSDownloadManager.activityEntries(
            jobs: [retried], fractions: [retried.bookID: 0.3], completed: [:], failedThisSession: []
        )
        #expect(afterRetry.map(\.activityPhase) == [.downloading])
        #expect(afterRetry.first?.currentTrackFraction == 0.3)
    }

    /// Catches the progress gate comparing against the previous callback: with small chunks every
    /// callback moves under 2 points, so the Live Activity bar never advanced until the track ended.
    @Test func progressGateComparesAgainstTheLastReportedFraction() {
        var lastReported: Double?
        var reports = 0
        for step in 1...100 {
            let next = Double(step) / 100  // 1-point chunks
            if ABSDownloadManager.shouldReportFraction(next: next, lastReported: lastReported) {
                lastReported = next
                reports += 1
            }
        }
        // About every 2 points (floating-point steps may shift a few), and the end exactly once.
        #expect((40...51).contains(reports))
        #expect(lastReported == 1)
        #expect(ABSDownloadManager.shouldReportFraction(next: 1, lastReported: 0.99))
        #expect(!ABSDownloadManager.shouldReportFraction(next: 1, lastReported: 1))
        #expect(!ABSDownloadManager.shouldReportFraction(next: 0.01, lastReported: nil))
    }
}

@MainActor
private final class HubMockActivityClient: DownloadActivityClient {
    let isAuthorized = true
    var hasActivity = false
    var lastState: DownloadActivityAttributes.ContentState?
    var endCount = 0

    func start(
        attributes: DownloadActivityAttributes,
        state: DownloadActivityAttributes.ContentState
    ) throws {
        hasActivity = true
        lastState = state
    }

    func update(state: DownloadActivityAttributes.ContentState) async {
        lastState = state
    }

    func end(state: DownloadActivityAttributes.ContentState?, immediate: Bool) async {
        hasActivity = false
        endCount += 1
        if let state { lastState = state }
    }
}
