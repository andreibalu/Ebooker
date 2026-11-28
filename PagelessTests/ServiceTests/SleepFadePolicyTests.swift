//
//  SleepFadePolicyTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// The sleep fade's pure rules. E2E compresses timers to seconds and can't hear volume, so a wrong
/// curve or window only shows up here.
struct SleepFadePolicyTests {

    // Catches: a short timer fading for 12 s of its 20 s (the window must be a quarter of short
    // timers), or long timers fading longer than 12 s.
    @Test func windowIsAQuarterOfShortTimersAndCapsAtTwelveSeconds() {
        #expect(SleepFadePolicy.window(forArmedSeconds: 20) == 5)
        #expect(SleepFadePolicy.window(forArmedSeconds: 48) == 12)
        #expect(SleepFadePolicy.window(forArmedSeconds: 3600) == 12)
    }

    // Catches: a zero, negative or NaN duration producing a NaN window, which would make every
    // volume NaN (silence on some routes).
    @Test func unusableArmedDurationsGiveNoWindow() {
        #expect(SleepFadePolicy.window(forArmedSeconds: 0) == 0)
        #expect(SleepFadePolicy.window(forArmedSeconds: -5) == 0)
        #expect(SleepFadePolicy.window(forArmedSeconds: .nan) == 0)
        #expect(SleepFadePolicy.window(forArmedSeconds: .infinity) == 0)
    }

    // Catches: the fade starting early (below 1 before the window) or leaving sound at expiry.
    @Test func volumeIsFullBeforeTheWindowAndSilentAtTheEnd() {
        #expect(SleepFadePolicy.volume(remaining: 30, window: 12) == 1)
        #expect(SleepFadePolicy.volume(remaining: 12, window: 12) == 1)
        #expect(SleepFadePolicy.volume(remaining: 0, window: 12) == 0)
        #expect(SleepFadePolicy.volume(remaining: -3, window: 12) == 0)
    }

    // Catches: a linear ramp (which sounds like it drops off a cliff at the end) instead of the
    // equal-power curve, and a curve that rises again anywhere inside the window.
    @Test func volumeFollowsAnEqualPowerCurveThatOnlyFalls() {
        let half = SleepFadePolicy.volume(remaining: 6, window: 12)
        #expect(abs(Double(half) - sqrt(0.5)) < 0.001)
        var previous: Float = 1
        for step in stride(from: 12.0, through: 0, by: -0.1) {
            let volume = SleepFadePolicy.volume(remaining: step, window: 12)
            #expect(volume <= previous)
            #expect((0...1).contains(volume))
            previous = volume
        }
    }

    // Catches: a timer with no fade window (or a NaN reading) fading or muting while time remains.
    @Test func noWindowOrUnreadableTimeKeepsFullVolumeUntilTheEnd() {
        #expect(SleepFadePolicy.volume(remaining: 1, window: 0) == 1)
        #expect(SleepFadePolicy.volume(remaining: 0, window: 0) == 0)
        #expect(SleepFadePolicy.volume(remaining: .nan, window: 12) == 1)
    }

    // Catches: Play inside the fade window resuming at a low volume or expiring a second later,
    // and Play outside the window shortening or lengthening the timer.
    @Test func playInsideTheWindowRestartsTheFadeFromFull() {
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let insideWindow = now.addingTimeInterval(3)
        #expect(SleepFadePolicy.endAfterPlay(currentEnd: insideWindow, now: now, window: 12)
            == now.addingTimeInterval(12))
        let beforeWindow = now.addingTimeInterval(300)
        #expect(SleepFadePolicy.endAfterPlay(currentEnd: beforeWindow, now: now, window: 12) == beforeWindow)
    }
}
