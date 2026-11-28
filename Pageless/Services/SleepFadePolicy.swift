//
//  SleepFadePolicy.swift
//  Pageless
//

import Foundation

/// The sleep timer's fade-out: how long it lasts and how loud each moment is. The manager's
/// stepper applies it to `AVPlayer.volume`. See `docs/ios/playback.md` → Sleep timer.
enum SleepFadePolicy {
    static let maximumWindow: TimeInterval = 12
    /// Short timers fade over this share of their length instead.
    static let windowFraction = 0.25
    /// The stepper's tick, 10 Hz.
    static let stepInterval: TimeInterval = 0.1

    /// Fade length for a timer armed for `armedSeconds` (wall clock). 0 when unusable.
    static func window(forArmedSeconds armedSeconds: TimeInterval) -> TimeInterval {
        guard armedSeconds.isFinite, armedSeconds > 0 else { return 0 }
        return min(maximumWindow, armedSeconds * windowFraction)
    }

    /// Equal-power curve: 1 at `remaining >= window`, 0 at `remaining <= 0`. An unreadable
    /// `remaining` keeps full volume, so a bad clock reading never mutes the book.
    static func volume(remaining: TimeInterval, window: TimeInterval) -> Float {
        guard !remaining.isNaN else { return 1 }
        guard remaining > 0 else { return 0 }
        guard window.isFinite, window > 0, remaining < window else { return 1 }
        return Float(sin(Double.pi / 2 * remaining / window))
    }

    /// Play inside the fade window restarts the fade from full volume: the end moves to at least
    /// `now + window`. Outside the window the end stays.
    static func endAfterPlay(currentEnd: Date, now: Date, window: TimeInterval) -> Date {
        max(currentEnd, now.addingTimeInterval(max(window, 0)))
    }
}

/// Extend and shake-convert arithmetic for the sleep timer.
enum SleepTimerExtension {
    /// What a shake adds.
    static let shakeIncrement: TimeInterval = 10 * 60

    /// Extending adds to the time left; an end already past counts from now.
    static func extendedEnd(currentEnd: Date?, now: Date, by delta: TimeInterval) -> Date {
        max(currentEnd ?? now, now).addingTimeInterval(delta)
    }

    /// End of chapter turned into a minute timer by a shake: `adding` after the chapter end on the
    /// wall clock (`chapterRemaining` is already speed-adjusted).
    static func endAfterConvertingChapterTimer(
        now: Date,
        chapterRemaining: TimeInterval,
        adding: TimeInterval
    ) -> Date {
        let remaining = chapterRemaining.isFinite ? max(chapterRemaining, 0) : 0
        return now.addingTimeInterval(remaining + adding)
    }
}
