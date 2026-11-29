//
//  EqualizerDSP.swift
//  Pageless
//
//  The pure, allocation-free signal path the equalizer tap runs on the realtime audio thread:
//  mono downmix → five peaking biquads → loudness leveler → smoothed Volume Boost → soft limiter.
//  `EqualizerTap`'s C callbacks are thin wrappers around `EqualizerDSP.process`, and the unit tests
//  drive the same function with synthetic buffers.
//
//  Realtime rules for everything reached from `process`: no Swift class, `Array`, `String` or other
//  refcounted value, no allocation, no lock. All state lives in raw memory allocated by
//  `makeState` (off the audio thread).
//

import AVFoundation
import Darwin
import Foundation

nonisolated struct BiquadCoefficients {
    var b0: Float
    var b1: Float
    var b2: Float
    var a1: Float
    var a2: Float

    static let identity = BiquadCoefficients(b0: 1, b1: 0, b2: 0, a1: 0, a2: 0)
}

nonisolated struct BiquadDelay {
    var x1: Float = 0
    var x2: Float = 0
    var y1: Float = 0
    var y2: Float = 0
}

/// The parameters the main thread publishes to every tap. A plain value (no refcounted fields), so
/// the audio thread can copy it out of the shared block without touching the allocator.
nonisolated struct EqualizerTapParameters {
    var bandsEnabled: Bool
    var monoDownmix: Bool
    var loudnessLeveling: Bool
    /// Effective Volume Boost (already capped by the Leveling gain budget).
    var boostDB: Float
    var gainsDB: (Float, Float, Float, Float, Float)
    /// Bumped on every publish; a tap recomputes its coefficients when it sees a new value.
    var generation: UInt64

    static let passthrough = EqualizerTapParameters(
        bandsEnabled: false,
        monoDownmix: false,
        loudnessLeveling: false,
        boostDB: 0,
        gainsDB: (0, 0, 0, 0, 0),
        generation: 0
    )

    init(
        bandsEnabled: Bool,
        monoDownmix: Bool,
        loudnessLeveling: Bool,
        boostDB: Float,
        gainsDB: (Float, Float, Float, Float, Float),
        generation: UInt64
    ) {
        self.bandsEnabled = bandsEnabled
        self.monoDownmix = monoDownmix
        self.loudnessLeveling = loudnessLeveling
        self.boostDB = boostDB
        self.gainsDB = gainsDB
        self.generation = generation
    }

    /// Main thread only: reads the configuration's arrays.
    init(configuration: EqualizerConfiguration, generation: UInt64) {
        var config = configuration
        config.clamp()
        let gains = config.bandGainsDB.map(Float.init)
        self.init(
            bandsEnabled: config.isEnabled,
            monoDownmix: config.monoDownmix,
            loudnessLeveling: config.loudnessLeveling,
            boostDB: Float(config.effectiveBoostDB),
            gainsDB: (gains[0], gains[1], gains[2], gains[3], gains[4]),
            generation: generation
        )
    }

    /// Mirrors `EqualizerConfiguration.isProcessing`.
    var isProcessing: Bool {
        bandsEnabled || boostDB > 0 || monoDownmix || loudnessLeveling
    }

    func gainDB(band: Int) -> Float {
        switch band {
        case 0: gainsDB.0
        case 1: gainsDB.1
        case 2: gainsDB.2
        case 3: gainsDB.3
        default: gainsDB.4
        }
    }
}

/// Leveler state the last rendering tap left behind, so the next tap (the next file of a
/// multi-file book) starts where it stopped instead of at full makeup. Written by the audio
/// thread without a lock: only one tap renders at a time.
nonisolated struct EqualizerLevelerSeed {
    /// Linear gain; 0 means nothing published yet.
    var gain: Float = 0
    /// Mean-square envelope.
    var envelope: Float = 0
}

