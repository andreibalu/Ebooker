//
//  PlayLatestBookIntent.swift
//  Pageless
//
//  Compiled into the app and the widget extension. `UnpagedAppShortcuts` stays app-only in
//  AudiobookIntents.swift. An `AudioPlaybackIntent` runs in the app process, so `perform()` calls
//  the play engine through `IntentBridge` without foregrounding the app; in the extension the bridge
//  is empty and nothing happens.
//

import AppIntents

struct PlayLatestBookIntent: AppIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play Latest Book"
    static let description = IntentDescription("Plays your most recently listened audiobook in Unpaged.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentBridge.logProcess("PlayLatestBookIntent")
        try await IntentBridge.playLatestBook?()
        return .result()
    }
}
