//
//  SleepTimerShakeDetector.swift
//  Pageless
//

import CoreMotion
import Foundation

/// Reports a deliberate shake while the sleep timer wants one. `AudioPlayerManager` starts it only
/// while a timer is armed (or in the grace after expiry) and the setting is on.
@MainActor
protocol SleepTimerShakeDetecting: AnyObject {
    var onShake: (@MainActor () -> Void)? { get set }
    var isRunning: Bool { get }
    func start()
    func stop()
}

/// The shake rule: two peaks of |a| − 1 g above `threshold` within `pairWindow`, then
/// `cooldown` during which nothing counts. A peak is a rising crossing of the threshold, so one
/// spike held over several samples counts once.
struct ShakePeakDetector {
    static let threshold = 2.3
    static let pairWindow: TimeInterval = 0.8
    static let cooldown: TimeInterval = 2

    private var lastPeakAt: TimeInterval?
    private var wasAbove = false
    private var cooldownEndsAt: TimeInterval = -.infinity

    /// Feeds one sample (acceleration in g, timestamp in seconds). True when it completes a shake.
    mutating func process(x: Double, y: Double, z: Double, at time: TimeInterval) -> Bool {
        let net = (x * x + y * y + z * z).squareRoot() - 1
        let isAbove = net > Self.threshold
        defer { wasAbove = isAbove }
        guard time >= cooldownEndsAt else {
            lastPeakAt = nil
            return false
        }
        guard isAbove, !wasAbove else { return false }
        if let last = lastPeakAt, time - last <= Self.pairWindow {
            lastPeakAt = nil
            cooldownEndsAt = time + Self.cooldown
            return true
        }
        lastPeakAt = time
        return false
    }
}

/// `CMMotionManager` accelerometer at 20 Hz. No Info.plist key is needed for the accelerometer.
/// Does nothing where there is no accelerometer (Simulator).
@MainActor
final class CoreMotionShakeDetector: SleepTimerShakeDetecting {
    static let updateInterval: TimeInterval = 1.0 / 20

    var onShake: (@MainActor () -> Void)?
    private(set) var isRunning = false
    private let motion = CMMotionManager()
    private var peaks = ShakePeakDetector()

    func start() {
        guard !isRunning, motion.isAccelerometerAvailable else { return }
        isRunning = true
        peaks = ShakePeakDetector()
        motion.accelerometerUpdateInterval = Self.updateInterval
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let data else { return }
            MainActor.assumeIsolated {
                guard let self, self.isRunning else { return }
                let a = data.acceleration
                if self.peaks.process(x: a.x, y: a.y, z: a.z, at: data.timestamp) {
                    self.onShake?()
                }
            }
        }
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        motion.stopAccelerometerUpdates()
    }
}
