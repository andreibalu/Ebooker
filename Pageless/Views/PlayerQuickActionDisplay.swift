//
//  PlayerQuickActionDisplay.swift
//  Pageless
//

import Foundation

enum PlayerQuickActionDisplay {
    static func playbackRateTitle(for rate: Double) -> String {
        "\(formattedRateNumber(rate))x"
    }

    static func playbackRateSymbolTitle(for rate: Double) -> String {
        "\(formattedRateNumber(rate))×"
    }

    private static func formattedRateNumber(_ rate: Double) -> String {
        let rounded = (rate * 100).rounded() / 100

        if rounded == rounded.rounded() {
            return "\(Int(rounded))"
        }

        let oneDecimal = (rounded * 10).rounded() / 10
        if abs(rounded - oneDecimal) < 0.0001 {
            return String(format: "%.1f", rounded)
        }

        return String(format: "%.2f", rounded)
    }

    static func sleepTimerTitle(endsAt: Date?, now: Date = Date()) -> String {
        guard let endsAt else {
            return "Sleep Timer"
        }

        let remainingSeconds = max(0, Int(ceil(endsAt.timeIntervalSince(now))))
        let minutes = remainingSeconds / 60
        let seconds = remainingSeconds % 60

        return "\(minutes):\(String(format: "%02d", seconds))"
    }

    static func lastUsedSleepTimerTitle(seconds: Double) -> String? {
        if seconds == SleepTimerOption.endOfChapter.rawValue {
            return "Last used: End of chapter"
        }
        guard seconds.isFinite, seconds > 0 else {
            return nil
        }
        let minutes = max(1, Int((seconds / 60).rounded()))
        return "Last used: \(minutes) min"
    }
}
