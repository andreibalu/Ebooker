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
