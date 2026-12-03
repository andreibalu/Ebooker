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

/// `@AppStorage` keys of the Library tab's filters, sort direction and search sheet.
enum LibrarySettingsKey {
    /// Bool: finished books stay out of the Library grid while Status is All.
    static let hideFinished = "libraryHideFinished"
    /// Bool: the Library tab's sort runs in the opposite direction.
    static let librarySortReversed = "librarySortReversed"
    /// Bool: the Favorites tab's sort runs in the opposite direction.
    static let favoritesSortReversed = "favoritesSortReversed"
    /// `LibrarySearchScope` raw value: the scope the search sheet opens on.
    static let searchScope = LibrarySearchScope.storageKey
}

/// The search sheet's segments, stored under `LibrarySettingsKey.searchScope`.
enum LibrarySearchScope: String, CaseIterable, Identifiable {
    case books
    case moments

    /// The `@AppStorage` key that remembers the last scope.
    static let storageKey = "librarySearchScope"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .books: "Books"
        case .moments: "Moments"
        }
    }
}

/// Order of the Audiobookshelf All Books grid and search results, stored in
/// `@AppStorage("absBrowseSort")`.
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

/// `@AppStorage` keys of the sleep timer. The UI and `AudioPlayerManager` both read them.
enum SleepTimerSettingsKey: String {
    /// Double: how far a minute timer's natural expiry steps back (`SleepTimerRewindOption`).
    case rewindSeconds = "sleepTimerRewindSeconds"
    /// Double: the user's last armed choice in seconds. 0 or unset means none, -1 is End of chapter.
    case lastSeconds = "lastSleepTimerSeconds"
    /// Bool: shake to add 10 minutes while a timer runs. Default off.
    case shakeToExtend = "sleepTimerShakeToExtend"
}

enum SleepTimerRewindOption: Double, CaseIterable, Identifiable {
    case off = 0
    case fifteen = 15
    case thirty = 30
    case sixty = 60

    /// Used while `SleepTimerSettingsKey.rewindSeconds` is unset.
    static let defaultOption: SleepTimerRewindOption = .thirty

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

enum AISettingsKey: String {
    case welcomeBackRecaps
}

/// `@AppStorage` keys of playback preferences that aren't AI features.
enum PlaybackSettingKey: String {
    /// Bool, default on: the welcome-back card on book detail. Off hides the card, AI recap included.
    case welcomeBackCards
    /// Double, default 1.0: the speed a new book starts at. Device-local; `AudioDefaults` reads it.
    case defaultPlaybackRate
    /// String (`EqualizerConfigurationCodec` JSON), default flat: the EQ a new book starts with,
    /// Mono and Leveling included. Device-local; `AudioDefaults` reads it.
    case defaultEqualizerConfigurationJSON
}

/// The three playback settings the views keep in `@AppStorage`, read straight from `UserDefaults`
/// (same keys and defaults) for code that runs without a view: CarPlay, and a background launch
/// by an `AudioPlaybackIntent` where no scene ever mounts.
struct StoredPlaybackDefaults: Equatable {
    var resumeBacktrack: Double
    var skipBack: Double
    var skipForward: Double

    static func read(from defaults: UserDefaults = .standard) -> StoredPlaybackDefaults {
        func value(_ key: String, fallback: Double) -> Double {
            defaults.object(forKey: key) != nil ? defaults.double(forKey: key) : fallback
        }
        return StoredPlaybackDefaults(
            resumeBacktrack: value("resumeBacktrackSeconds", fallback: ResumeBacktrackOption.oneMinute.rawValue),
            skipBack: value("skipBackSeconds", fallback: SkipIntervalOption.thirty.rawValue),
            skipForward: value("skipForwardSeconds", fallback: SkipIntervalOption.thirty.rawValue)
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
