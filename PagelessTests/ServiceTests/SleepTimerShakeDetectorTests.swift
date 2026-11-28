//
//  SleepTimerShakeDetectorTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// The shake rule (two peaks above ~2.3 g net of gravity within 0.8 s, then a 2 s cooldown).
/// Only a physical iPhone can shake, so the rule is checked here on recorded-style samples.
struct SleepTimerShakeDetectorTests {

    /// One accelerometer sample with `net` g above gravity along z (|a| − 1 g = net).
    private func sample(_ detector: inout ShakePeakDetector, net: Double, at time: TimeInterval) -> Bool {
        detector.process(x: 0, y: 0, z: 1 + net, at: time)
    }

    // Catches: a single jolt (setting the phone down, rolling over) extending the timer.
    @Test func oneSpikeIsNotAShake() {
        var detector = ShakePeakDetector()
        #expect(!sample(&detector, net: 3, at: 0))
        #expect(!sample(&detector, net: 0, at: 0.05))
        #expect(!sample(&detector, net: 0, at: 1))
    }

    // Catches: one long spike held over several samples counting as two peaks.
    @Test func aSpikeHeldOverSeveralSamplesIsOnePeak() {
        var detector = ShakePeakDetector()
        #expect(!sample(&detector, net: 3, at: 0))
        #expect(!sample(&detector, net: 3, at: 0.05))
        #expect(!sample(&detector, net: 3, at: 0.10))
    }

    // Catches: a deliberate back-and-forth shake not being recognised.
    @Test func twoPeaksWithinTheWindowAreAShake() {
        var detector = ShakePeakDetector()
        #expect(!sample(&detector, net: 3, at: 0))
        #expect(!sample(&detector, net: 0.2, at: 0.2))
        #expect(sample(&detector, net: 2.6, at: 0.5))
    }

    // Catches: two unrelated bumps a second apart counting as a shake.
    @Test func peaksFurtherApartThanTheWindowAreNotAShake() {
        var detector = ShakePeakDetector()
        #expect(!sample(&detector, net: 3, at: 0))
        #expect(!sample(&detector, net: 0, at: 0.4))
        #expect(!sample(&detector, net: 3, at: 0.9))
    }

    // Catches: peaks below the threshold (walking, a bumpy bed) counting.
    @Test func gentleMovementIsNotAShake() {
        var detector = ShakePeakDetector()
        for index in 0..<40 {
            let time = Double(index) * 0.05
            #expect(!sample(&detector, net: index.isMultiple(of: 2) ? 2.0 : 0, at: time))
        }
    }

    // Catches: one long shake adding 10 min several times (no cooldown), or a shake after the
    // cooldown being ignored.
    @Test func aCooldownFollowsEachShake() {
        var detector = ShakePeakDetector()
        _ = sample(&detector, net: 3, at: 0)
        _ = sample(&detector, net: 0, at: 0.1)
        #expect(sample(&detector, net: 3, at: 0.2))
        for (index, time) in stride(from: 0.3, to: 2.2, by: 0.1).enumerated() {
            #expect(!sample(&detector, net: index.isMultiple(of: 2) ? 0 : 3, at: time))
        }
        _ = sample(&detector, net: 0, at: 2.3)
        _ = sample(&detector, net: 3, at: 2.4)
        _ = sample(&detector, net: 0, at: 2.5)
        #expect(sample(&detector, net: 3, at: 2.6))
    }
}
