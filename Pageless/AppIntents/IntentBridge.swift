//
//  IntentBridge.swift
//  Pageless
//
//  Compiled into the app and the widget extension. The shared intents (Play/Pause, Play Latest Book,
//  Save Moment control, Sleep Timer control) call through these closures, which only the app
//  process sets (`AppDelegate.init`). In the extension they stay nil and the intents do nothing:
//  a play or save queued for a later launch would fire at a surprise moment. Keep anything that
//  pulls `AudioPlayerManager` or SwiftData out of this file and the intent files.
//

import AppIntents
import Foundation
import OSLog

/// Failures a playback intent reports. Each message is one short sentence that Siri, Shortcuts or
/// Control Center can show as is.
enum PlaybackIntentError: Error, CustomLocalizedStringResourceConvertible {
    /// Protected data (SwiftData's store, book files) can't be read before the first unlock.
    case deviceLocked
    case nothingToPlay
    case nothingPlaying
    case unavailable(reason: String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .deviceLocked: "Unlock your iPhone to use Unpaged."
        case .nothingToPlay: "Start a book in Unpaged first."
        case .nothingPlaying: "No audiobook is playing in Unpaged."
        case .unavailable(let reason): LocalizedStringResource(stringLiteral: reason)
        }
    }
}

@MainActor
enum IntentBridge {
    /// `nil` toggles; `true` plays (resuming the loaded book or starting the latest); `false` pauses.
    static var togglePlayback: (@MainActor (_ target: Bool?) async throws -> Void)?
    static var playLatestBook: (@MainActor () async throws -> Void)?
    static var saveMoment: (@MainActor () async throws -> Void)?
    /// Cancels an active sleep timer, else arms the last-used one.
    static var toggleSleepTimer: (@MainActor () async throws -> Void)?

    private static let log = Logger(subsystem: "andreibaludev.Pageless", category: "intents")

    /// Call first in every shared `perform()`. The bundle path ends in `.app` for the app process and
    /// `.appex` for the widget extension, which is how the owner confirms on a physical iPhone where
    /// a Control Center or Lock Screen tap ran.
    static func logProcess(_ intent: String) {
        let hasBridge = playLatestBook != nil
        log.debug("\(intent, privacy: .public) bundlePath=\(Bundle.main.bundlePath, privacy: .public) hasBridge=\(hasBridge, privacy: .public)")
    }
}
