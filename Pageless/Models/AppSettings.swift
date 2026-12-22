//
//  AppSettings.swift
//  Pageless
//

import SwiftUI

/// The stored key of every user setting. A case's name is the string in `UserDefaults`, so renaming
/// a case drops what users saved. The E2E reset clears all of them.
enum AppSettingKey: String, CaseIterable {
    // Playback
    case resumeBacktrackSeconds
    case skipBackSeconds
    case skipForwardSeconds
    case momentBacktrackSeconds
    case playerScrubberShowsChapter
    case defaultPlaybackRate
    case defaultEqualizerConfigurationJSON
    case sleepTimerRewindSeconds
    case lastSleepTimerSeconds
    case sleepTimerShakeToExtend
    // Library tabs and search
    case librarySortOption
    case librarySortReversed
    case favoritesSortOption
    case favoritesSortReversed
    case libraryHideFinished
    case librarySearchScope
    // Shelves
    case startOnFreeBooks
    case shelvesSource
    case librivoxSort
    case freeBooksCollectionsHidden
    case absSelectedLibraryID
    case absBrowseSort
    // Reading activity
    case dailyListeningGoalMinutes
    case readingHeatmapPalette
    // AI
    case useLocalAIFeatures
    case useSmartMomentNaming
    case useSmartSummary
    case shortenSummary
    case welcomeBackCards
    case welcomeBackRecaps
    // App
    case appAppearance
    case iCloudSyncEnabled
    case iCloudAudioEnabled
}

/// One user setting: its stored key and the value it has until the user changes it. Only this file
/// can make one, so a key, its type and its default exist once.
struct AppSetting<Value> {
    let key: AppSettingKey
    let defaultValue: Value

    fileprivate init(_ key: AppSettingKey, default defaultValue: Value) {
        self.key = key
        self.defaultValue = defaultValue
    }
}

/// Every user setting. Views bind with `@AppStorage(AppSettings.x) private var x`; other code reads
/// `defaults.value(for: AppSettings.x)`. SwiftLint rejects a key spelled any other way. All of them
/// are per device and never sync.
enum AppSettings {
    // MARK: Playback

    static let resumeBacktrackSeconds = AppSetting(
        .resumeBacktrackSeconds, default: ResumeBacktrackOption.oneMinute.rawValue
    )
    static let skipBackSeconds = AppSetting(.skipBackSeconds, default: SkipIntervalOption.thirty.rawValue)
    static let skipForwardSeconds = AppSetting(.skipForwardSeconds, default: SkipIntervalOption.thirty.rawValue)
    static let momentBacktrackSeconds = AppSetting(
        .momentBacktrackSeconds, default: MomentBacktrackOption.exact.rawValue
    )
    static let playerScrubberShowsChapter = AppSetting(.playerScrubberShowsChapter, default: false)
    /// The speed a new book starts at. Code reads it through `AudioDefaults`, which normalizes it.
    static let defaultPlaybackRate = AppSetting(.defaultPlaybackRate, default: 1.0)
    /// `EqualizerConfigurationCodec` JSON, empty for flat: the EQ a new book starts with, Mono and
    /// Leveling included. Code reads it through `AudioDefaults`, which decodes it.
    static let defaultEqualizerConfigurationJSON = AppSetting(.defaultEqualizerConfigurationJSON, default: "")
    /// How far a minute timer's natural expiry steps back (`SleepTimerRewindOption`).
    static let sleepTimerRewindSeconds = AppSetting(
        .sleepTimerRewindSeconds, default: SleepTimerRewindOption.thirty.rawValue
    )
    /// The user's last armed choice in seconds. 0 means none, -1 is End of chapter.
    static let lastSleepTimerSeconds = AppSetting(.lastSleepTimerSeconds, default: 0.0)
    /// Shake to add 10 minutes while a timer runs.
    static let sleepTimerShakeToExtend = AppSetting(.sleepTimerShakeToExtend, default: false)

    // MARK: Library tabs and search

    /// `LibrarySortOption` raw value. Each tab keeps its own sort and direction.
    static let librarySortOption = AppSetting(.librarySortOption, default: LibrarySortOption.recent.rawValue)
    static let librarySortReversed = AppSetting(.librarySortReversed, default: false)
    static let favoritesSortOption = AppSetting(.favoritesSortOption, default: LibrarySortOption.recent.rawValue)
    static let favoritesSortReversed = AppSetting(.favoritesSortReversed, default: false)
    /// Finished books stay out of the Library grid while Status is All.
    static let libraryHideFinished = AppSetting(.libraryHideFinished, default: false)
    /// `LibrarySearchScope` raw value: the scope the search sheet opens on.
    static let librarySearchScope = AppSetting(.librarySearchScope, default: LibrarySearchScope.books.rawValue)

