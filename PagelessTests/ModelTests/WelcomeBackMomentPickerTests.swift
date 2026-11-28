//
//  WelcomeBackMomentPickerTests.swift
//  PagelessTests
//
//  The welcome-back card shows the listener's latest moment at or before the saved position.
//  E2E seeds one moment, so it can't tell a wrong pick among several. Failure modes covered:
//  1. A moment ahead on the same track (saved after a later scrub back) is picked.
//  2. A moment on a later track is picked.
//  3. Ordering by position instead of createdAt picks an older moment.
//  4. Equal createdAt picks the earlier position, not the later one.
//  5. Empty input or nothing behind the position returns a moment instead of nil.
//  6. A moment exactly at the saved position is dropped.
//  7. Preview prefers notes over the quote, or shows a blank quote instead of the notes.
//

import Foundation
import Testing
@testable import Pageless

struct WelcomeBackMomentPickerTests {
    private typealias Candidate = WelcomeBackMomentPicker.Candidate
    private let base = Date(timeIntervalSince1970: 1_000_000)

    private func candidate(_ track: Int, _ time: Double, createdOffset: TimeInterval) -> Candidate {
        Candidate(id: UUID(), trackIndex: track, time: time, createdAt: base.addingTimeInterval(createdOffset))
    }

    @Test func skipsMomentAheadOnSameTrack() {
        let behind = candidate(2, 100, createdOffset: 0)
        let ahead = candidate(2, 300, createdOffset: 50)
        let picked = WelcomeBackMomentPicker.latest(in: [behind, ahead], trackIndex: 2, time: 200)
        #expect(picked == behind)
    }

    @Test func skipsMomentOnLaterTrack() {
        let earlierTrack = candidate(1, 900, createdOffset: 0)
        let laterTrack = candidate(3, 10, createdOffset: 50)
        let picked = WelcomeBackMomentPicker.latest(in: [laterTrack, earlierTrack], trackIndex: 2, time: 200)
        #expect(picked == earlierTrack)
    }

    @Test func picksNewestByCreatedAtNotPosition() {
        let older = candidate(2, 150, createdOffset: 0)
        let newer = candidate(0, 10, createdOffset: 60)
        let picked = WelcomeBackMomentPicker.latest(in: [older, newer], trackIndex: 2, time: 200)
        #expect(picked == newer)
    }

    @Test func breaksCreatedAtTieByLaterPosition() {
        let early = candidate(1, 500, createdOffset: 0)
        let lateSameTrack = candidate(2, 50, createdOffset: 0)
        let lateLaterTime = candidate(2, 120, createdOffset: 0)
        let picked = WelcomeBackMomentPicker.latest(
            in: [lateLaterTime, early, lateSameTrack], trackIndex: 2, time: 200)
        #expect(picked == lateLaterTime)
    }

    @Test func returnsNilWhenEmptyOrAllAhead() {
        #expect(WelcomeBackMomentPicker.latest(in: [], trackIndex: 0, time: 0) == nil)
        let ahead = candidate(0, 50, createdOffset: 0)
        #expect(WelcomeBackMomentPicker.latest(in: [ahead], trackIndex: 0, time: 10) == nil)
    }

    @Test func includesMomentAtSavedPosition() {
        let exact = candidate(1, 42, createdOffset: 0)
        #expect(WelcomeBackMomentPicker.latest(in: [exact], trackIndex: 1, time: 42) == exact)
    }

    @Test func previewPrefersQuoteThenNotes() {
        #expect(WelcomeBackMomentPicker.preview(quoteLine: "A quote", notes: "A note") == "A quote")
        #expect(WelcomeBackMomentPicker.preview(quoteLine: "  \n", notes: " A note ") == "A note")
        #expect(WelcomeBackMomentPicker.preview(quoteLine: nil, notes: "A note") == "A note")
        #expect(WelcomeBackMomentPicker.preview(quoteLine: nil, notes: "   ") == nil)
        #expect(WelcomeBackMomentPicker.preview(quoteLine: nil, notes: nil) == nil)
    }
}
