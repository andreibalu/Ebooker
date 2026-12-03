//
//  PlaybackControls.swift
//  PagelessDownloadActivity
//
//  iOS 18 Control Center and Lock Screen controls. Their intents (`ControlIntents.swift`) are
//  `AudioPlaybackIntent`s, so iOS runs them in the app process; the extension only draws the
//  controls and reads `isPlaying` from the Continue Listening snapshot.
//

import AppIntents
import SwiftUI
import WidgetKit

struct PlayPauseControl: ControlWidget {
    static let kind = "andreibaludev.Pageless.control.playPause"

    struct Provider: ControlValueProvider {
        var previewValue: Bool { false }

        func currentValue() async throws -> Bool {
            ListeningSnapshot.current()?.playing ?? false
        }
    }

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind, provider: Provider()) { isPlaying in
            ControlWidgetToggle(
                "Unpaged",
                isOn: isPlaying,
                action: TogglePlaybackIntent()
            ) { isOn in
                Label(isOn ? "Playing" : "Paused", systemImage: isOn ? "pause.fill" : "play.fill")
            }
            .tint(.orange)
        }
        .displayName("Play / Pause")
        .description("Plays or pauses your latest audiobook in Unpaged.")
    }
}

struct SaveMomentControl: ControlWidget {
    static let kind = "andreibaludev.Pageless.control.saveMoment"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SaveMomentControlIntent()) {
                Label("Save Moment", systemImage: "bookmark.fill")
            }
            .tint(.orange)
        }
        .displayName("Save Moment")
        .description("Saves a moment at your current position in Unpaged.")
    }
}

struct SleepTimerControl: ControlWidget {
    static let kind = "andreibaludev.Pageless.control.sleepTimer"

    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: Self.kind) {
            ControlWidgetButton(action: SetSleepTimerIntent()) {
                Label("Sleep Timer", systemImage: "moon.zzz.fill")
            }
            .tint(.indigo)
        }
        .displayName("Sleep Timer")
        .description("Starts your last-used sleep timer, or cancels the running one.")
    }
}
