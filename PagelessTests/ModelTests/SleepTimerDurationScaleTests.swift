//
//  SleepTimerDurationScaleTests.swift
//  PagelessTests
//

import Testing
@testable import Pageless

/// The custom duration stepper's grid: 1-min steps to 30, 5-min steps beyond, 1...180.
/// E2E taps it a few times; these cover the edges and the crossing at 30.
struct SleepTimerDurationScaleTests {

    // Catches: 1-min steps continuing past 30 (150 taps to reach 3 h), or 5-min steps below it.
    @Test func stepsByOneMinuteToThirtyAndByFiveBeyond() {
        #expect(SleepTimerDurationScale.steppedUp(1) == 2)
        #expect(SleepTimerDurationScale.steppedUp(29) == 30)
        #expect(SleepTimerDurationScale.steppedUp(30) == 35)
        #expect(SleepTimerDurationScale.steppedUp(35) == 40)
        #expect(SleepTimerDurationScale.steppedDown(35) == 30)
        #expect(SleepTimerDurationScale.steppedDown(30) == 29)
        #expect(SleepTimerDurationScale.steppedDown(2) == 1)
    }

    // Catches: stepping past 1 or 180, so Start arms a 0-min or 3 h 5 min timer.
    @Test func stepsStopAtTheEndsOfTheRange() {
        #expect(SleepTimerDurationScale.steppedDown(1) == 1)
        #expect(SleepTimerDurationScale.steppedUp(180) == 180)
        #expect(SleepTimerDurationScale.minuteRange == 1...180)
    }

    // Catches: an off-grid value (a remembered 45 s timer, a 33 typed in) leaving the stepper
    // off the grid forever, or out of range.
    @Test func clampedSnapsToTheGridInsideTheRange() {
        #expect(SleepTimerDurationScale.clamped(0) == 1)
        #expect(SleepTimerDurationScale.clamped(-10) == 1)
        #expect(SleepTimerDurationScale.clamped(500) == 180)
        #expect(SleepTimerDurationScale.clamped(17) == 17)
        #expect(SleepTimerDurationScale.clamped(33) == 35)
        #expect(SleepTimerDurationScale.clamped(32) == 30)
        #expect(SleepTimerDurationScale.steppedUp(33) == 40)
        #expect(SleepTimerDurationScale.steppedDown(33) == 30)
    }
}