/// Per-tap DSP state in raw memory. Allocated by `EqualizerDSP.makeState`, freed by `destroyState`.
nonisolated struct EqualizerDSPState {
    var parameters: EqualizerTapParameters = .passthrough
    var sampleRate: Double = 44_100
    var appliedGeneration: UInt64 = .max
    var makeupDB: Float = 6

    /// `bandCount` coefficients for this tap's sample rate.
    var coefficients: UnsafeMutablePointer<BiquadCoefficients>
    /// `maxChannels × bandCount` delays, channel-major.
    var delays: UnsafeMutablePointer<BiquadDelay>
    /// Per-callback table addressing `(frame, channel)` as `bases[c][frame * strides[c]]`.
    var channelBases: UnsafeMutablePointer<UnsafeMutablePointer<Float>>
    var channelStrides: UnsafeMutablePointer<Int>

    var hasProcessed = false
    var bandsActive = false
    /// Crossfade weights of the last block's Mono and Leveling (0 = off, 1 = on).
    var monoMix: Float = 0
    var levelerMix: Float = 0
    var levelerPrimed = false
    var levelerEnvelope: Float = 0
    var levelerGain: Float = 1
    var boostGain: Float = 1
    var levelerSeed: UnsafeMutablePointer<EqualizerLevelerSeed>?
}