    // MARK: Shelves

    /// Shelves is the first tab and the one the app opens on.
    static let startOnFreeBooks = AppSetting(.startOnFreeBooks, default: false)
    /// Resolve it with `ShelvesSourcePreference`: the stored source may no longer be configured.
    static let shelvesSource = AppSetting(.shelvesSource, default: ShelvesSourcePreference.defaultSourceID)
    /// `LibriVoxSort` raw value. Never `.relevance`.
    static let librivoxSort = AppSetting(.librivoxSort, default: LibriVoxSort.title.rawValue)
    static let freeBooksCollectionsHidden = AppSetting(.freeBooksCollectionsHidden, default: false)
    static let absSelectedLibraryID = AppSetting(.absSelectedLibraryID, default: "")
    static let absBrowseSort = AppSetting(.absBrowseSort, default: ABSBrowseSort.title)

    // MARK: Reading activity

    /// 0 is Off.
    static let dailyListeningGoalMinutes = AppSetting(.dailyListeningGoalMinutes, default: 0)
    /// `HeatmapPalette` raw value.
    static let readingHeatmapPalette = AppSetting(.readingHeatmapPalette, default: HeatmapPalette.amber.rawValue)

    // MARK: AI

    static let useLocalAIFeatures = AppSetting(.useLocalAIFeatures, default: false)
    static let useSmartMomentNaming = AppSetting(.useSmartMomentNaming, default: false)
    static let useSmartSummary = AppSetting(.useSmartSummary, default: false)
    static let shortenSummary = AppSetting(.shortenSummary, default: false)
    /// The welcome-back card on book detail. Off hides the card, AI recap included.
    static let welcomeBackCards = AppSetting(.welcomeBackCards, default: true)
    static let welcomeBackRecaps = AppSetting(.welcomeBackRecaps, default: true)

    // MARK: App

    static let appAppearance = AppSetting(.appAppearance, default: AppAppearance.system)
    /// What the user asked for. Whether sync is on this launch is `IcloudSyncGate.isEnabled()`.
    static let iCloudSyncEnabled = AppSetting(.iCloudSyncEnabled, default: false)
    /// Store each new book's audio in iCloud as it is added.
    static let iCloudAudioEnabled = AppSetting(.iCloudAudioEnabled, default: false)
}

// MARK: - Views

extension AppStorage {
    init(_ setting: AppSetting<Value>) where Value == Bool {
        self.init(wrappedValue: setting.defaultValue, setting.key.rawValue)
    }

    init(_ setting: AppSetting<Value>) where Value == Int {
        self.init(wrappedValue: setting.defaultValue, setting.key.rawValue)
    }

    init(_ setting: AppSetting<Value>) where Value == Double {
        self.init(wrappedValue: setting.defaultValue, setting.key.rawValue)
    }

    init(_ setting: AppSetting<Value>) where Value == String {
        self.init(wrappedValue: setting.defaultValue, setting.key.rawValue)
    }

    init(_ setting: AppSetting<Value>) where Value: RawRepresentable, Value.RawValue == String {
        self.init(wrappedValue: setting.defaultValue, setting.key.rawValue)
    }
}

// MARK: - Code without a view

/// The typed getters see launch arguments, which arrive as strings: `object(forKey:)` only answers
/// whether anything is stored.
extension UserDefaults {
    func isSet<Value>(_ setting: AppSetting<Value>) -> Bool {
        object(forKey: setting.key.rawValue) != nil
    }

    func value(for setting: AppSetting<Bool>) -> Bool {
        isSet(setting) ? bool(forKey: setting.key.rawValue) : setting.defaultValue
    }

    func value(for setting: AppSetting<Double>) -> Double {
        isSet(setting) ? double(forKey: setting.key.rawValue) : setting.defaultValue
    }

    func value(for setting: AppSetting<String>) -> String {
        string(forKey: setting.key.rawValue) ?? setting.defaultValue
    }

    func set(_ value: Bool, for setting: AppSetting<Bool>) {
        set(value, forKey: setting.key.rawValue)
    }

    func set(_ value: Double, for setting: AppSetting<Double>) {
        set(value, forKey: setting.key.rawValue)
    }

    func set(_ value: String, for setting: AppSetting<String>) {
        set(value, forKey: setting.key.rawValue)
    }

    func set<Value: RawRepresentable>(_ value: Value, for setting: AppSetting<Value>) where Value.RawValue == String {
        set(value.rawValue, forKey: setting.key.rawValue)
    }
}
