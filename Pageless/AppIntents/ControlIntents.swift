//
//  ControlIntents.swift
//  Pageless
//
//  Intents behind the Control Center / Lock Screen controls and the Continue Listening widget's
//  Play button. Compiled into the app and the widget extension; all three are
//  `AudioPlaybackIntent`s, so iOS runs them in the app process, launching it in the background when
//  it is terminated. Out of process (no `IntentBridge` closures) they do nothing.
//

import AppIntents

/// Play/Pause. `value` is the state the user asked for, so a stale control can't invert it.
struct TogglePlaybackIntent: SetValueIntent, AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Play or Pause"
    static let description = IntentDescription("Plays your latest book in Unpaged, or pauses it.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    @Parameter(title: "Playing")
    var value: Bool

    init() {}

    init(value: Bool) {
        self.value = value
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentBridge.logProcess("TogglePlaybackIntent")
        try await IntentBridge.togglePlayback?(value)
        return .result()
    }
}

struct SaveMomentControlIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Save Moment"
    static let description = IntentDescription("Saves a moment at your current listening position in Unpaged.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentBridge.logProcess("SaveMomentControlIntent")
        try await IntentBridge.saveMoment?()
        return .result()
    }
}

struct SetSleepTimerIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "Sleep Timer"
    static let description = IntentDescription("Cancels the running sleep timer, or starts your last-used one.")
    static var openAppWhenRun: Bool = false
    static var isDiscoverable: Bool = false

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentBridge.logProcess("SetSleepTimerIntent")
        try await IntentBridge.toggleSleepTimer?()
        return .result()
    }
}
