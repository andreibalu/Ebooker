//
//  EqualizerDSPTests.swift
//  PagelessTests
//

import AVFoundation
import Foundation
import Testing
@testable import Pageless

/// Drives synthetic Float32 buffers through `EqualizerDSP.process`, the exact function the tap's
/// render callback runs. E2E can't hear the output, so wrong gain, a broken downmix, a leveler
/// that clips or a NaN that latches only show up here.
struct EqualizerDSPTests {

    private static let sampleRate = 44_100.0
    private static let block = 512

    // MARK: - Cases

    // Catches: Volume Boost doing nothing with the EQ switch off (the original bug), or the
    // boost being gated on `bandsEnabled`.
    @Test func boostAppliesWithBandsOff() {
        let dsp = DSPHarness(parameters: params(boostDB: 6))
        let input = sine(amplitude: 0.1, frequency: 440, seconds: 0.5)
        let output = dsp.run(nonInterleaved: [input, input])
        let tail = output[0].suffix(4_410)
        let ratio = peak(tail) / 0.1
        #expect(abs(ratio - pow(10, 6.0 / 20.0)) < 0.01)
    }

    // Catches: mono writing only the left channel, weighting channels unevenly, or skipping
    // interleaved buffers.
    @Test func monoWritesTheMeanToEveryChannelNonInterleaved() {
        let dsp = DSPHarness(parameters: params(mono: true))
        let left = sine(amplitude: 0.4, frequency: 300, seconds: 0.1)
        let right = sine(amplitude: 0.2, frequency: 700, seconds: 0.1)
        let output = dsp.run(nonInterleaved: [left, right])
        // The first block crossfades from stereo; check after it.
        for i in Self.block..<left.count {
            let mean = (left[i] + right[i]) * 0.5
            #expect(output[0][i] == output[1][i])
            #expect(abs(output[0][i] - mean) < 1e-6)
        }
    }

    @Test func monoWritesTheMeanToEveryChannelInterleaved() {
        let dsp = DSPHarness(parameters: params(mono: true))
        let left = sine(amplitude: 0.4, frequency: 300, seconds: 0.1)
        let right = sine(amplitude: 0.2, frequency: 700, seconds: 0.1)
        let output = dsp.run(interleaved: [left, right])
        for i in Self.block..<left.count {
            let mean = (left[i] + right[i]) * 0.5
            #expect(output[0][i] == output[1][i])
            #expect(abs(output[0][i] - mean) < 1e-6)
        }
    }

    // Catches: a leveler that doesn't lift quiet narration, doesn't tame loud bursts, or lets
    // makeup gain push samples past full scale.
    @Test func levelerRaisesQuietAndReducesLoudWithoutClipping() {
        let dsp = DSPHarness(parameters: params(leveling: true))
        let quiet = sine(amplitude: dbfs(-40), frequency: 500, seconds: 2)
        let quietOut = dsp.run(nonInterleaved: [quiet, quiet])
        let quietTail = quietOut[0].suffix(22_050)
        #expect(rms(quietTail) > rms(quiet.suffix(22_050)) * 1.5)

        let loud = sine(amplitude: dbfs(-3), frequency: 500, seconds: 2)
        let loudOut = dsp.run(nonInterleaved: [loud, loud])
        let loudTail = loudOut[0].suffix(22_050)
        #expect(rms(loudTail) < rms(loud.suffix(22_050)) * 0.75)

        for channel in quietOut + loudOut {
            #expect(channel.allSatisfy { abs($0) <= 1.0 })
        }
    }

    // Catches: any stage touching samples when nothing is active (the tap must be invisible).
    @Test func allStagesOffIsBitExactPassthrough() {
        let dsp = DSPHarness(parameters: params())
        let left = noise(seed: 1, count: 4_096, amplitude: 1.2)
        let right = noise(seed: 2, count: 4_096, amplitude: 1.2)
        let output = dsp.run(nonInterleaved: [left, right])
        #expect(output[0] == left)
        #expect(output[1] == right)
    }

    // Catches: silence driving `log10(0)` to -inf, or a NaN latching into biquad and leveler
    // state so the book stays silent until the next track.
    @Test func silenceAndNaNGiveFiniteOutputAndRecover() {
        let dsp = DSPHarness(parameters: params(bandsEnabled: true, gains: [6, 6, 6, 6, 6], boostDB: 6, leveling: true))
        let silence = [Float](repeating: 0, count: 8_192)
        let silent = dsp.run(nonInterleaved: [silence, silence])
        #expect(silent.allSatisfy { $0.allSatisfy(\.isFinite) })

        var poisoned = sine(amplitude: 0.3, frequency: 440, seconds: 0.05)
        poisoned[100] = .nan
        poisoned[200] = .infinity
        let bad = dsp.run(nonInterleaved: [poisoned, poisoned])
        #expect(bad.allSatisfy { $0.allSatisfy(\.isFinite) })

        let clean = sine(amplitude: 0.3, frequency: 440, seconds: 0.5)
        let recovered = dsp.run(nonInterleaved: [clean, clean])
        #expect(recovered.allSatisfy { $0.allSatisfy(\.isFinite) })
        #expect(rms(recovered[0].suffix(4_410)) > 0.05)
    }

