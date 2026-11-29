//
//  EqualizerConfigurationDecodingTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// Schema and gain-budget rules for `EqualizerConfiguration`. E2E only sees books saved by this
/// build, so a book saved before Mono and Leveling existed is covered only here.
struct EqualizerConfigurationDecodingTests {

    // Catches: a synthesized decoder that requires `monoDownmix` / `loudnessLeveling`, which would
    // make every EQ saved by an older build fail to decode and silently reset to flat.
    @Test func legacyJSONWithoutNewKeysDecodesWithBothOff() throws {
        let legacy = #"{"isEnabled":true,"preset":"voiceBoost","preampDB":3,"bandGainsDB":[-2,0,4,5,1]}"#
        let config = try #require(EqualizerConfigurationCodec.decode(legacy))
        #expect(config.isEnabled)
        #expect(config.preset == .voiceBoost)
        #expect(config.preampDB == 3)
        #expect(config.bandGainsDB == [-2, 0, 4, 5, 1])
        #expect(config.monoDownmix == false)
        #expect(config.loudnessLeveling == false)
    }

    // Catches: the new flags not being encoded (or decoded) under their keys, which would drop
    // Mono and Leveling on the next relaunch.
    @Test func newFlagsRoundTrip() throws {
        var config = EqualizerConfiguration.preset(.podcast, preampDB: 4, isEnabled: false)
        config.monoDownmix = true
        config.loudnessLeveling = true
        let json = try #require(EqualizerConfigurationCodec.encode(config))
        #expect(EqualizerConfigurationCodec.decode(json) == config)
    }

    // Catches: the tap staying bypassed for Boost, Mono or Leveling with the EQ switch off
    // (the original silent Volume Boost bug).
    @Test func isProcessingIsTrueForAnyActiveStage() {
        #expect(EqualizerConfiguration.flat.isProcessing == false)
        var config = EqualizerConfiguration.flat
        config.preampDB = 1
        #expect(config.isProcessing)
        config = .flat
        config.monoDownmix = true
        #expect(config.isProcessing)
        config = .flat
        config.loudnessLeveling = true
        #expect(config.isProcessing)
        config = .flat
        config.isEnabled = true
        #expect(config.isProcessing)
    }

    // Catches: Leveling's makeup stacking on a full Boost (+18 dB into the limiter).
    @Test func effectiveBoostKeepsMakeupPlusBoostWithinBudget() {
        var config = EqualizerConfiguration.flat
        config.preampDB = 12
        #expect(config.effectiveBoostDB == 12)
        config.loudnessLeveling = true
        #expect(config.effectiveBoostDB + EqualizerConfiguration.levelerMakeupDB
            == EqualizerConfiguration.maxTotalGainDB)
        config.preampDB = 2
        #expect(config.effectiveBoostDB == 2)
    }
}
