//
//  PlaybackSettings.swift
//  Pageless
//

import Foundation
import SwiftData

enum LibrarySortOption: String, CaseIterable, Identifiable {
    case recent
    case title
    case author
    case duration
    case dateAdded
    case remainingTime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recent:
            "Recently Played"
        case .title:
            "Title"
        case .author:
            "Author"
        case .duration:
            "Duration"
        case .dateAdded:
            "Date Added"
        case .remainingTime:
            "Remaining Time"
        }
    }
}

/// The search sheet's segments, stored as `AppSettings.librarySearchScope`.
enum LibrarySearchScope: String, CaseIterable, Identifiable {
    case books
    case moments

    var id: String { rawValue }

    var title: String {
        switch self {
        case .books: "Books"
        case .moments: "Moments"
        }
    }
}

/// Order of the Audiobookshelf All Books grid and search results, stored as
/// `AppSettings.absBrowseSort`.
enum ABSBrowseSort: String, CaseIterable {
    case title
    case recentlyAdded
    case author
    case duration
}

enum ResumeBacktrackOption: Double, CaseIterable, Identifiable {
    case exact = 0
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case oneMinute = 60

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .exact:
            "Resume exactly"
        case .fifteenSeconds:
            "Resume 15 seconds earlier"
        case .thirtySeconds:
            "Resume 30 seconds earlier"
        case .oneMinute:
            "Resume 1 minute earlier"
        }
    }
}

enum SkipIntervalOption: Double, CaseIterable, Identifiable {
    case fifteen = 15
    case thirty = 30
    case fortyFive = 45

    var id: Double { rawValue }

    var title: String {
        "\(Int(rawValue)) seconds"
    }
}

enum MomentBacktrackOption: Double, CaseIterable, Identifiable {
    case exact = 0
    case fifteenSeconds = 15
    case thirtySeconds = 30
    case oneMinute = 60
    case twoMinutes = 120

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .exact:
            "Save at current position"
        case .fifteenSeconds:
            "15 seconds earlier"
        case .thirtySeconds:
            "30 seconds earlier"
        case .oneMinute:
            "1 minute earlier"
        case .twoMinutes:
            "2 minutes earlier"
        }
    }
}

enum SleepTimerOption: Double, CaseIterable, Identifiable {
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800
    case sixtyMinutes = 3600
    case endOfChapter = -1

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .fiveMinutes:
            "5 minutes"
        case .fifteenMinutes:
            "15 minutes"
        case .thirtyMinutes:
            "30 minutes"
        case .sixtyMinutes:
            "60 minutes"
        case .endOfChapter:
            "End of chapter"
        }
    }
}

enum SleepTimerRewindOption: Double, CaseIterable, Identifiable {
    case off = 0
    case fifteen = 15
    case thirty = 30
    case sixty = 60

    var id: Double { rawValue }

    var title: String {
        switch self {
        case .off:
            "Off"
        case .fifteen:
            "15 seconds"
        case .thirty:
            "30 seconds"
        case .sixty:
            "60 seconds"
        }
    }
}

/// The custom sleep duration's grid: 1-minute steps up to 30, 5-minute steps beyond, within
/// `minuteRange`.
enum SleepTimerDurationScale {
    static let minuteRange: ClosedRange<Int> = 1...180
    /// The last minute value reached in 1-minute steps.
    static let fineStepLimit = 30
    static let coarseStep = 5

    /// Clamps to `minuteRange` and snaps values above `fineStepLimit` to the nearest 5 minutes.
    static func clamped(_ minutes: Int) -> Int {
        let inRange = min(max(minutes, minuteRange.lowerBound), minuteRange.upperBound)
        guard inRange > fineStepLimit else { return inRange }
        let snapped = Int((Double(inRange) / Double(coarseStep)).rounded()) * coarseStep
        return min(max(snapped, fineStepLimit), minuteRange.upperBound)
    }

    static func steppedUp(_ minutes: Int) -> Int {
        let value = clamped(minutes)
        return clamped(value + (value < fineStepLimit ? 1 : coarseStep))
    }

    static func steppedDown(_ minutes: Int) -> Int {
        let value = clamped(minutes)
        return clamped(value - (value <= fineStepLimit ? 1 : coarseStep))
    }
}

/// The three playback settings the player needs, for code that runs without a view: CarPlay, and a
/// background launch by an `AudioPlaybackIntent` where no scene ever mounts.
struct StoredPlaybackDefaults: Equatable {
    var resumeBacktrack: Double
    var skipBack: Double
    var skipForward: Double

    static func read(from defaults: UserDefaults = .standard) -> StoredPlaybackDefaults {
        StoredPlaybackDefaults(
            resumeBacktrack: defaults.value(for: AppSettings.resumeBacktrackSeconds),
            skipBack: defaults.value(for: AppSettings.skipBackSeconds),
            skipForward: defaults.value(for: AppSettings.skipForwardSeconds)
        )
    }
}

extension AudioPlayerManager {
    /// Gives the player its store and the saved playback settings. Safe to repeat: `ContentView`
    /// and CarPlay call the same pair later and their values win where the user changed a setting.
    func configureFromStorage(modelContext: ModelContext, defaults: UserDefaults = .standard) {
        configure(modelContext: modelContext)
        let stored = StoredPlaybackDefaults.read(from: defaults)
        applyPlaybackDefaults(
            resumeBacktrack: stored.resumeBacktrack,
            skipBack: stored.skipBack,
            skipForward: stored.skipForward
        )
    }
}
