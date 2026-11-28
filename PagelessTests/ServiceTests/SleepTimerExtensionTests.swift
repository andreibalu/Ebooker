//
//  SleepTimerExtensionTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// Extend and shake-convert arithmetic. E2E covers one +5 tap; these cover the cases it can't
/// reach: extending after the end passed, and turning End of chapter into a minute timer.
struct SleepTimerExtensionTests {
    private let now = Date(timeIntervalSinceReferenceDate: 50_000)

    // Catches: +5 min adding to "now" instead of the remaining time, which would shorten a timer.
    @Test func extendAddsToTheRemainingTime() {
        let end = now.addingTimeInterval(600)
        #expect(SleepTimerExtension.extendedEnd(currentEnd: end, now: now, by: 300)
            == now.addingTimeInterval(900))
    }

    // Catches: extending an end already in the past (expiry racing the tap) giving a timer that
    // expires at once.
    @Test func extendFromAnEndInThePastCountsFromNow() {
        let end = now.addingTimeInterval(-20)
        #expect(SleepTimerExtension.extendedEnd(currentEnd: end, now: now, by: 300)
            == now.addingTimeInterval(300))
        #expect(SleepTimerExtension.extendedEnd(currentEnd: nil, now: now, by: 300)
            == now.addingTimeInterval(300))
    }

    // Catches: a shake on End of chapter ending 10 min from now (cutting the chapter short) instead
    // of 10 min after the chapter end on the wall clock.
    @Test func convertingEndOfChapterEndsTenMinutesAfterTheChapter() {
        #expect(SleepTimerExtension.endAfterConvertingChapterTimer(
            now: now, chapterRemaining: 240, adding: SleepTimerExtension.shakeIncrement
        ) == now.addingTimeInterval(840))
    }

    // Catches: a negative or NaN chapter remainder (boundary just passed, no chapter list) moving
    // the end before now + 10 min or making it NaN.
    @Test func convertingWithAnUnusableRemainderCountsFromNow() {
        #expect(SleepTimerExtension.endAfterConvertingChapterTimer(now: now, chapterRemaining: -5, adding: 600)
            == now.addingTimeInterval(600))
        #expect(SleepTimerExtension.endAfterConvertingChapterTimer(now: now, chapterRemaining: .nan, adding: 600)
            == now.addingTimeInterval(600))
    }
}