nonisolated enum EqualizerDSP {
    static let bandCount = 5
    /// Channels the DSP processes; any beyond pass through untouched.
    static let maxChannels = 8

    // Leveler (D3). One listening pass on real speech before merge.
    static let levelerAttackSeconds: Float = 0.030
    static let levelerReleaseSeconds: Float = 0.800
    static let levelerThresholdDB: Float = -24
    static let levelerRatio: Float = 3
    static let levelerKneeDB: Float = 6
    /// Below this envelope level the leveler gain holds, so pauses and breaths aren't pumped.
    static let levelerGateDB: Float = -55
    static let levelerEnvelopeFloor: Float = 1e-10
    /// Frames per leveler gain update; the gain is interpolated across each chunk.
    static let levelerChunkFrames = 32
    /// Time constant of the Volume Boost smoother, so slider drags don't zipper.
    static let boostSmoothingSeconds: Double = 0.020
    static let peakingQ: Double = 1.0

    // MARK: Lifecycle (not realtime)

    static func makeState(levelerSeed: UnsafeMutablePointer<EqualizerLevelerSeed>?) -> UnsafeMutablePointer<EqualizerDSPState> {
        assert(bandCount == EqualizerBand.allCases.count)
        let coefficients = UnsafeMutablePointer<BiquadCoefficients>.allocate(capacity: bandCount)
        coefficients.initialize(repeating: .identity, count: bandCount)
        let delays = UnsafeMutablePointer<BiquadDelay>.allocate(capacity: maxChannels * bandCount)
        delays.initialize(repeating: BiquadDelay(), count: maxChannels * bandCount)
        let bases = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: maxChannels)
        let strides = UnsafeMutablePointer<Int>.allocate(capacity: maxChannels)
        strides.initialize(repeating: 1, count: maxChannels)

        let state = UnsafeMutablePointer<EqualizerDSPState>.allocate(capacity: 1)
        state.initialize(to: EqualizerDSPState(
            makeupDB: Float(EqualizerConfiguration.levelerMakeupDB),
            coefficients: coefficients,
            delays: delays,
            channelBases: bases,
            channelStrides: strides,
            levelerSeed: levelerSeed
        ))
        return state
    }

    static func destroyState(_ state: UnsafeMutablePointer<EqualizerDSPState>) {
        let s = state.pointee
        s.coefficients.deinitialize(count: bandCount)
        s.coefficients.deallocate()
        s.delays.deinitialize(count: maxChannels * bandCount)
        s.delays.deallocate()
        s.channelBases.deallocate()
        s.channelStrides.deinitialize(count: maxChannels)
        s.channelStrides.deallocate()
        state.deinitialize(count: 1)
        state.deallocate()
    }

    /// The tap's `prepare`: a new format. Recomputes coefficients and resets all running state.
    static func prepare(_ state: UnsafeMutablePointer<EqualizerDSPState>, sampleRate: Double) {
        state.pointee.sampleRate = sampleRate > 0 ? sampleRate : 44_100
        state.pointee.appliedGeneration = .max
        state.pointee.hasProcessed = false
        state.pointee.levelerPrimed = false
        resetFilters(state)
    }

    // MARK: Realtime

    /// The tap copies the shared parameters here after a successful `trylock`.
    @inline(__always)
    static func setParameters(_ state: UnsafeMutablePointer<EqualizerDSPState>, _ parameters: EqualizerTapParameters) {
        state.pointee.parameters = parameters
    }

    /// Processes `frameCount` frames in place. Non-interleaved (one buffer per channel) and
    /// interleaved (`mNumberChannels > 1`) buffers go through the same path.
    static func process(
        _ state: UnsafeMutablePointer<EqualizerDSPState>,
        bufferList: UnsafeMutablePointer<AudioBufferList>,
        frameCount requested: Int
    ) {
        let p = state.pointee.parameters
        let boostTarget = Float(pow(10.0, Double(p.boostDB) / 20.0))
        let monoTarget: Float = p.monoDownmix ? 1 : 0
        let levelerTarget: Float = p.loudnessLeveling ? 1 : 0

        if !state.pointee.hasProcessed {
            // A fresh tap starts at its targets; crossfades are for changes while playing.
            state.pointee.hasProcessed = true
            state.pointee.monoMix = monoTarget
            state.pointee.levelerMix = levelerTarget
            state.pointee.boostGain = boostTarget
        }
        if abs(state.pointee.boostGain - boostTarget) < 1e-5 {
            state.pointee.boostGain = boostTarget
        }

        let monoFrom = state.pointee.monoMix
        let levelerFrom = state.pointee.levelerMix
        let active = p.isProcessing || monoFrom != 0 || levelerFrom != 0 || state.pointee.boostGain != 1
        guard active else {
            // Bit-exact passthrough.
            state.pointee.bandsActive = false
            state.pointee.levelerPrimed = false
            return
        }

        if state.pointee.appliedGeneration != p.generation {
            recomputeCoefficients(state)
        }
        if p.bandsEnabled && !state.pointee.bandsActive {
            resetDelays(state)
        }
        state.pointee.bandsActive = p.bandsEnabled
        if levelerFrom == 0 && levelerTarget == 0 {
            state.pointee.levelerPrimed = false
        }

        // Channel table.
        let bases = state.pointee.channelBases
        let strides = state.pointee.channelStrides
        var channels = 0
        var frames = requested
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        var bufferIndex = 0
        while bufferIndex < buffers.count && channels < maxChannels {
            let buffer = buffers[bufferIndex]
            bufferIndex += 1
            guard let data = buffer.mData else { continue }
            let width = max(1, Int(buffer.mNumberChannels))
            let available = Int(buffer.mDataByteSize) / (MemoryLayout<Float>.size * width)
            frames = min(frames, available)
            let base = data.assumingMemoryBound(to: Float.self)
            var c = 0
            while c < width && channels < maxChannels {
                bases[channels] = base + c
                strides[channels] = width
                channels += 1
                c += 1
            }
        }
        guard frames > 0, channels > 0 else { return }

        let coefficients = state.pointee.coefficients
        let delays = state.pointee.delays
        let sampleRate = Float(state.pointee.sampleRate)
        let runMono = channels > 1 && (monoFrom != 0 || monoTarget != 0)
        let runBands = p.bandsEnabled
        let runLeveler = levelerFrom != 0 || levelerTarget != 0
        let boostAlpha = Float(1 - exp(-1 / (boostSmoothingSeconds * state.pointee.sampleRate)))
        let invFrames = 1 / Float(frames)
        let invChannels = 1 / Float(channels)
        let makeupDB = state.pointee.makeupDB

        var envelope = state.pointee.levelerEnvelope
        var levelerGain = state.pointee.levelerGain
        var boost = state.pointee.boostGain
        var nonFinite = false

        var start = 0
        while start < frames {
            let end = min(start + levelerChunkFrames, frames)
            let n = end - start

            // Mono downmix, crossfaded across the block when it toggles.
            if runMono {
                for i in start..<end {
                    let w = monoFrom + (monoTarget - monoFrom) * Float(i + 1) * invFrames
                    var sum: Float = 0
                    for c in 0..<channels { sum += bases[c][i * strides[c]] }
                    let mean = sum * invChannels
                    for c in 0..<channels {
                        let index = i * strides[c]
                        let x = bases[c][index]
                        // Written as a weighted sum so w == 1 gives exactly `mean` on every channel.
                        bases[c][index] = mean * w + x * (1 - w)
                    }
                }
            }

            // Biquads, and the leveler's linked mean square of their output.
            var sumSquares: Float = 0
            for c in 0..<channels {
                let samples = bases[c]
                let stride = strides[c]
                let channelDelays = delays + c * bandCount
                for i in start..<end {
                    let index = i * stride
                    var x = samples[index]
                    if runBands {
                        for b in 0..<bandCount {
                            let k = coefficients[b]
                            let d = channelDelays + b
                            let y = k.b0 * x + k.b1 * d.pointee.x1 + k.b2 * d.pointee.x2
                                - k.a1 * d.pointee.y1 - k.a2 * d.pointee.y2
                            d.pointee.x2 = d.pointee.x1
                            d.pointee.x1 = x
                            d.pointee.y2 = d.pointee.y1
                            d.pointee.y1 = y
                            x = y
                        }
                        samples[index] = x
                    }
                    sumSquares += x * x
                }
            }

            // Leveler gain once per chunk, interpolated across it.
            var gainFrom = levelerGain
            if runLeveler {
                let meanSquare = sumSquares / Float(n * channels)
                if !state.pointee.levelerPrimed {
                    state.pointee.levelerPrimed = true
                    if let seed = state.pointee.levelerSeed, seed.pointee.gain > 0,
                       seed.pointee.gain.isFinite, seed.pointee.envelope.isFinite {
                        envelope = max(seed.pointee.envelope, levelerEnvelopeFloor)
                        levelerGain = seed.pointee.gain
                    } else {
                        envelope = max(meanSquare, levelerEnvelopeFloor)
                        let levelDB = 10 * log10(envelope)
                        let gainDB = levelDB >= levelerGateDB ? staticGainDB(levelDB: levelDB, makeupDB: makeupDB) : makeupDB
                        levelerGain = powf(10, gainDB / 20)
                    }
                    gainFrom = levelerGain
                } else {
                    let seconds = meanSquare > envelope ? levelerAttackSeconds : levelerReleaseSeconds
                    let coefficient = expf(-Float(n) / (seconds * sampleRate))
                    envelope = meanSquare + (envelope - meanSquare) * coefficient
                    envelope = max(envelope, levelerEnvelopeFloor)
                    let levelDB = 10 * log10(envelope)
                    if levelDB >= levelerGateDB {
                        levelerGain = powf(10, staticGainDB(levelDB: levelDB, makeupDB: makeupDB) / 20)
                    }
                }
            }
            let gainTo = levelerGain
            let invN = 1 / Float(n)

            // Leveler, smoothed boost and limiter.
            for i in start..<end {
                let t = Float(i - start + 1) * invN
                var gain: Float = 1
                if runLeveler {
                    let lw = levelerFrom + (levelerTarget - levelerFrom) * Float(i + 1) * invFrames
                    let lg = gainFrom + (gainTo - gainFrom) * t
                    gain = 1 + (lg - 1) * lw
                }
                boost += (boostTarget - boost) * boostAlpha
                gain *= boost
                for c in 0..<channels {
                    let index = i * strides[c]
                    let y = softLimit(bases[c][index] * gain)
                    if !y.isFinite { nonFinite = true }
                    bases[c][index] = y
                }
            }
            start = end
        }

        state.pointee.monoMix = monoTarget
        state.pointee.levelerMix = levelerTarget

        // A huge finite input can leave a NaN envelope while softLimit keeps the output finite;
        // treat that like a non-finite output so the leveler doesn't freeze for the rest of the tap.
        if !envelope.isFinite || !levelerGain.isFinite { nonFinite = true }

        if nonFinite {
            // Silence this block and restart every running state from scratch.
            for c in 0..<channels {
                for i in 0..<frames { bases[c][i * strides[c]] = 0 }
            }
            resetDelays(state)
            state.pointee.levelerPrimed = false
            state.pointee.levelerEnvelope = 0
            state.pointee.levelerGain = 1
            state.pointee.boostGain = boostTarget
            return
        }

        state.pointee.levelerEnvelope = envelope
        state.pointee.levelerGain = levelerGain
        state.pointee.boostGain = boost
        if runLeveler, let seed = state.pointee.levelerSeed {
            seed.pointee.gain = levelerGain
            seed.pointee.envelope = envelope
        }
    }

    // MARK: Math

    /// Soft-knee downward compressor curve plus makeup, in dB of gain for an RMS level in dBFS.
    @inline(__always)
    static func staticGainDB(levelDB: Float, makeupDB: Float) -> Float {
        let over = levelDB - levelerThresholdDB
        let output: Float
        if 2 * over < -levelerKneeDB {
            output = levelDB
        } else if 2 * abs(over) <= levelerKneeDB {
            let t = over + levelerKneeDB / 2
            output = levelDB + (1 / levelerRatio - 1) * t * t / (2 * levelerKneeDB)
        } else {
            output = levelerThresholdDB + over / levelerRatio
        }
        return output - levelDB + makeupDB
    }

    /// Linear below ±0.9, then a rational curve that approaches ±1 without crossing it.
    @inline(__always)
    static func softLimit(_ x: Float) -> Float {
        let magnitude = abs(x)
        if magnitude < 0.9 { return x }
        let over = magnitude - 0.9
        let squeezed = min(0.1 * over / (0.1 + over), 0.1)
        return x < 0 ? -(0.9 + squeezed) : 0.9 + squeezed
    }

    /// RBJ cookbook peaking EQ, normalized by a0. Q 1.0 gives a bell about an octave wide.
    static func peakingCoefficients(frequencyHz: Double, gainDB: Double, q: Double, sampleRate: Double) -> BiquadCoefficients {
        guard sampleRate > 0, frequencyHz > 0, frequencyHz < sampleRate * 0.5 else { return .identity }
        let w0 = 2.0 * Double.pi * frequencyHz / sampleRate
        let cosW0 = cos(w0)
        let alpha = sin(w0) / (2.0 * q)
        let a = pow(10.0, gainDB / 40.0)
        let a0 = 1 + alpha / a
        return BiquadCoefficients(
            b0: Float((1 + alpha * a) / a0),
            b1: Float((-2 * cosW0) / a0),
            b2: Float((1 - alpha * a) / a0),
            a1: Float((-2 * cosW0) / a0),
            a2: Float((1 - alpha / a) / a0)
        )
    }

    /// Band centers without touching `EqualizerBand.allCases` (an `Array`) on the audio thread.
    @inline(__always)
    static func frequencyHz(band: Int) -> Double {
        EqualizerBand(rawValue: band)?.frequencyHz ?? 1_000
    }

    private static func recomputeCoefficients(_ state: UnsafeMutablePointer<EqualizerDSPState>) {
        let p = state.pointee.parameters
        let sampleRate = state.pointee.sampleRate
        let coefficients = state.pointee.coefficients
        for b in 0..<bandCount {
            coefficients[b] = peakingCoefficients(
                frequencyHz: frequencyHz(band: b),
                gainDB: Double(p.gainDB(band: b)),
                q: peakingQ,
                sampleRate: sampleRate
            )
        }
        state.pointee.appliedGeneration = p.generation
    }

    private static func resetDelays(_ state: UnsafeMutablePointer<EqualizerDSPState>) {
        let delays = state.pointee.delays
        for i in 0..<(maxChannels * bandCount) { delays[i] = BiquadDelay() }
    }

    private static func resetFilters(_ state: UnsafeMutablePointer<EqualizerDSPState>) {
        resetDelays(state)
        state.pointee.bandsActive = false
        state.pointee.levelerEnvelope = 0
        state.pointee.levelerGain = 1
    }
}