    // Catches: a huge finite sample squaring to inf, leaving a NaN leveler envelope that the
    // output check never sees (softLimit keeps the output finite), so the leveler gain freezes
    // for the rest of the tap instead of lifting the quiet passage that follows.
    @Test func hugeFiniteSampleDoesNotFreezeTheLeveler() {
        func quietOutputRMS(poison: Bool) -> Float {
            let dsp = DSPHarness(parameters: params(leveling: true))
            let loud = sine(amplitude: 0.7, frequency: 440, seconds: 0.5)
            _ = dsp.run(nonInterleaved: [loud, loud])
            var block = sine(amplitude: 0.7, frequency: 440, seconds: 0.05)
            if poison { block[100] = 1e20 }
            _ = dsp.run(nonInterleaved: [block, block])
            // Long enough for the 800 ms release to bring the envelope under the threshold.
            let quiet = sine(amplitude: 0.01, frequency: 440, seconds: 6)
            let out = dsp.run(nonInterleaved: [quiet, quiet])
            #expect(out.allSatisfy { $0.allSatisfy(\.isFinite) })
            return rms(out[0].suffix(4_410))
        }
        let inputRMS = rms(sine(amplitude: 0.01, frequency: 440, seconds: 0.1))
        let control = quietOutputRMS(poison: false)
        let poisoned = quietOutputRMS(poison: true)
        #expect(control > inputRMS * 1.5)
        #expect(poisoned > inputRMS * 1.5)
        #expect(abs(poisoned - control) < control * 0.1)
    }

    // Catches: the tap ignoring a new generation (band edits inaudible until the next track) or
    // recomputing coefficients for the wrong band.
    @Test func generationChangeRecomputesCoefficients() {
        let dsp = DSPHarness(parameters: params(bandsEnabled: true, gains: [0, 0, 0, 0, 0], generation: 1))
        let tone = sine(amplitude: 0.05, frequency: 910, seconds: 0.5)
        let flat = dsp.run(nonInterleaved: [tone, tone])
        dsp.set(params(bandsEnabled: true, gains: [0, 0, 12, 0, 0], generation: 2))
        let boosted = dsp.run(nonInterleaved: [tone, tone])
        let flatRMS = rms(flat[0].suffix(4_410))
        let boostedRMS = rms(boosted[0].suffix(4_410))
        #expect(abs(flatRMS - rms(tone.suffix(4_410))) < 0.001)
        #expect(boostedRMS > flatRMS * 3)
    }

    // Catches: biquads resuming from delays left over from before the bands were switched off,
    // which rings stale audio into the first block.
    @Test func reEnablingBandsStartsFromZeroedDelays() {
        let dsp = DSPHarness(parameters: params(bandsEnabled: true, gains: [12, 12, 12, 12, 12], generation: 1))
        let loud = sine(amplitude: 0.2, frequency: 60, seconds: 0.2)
        _ = dsp.run(nonInterleaved: [loud, loud])
        dsp.set(params(bandsEnabled: false, gains: [12, 12, 12, 12, 12], generation: 2))
        _ = dsp.run(nonInterleaved: [loud, loud])
        dsp.set(params(bandsEnabled: true, gains: [12, 12, 12, 12, 12], generation: 3))
        let silence = [Float](repeating: 0, count: Self.block)
        let output = dsp.run(nonInterleaved: [silence, silence])
        #expect(output[0].allSatisfy { $0 == 0 })
        #expect(output[1].allSatisfy { $0 == 0 })
    }

    // Catches: an out-of-bounds write on a many-channel interleaved buffer, or processing the
    // channels beyond the DSP's capacity.
    @Test func manyChannelInterleavedPassesExtraChannelsThrough() {
        let channelCount = EqualizerDSP.maxChannels + 2
        let dsp = DSPHarness(parameters: params(bandsEnabled: true, gains: [6, 0, 0, 0, 0], boostDB: 6, mono: true))
        let channels = (0..<channelCount).map { noise(seed: UInt64($0 + 10), count: 2_048, amplitude: 0.3) }
        let output = dsp.run(interleaved: channels)
        #expect(output.count == channelCount)
        for extra in EqualizerDSP.maxChannels..<channelCount {
            #expect(output[extra] == channels[extra])
        }
        #expect(output[0] != channels[0])
        #expect(output.allSatisfy { $0.allSatisfy(\.isFinite) })
    }

