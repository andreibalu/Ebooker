//
//  AudioDefaultsTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// Pure rules behind the global audio defaults. The seeding sites, the sheets and the
/// reset path are covered by E2E.
struct AudioDefaultsTests {
    private func makeDefaults() -> UserDefaults {
        let suite = "audio-defaults-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    private let spoken = EqualizerConfiguration(
        isEnabled: false,
        preset: .custom,
        preampDB: 6,
        bandGainsDB: [1, 2, 3, 4, 5],
        monoDownmix: true,
        loudnessLeveling: true
    )

    /// Fails if the two new synced columns aren't mapped in the getter or setter: Mono and
    /// Leveling would silently reset on every relaunch.
    @Test func bookPersistsMonoAndLevelingThroughItsColumns() {
        let book = Audiobook(title: "T", folderName: "t")
        #expect(book.equalizerConfiguration.monoDownmix == false)
        #expect(book.equalizerConfiguration.loudnessLeveling == false)

        book.equalizerConfiguration = spoken
        #expect(book.equalizerConfiguration == spoken)

        book.equalizerConfiguration = .flat
        #expect(book.equalizerConfiguration == .flat)
    }

    /// Fails if the default is stored without Mono or Leveling, or a missing key doesn't fall
    /// back to 1.0× and flat: a fresh install or a reset would seed garbage.
    @Test func defaultsRoundTripAndFallBackToFactoryValues() {
        let defaults = makeDefaults()
        #expect(AudioDefaults.playbackRate(in: defaults) == 1.0)
        #expect(AudioDefaults.equalizerConfiguration(in: defaults) == .flat)
        #expect(AudioDefaults.isCustomized(in: defaults) == false)

        AudioDefaults.setPlaybackRate(1.35, in: defaults)
        AudioDefaults.setEqualizerConfiguration(spoken, in: defaults)
        #expect(AudioDefaults.playbackRate(in: defaults) == 1.35)
        #expect(AudioDefaults.equalizerConfiguration(in: defaults) == spoken)
        #expect(AudioDefaults.isCustomized(in: defaults))

        AudioDefaults.reset(in: defaults)
        #expect(AudioDefaults.playbackRate(in: defaults) == 1.0)
        #expect(AudioDefaults.equalizerConfiguration(in: defaults) == .flat)
        #expect(AudioDefaults.isCustomized(in: defaults) == false)
    }

    /// Fails if a corrupt stored value or an out-of-range speed reaches a new book.
    @Test func unreadableOrOutOfRangeStoredValuesFallBack() {
        let defaults = makeDefaults()
        defaults.set("not json", forKey: PlaybackSettingKey.defaultEqualizerConfigurationJSON.rawValue)
        defaults.set(99.0, forKey: PlaybackSettingKey.defaultPlaybackRate.rawValue)
        #expect(AudioDefaults.equalizerConfiguration(in: defaults) == .flat)
        #expect(AudioDefaults.playbackRate(in: defaults) == AudioPlayerManager.maxPlaybackRate)
    }

    /// Fails if seeding stays off a new row's speed or EQ.
    @Test func applySeedsANewRow() {
        let defaults = makeDefaults()
        AudioDefaults.setPlaybackRate(1.5, in: defaults)
        AudioDefaults.setEqualizerConfiguration(spoken, in: defaults)
        let book = Audiobook(title: "T", folderName: "t")
        AudioDefaults.apply(to: book, in: defaults)
        #expect(book.playbackRate == 1.5)
        #expect(book.equalizerConfiguration == spoken)
    }

    /// Fails if Apply to All counts rows that already hold the value (needless writes that
    /// CloudKit would sync) or leaves a differing row behind.
    @Test func applyToAllWritesDifferingRowsAndSkipsEqualOnes() {
        let same = Audiobook(title: "A", folderName: "a", playbackRate: 1.5)
        let other = Audiobook(title: "B", folderName: "b")
        let archived = Audiobook(title: "C", folderName: "c")
        archived.isArchived = true
        same.equalizerConfiguration = spoken

        #expect(AudioDefaults.write(rate: 1.5, to: [same, other, archived]) == 2)
        #expect([same, other, archived].allSatisfy { $0.playbackRate == 1.5 })
        #expect(AudioDefaults.write(equalizer: spoken, to: [same, other, archived]) == 2)
        #expect([same, other, archived].allSatisfy { $0.equalizerConfiguration == spoken })
        #expect(AudioDefaults.write(rate: 1.5, to: [same, other, archived]) == 0)
        #expect(AudioDefaults.write(equalizer: spoken, to: [same, other, archived]) == 0)
    }
}