    // MARK: - Helpers

    private func params(
        bandsEnabled: Bool = false,
        gains: [Double] = [0, 0, 0, 0, 0],
        boostDB: Double = 0,
        mono: Bool = false,
        leveling: Bool = false,
        generation: UInt64 = 1
    ) -> EqualizerTapParameters {
        let config = EqualizerConfiguration(
            isEnabled: bandsEnabled,
            preset: .custom,
            preampDB: boostDB,
            bandGainsDB: gains,
            monoDownmix: mono,
            loudnessLeveling: leveling
        )
        return EqualizerTapParameters(configuration: config, generation: generation)
    }

    private func dbfs(_ db: Double) -> Float { Float(pow(10, db / 20)) }

    private func sine(amplitude: Float, frequency: Double, seconds: Double) -> [Float] {
        let count = Int(seconds * Self.sampleRate)
        return (0..<count).map { amplitude * Float(sin(2 * .pi * frequency * Double($0) / Self.sampleRate)) }
    }

    private func noise(seed: UInt64, count: Int, amplitude: Float) -> [Float] {
        var state = seed &* 6_364_136_223_846_793_005 &+ 1
        return (0..<count).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            let unit = Float(state >> 40) / Float(1 << 24)
            return (unit * 2 - 1) * amplitude
        }
    }

    private func peak<C: Collection>(_ samples: C) -> Float where C.Element == Float {
        samples.reduce(0) { max($0, abs($1)) }
    }

    private func rms<C: Collection>(_ samples: C) -> Float where C.Element == Float {
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return (sum / Float(samples.count)).squareRoot()
    }
}

/// Owns one DSP state and feeds it the same `AudioBufferList` shapes the tap receives, one
/// render block at a time.
private final class DSPHarness {
    private let state: UnsafeMutablePointer<EqualizerDSPState>
    private let blockSize = 512

    init(parameters: EqualizerTapParameters, sampleRate: Double = 44_100) {
        state = EqualizerDSP.makeState(levelerSeed: nil)
        EqualizerDSP.prepare(state, sampleRate: sampleRate)
        EqualizerDSP.setParameters(state, parameters)
    }

    deinit { EqualizerDSP.destroyState(state) }

    func set(_ parameters: EqualizerTapParameters) {
        EqualizerDSP.setParameters(state, parameters)
    }

    /// One `AudioBuffer` per channel.
    func run(nonInterleaved channels: [[Float]]) -> [[Float]] {
        let frames = channels[0].count
        var output = channels
        let list = AudioBufferList.allocate(maximumBuffers: channels.count)
        defer { free(list.unsafeMutablePointer) }
        let storage = channels.map { _ in UnsafeMutablePointer<Float>.allocate(capacity: blockSize) }
        defer { storage.forEach { $0.deallocate() } }

        var start = 0
        while start < frames {
            let count = min(blockSize, frames - start)
            for (c, pointer) in storage.enumerated() {
                for i in 0..<count { pointer[i] = channels[c][start + i] }
                list[c] = AudioBuffer(
                    mNumberChannels: 1,
                    mDataByteSize: UInt32(count * MemoryLayout<Float>.size),
                    mData: UnsafeMutableRawPointer(pointer)
                )
            }
            EqualizerDSP.process(state, bufferList: list.unsafeMutablePointer, frameCount: count)
            for (c, pointer) in storage.enumerated() {
                for i in 0..<count { output[c][start + i] = pointer[i] }
            }
            start += count
        }
        return output
    }

    /// One `AudioBuffer` holding every channel interleaved.
    func run(interleaved channels: [[Float]]) -> [[Float]] {
        let frames = channels[0].count
        let width = channels.count
        var output = channels
        let list = AudioBufferList.allocate(maximumBuffers: 1)
        defer { free(list.unsafeMutablePointer) }
        let pointer = UnsafeMutablePointer<Float>.allocate(capacity: blockSize * width)
        defer { pointer.deallocate() }

        var start = 0
        while start < frames {
            let count = min(blockSize, frames - start)
            for i in 0..<count {
                for c in 0..<width { pointer[i * width + c] = channels[c][start + i] }
            }
            list[0] = AudioBuffer(
                mNumberChannels: UInt32(width),
                mDataByteSize: UInt32(count * width * MemoryLayout<Float>.size),
                mData: UnsafeMutableRawPointer(pointer)
            )
            EqualizerDSP.process(state, bufferList: list.unsafeMutablePointer, frameCount: count)
            for i in 0..<count {
                for c in 0..<width { output[c][start + i] = pointer[i * width + c] }
            }
            start += count
        }
        return output
    }
}
