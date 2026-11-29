//
//  EqualizerTap.swift
//  Pageless
//
//  C-level MTAudioProcessingTap that runs `EqualizerDSP` on the realtime audio thread.
//
//  Two kinds of raw memory:
//  - One shared parameter block (`EqualizerTapShared`), owned by `EqualizerTapContext`. The main
//    thread writes it under an `os_unfair_lock` and bumps a generation; the audio thread only ever
//    `trylock`s it and keeps its previous snapshot when the lock is busy, so it never blocks.
//  - Per-tap DSP state (`EqualizerDSPState`), allocated in `tapInit` and freed in `tapFinalize`, so
//    one item's `prepare` can't rewrite delays another item's tap is rendering.
//

import AVFoundation
import Darwin
import Foundation
import MediaToolbox
import os

// MARK: - Shared parameters

nonisolated struct EqualizerTapShared {
    /// Separately allocated so its address never moves.
    var lock: UnsafeMutablePointer<os_unfair_lock>
    var parameters: EqualizerTapParameters
    /// Leveler hand-off between taps (see `EqualizerLevelerSeed`). Audio thread only.
    var levelerSeed: UnsafeMutablePointer<EqualizerLevelerSeed>
}

/// Owns the shared parameter block and publishes updates to it. `update(with:)` is called from
/// the main thread by `AudioEqualizerService`; the audio thread reads the block through the tap's
/// C callbacks.
///
/// Invariant: `release()` frees the shared block in the service's `deinit`, while taps may still
/// point at it. That is safe only because `AudioEqualizerService` lives as long as the app.
final class EqualizerTapContext: @unchecked Sendable {
    fileprivate let shared: UnsafeMutablePointer<EqualizerTapShared>
    private var generation: UInt64 = 0

    init() {
        let lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        let seed = UnsafeMutablePointer<EqualizerLevelerSeed>.allocate(capacity: 1)
        seed.initialize(to: EqualizerLevelerSeed())
        shared = UnsafeMutablePointer<EqualizerTapShared>.allocate(capacity: 1)
        shared.initialize(to: EqualizerTapShared(lock: lock, parameters: .passthrough, levelerSeed: seed))
    }

    func release() {
        let block = shared.pointee
        block.lock.deinitialize(count: 1)
        block.lock.deallocate()
        block.levelerSeed.deinitialize(count: 1)
        block.levelerSeed.deallocate()
        shared.deinitialize(count: 1)
        shared.deallocate()
    }

    /// Publishes the configuration to every tap. Everything is computed before taking the lock;
    /// each tap recomputes its own coefficients for its sample rate when it sees the new generation.
    func update(with config: EqualizerConfiguration) {
        generation &+= 1
        let parameters = EqualizerTapParameters(configuration: config, generation: generation)
        let lock = shared.pointee.lock
        os_unfair_lock_lock(lock)
        shared.pointee.parameters = parameters
        os_unfair_lock_unlock(lock)
    }
}

// MARK: - Per-tap storage

/// What `tapStorage` points at.
nonisolated private struct EqualizerTapStorage {
    var dsp: UnsafeMutablePointer<EqualizerDSPState>
    var shared: UnsafeMutablePointer<EqualizerTapShared>
    #if DEBUG
    var rate: EqualizerTapRateLog?
    #endif
}

#if DEBUG
/// DEBUG-only, behind `-dsp-log-rate`: logs frames rendered per wall-clock second, to tell whether
/// the `PreEffects` tap sees source time (2× speed → ~2× the sample rate) or output time.
nonisolated private struct EqualizerTapRateLog {
    var sampleRate: Double = 0
    var frames: Int = 0
    var startTicks: UInt64 = 0

    static let isOn = ProcessInfo.processInfo.arguments.contains("-dsp-log-rate")
    static let logger = Logger(subsystem: "andreibaludev.Pageless", category: "EqualizerTap")
    static let ticksPerSecond: Double = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return 1e9 * Double(info.denom) / Double(info.numer)
    }()

    mutating func record(frames count: Int) {
        let now = mach_absolute_time()
        if startTicks == 0 { startTicks = now }
        frames += count
        let seconds = Double(now - startTicks) / Self.ticksPerSecond
        guard seconds >= 2 else { return }
        let perSecond = Double(frames) / seconds
        let ratio = sampleRate > 0 ? perSecond / sampleRate : 0
        let rate = sampleRate
        Self.logger.debug("dsp-rate frames/s=\(perSecond, format: .fixed(precision: 0)) sampleRate=\(rate, format: .fixed(precision: 0)) ratio=\(ratio, format: .fixed(precision: 2))")
        frames = 0
        startTicks = now
    }
}
#endif

// MARK: - Tap factory

enum EqualizerTap {
    /// Creates a retained MTAudioProcessingTap wired to this context's shared parameters.
    /// The returned tap is owned by the caller (assign to `audioTapProcessor` — AVFoundation will
    /// release it when the mix is destroyed).
    static func make(context: EqualizerTapContext) -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: UnsafeMutableRawPointer(context.shared),
            init: tapInit,
            finalize: tapFinalize,
            prepare: tapPrepare,
            unprepare: tapUnprepare,
            process: tapProcess
        )

        var tapRef: MTAudioProcessingTap?
        let status = MTAudioProcessingTapCreate(
            kCFAllocatorDefault,
            &callbacks,
            kMTAudioProcessingTapCreationFlag_PreEffects,
            &tapRef
        )
        guard status == noErr, let tap = tapRef else { return nil }
        return tap
    }
}

// MARK: - C callbacks

nonisolated private func tapInit(
    tap: MTAudioProcessingTap,
    clientInfo: UnsafeMutableRawPointer?,
    tapStorageOut: UnsafeMutablePointer<UnsafeMutableRawPointer?>
) {
    guard let clientInfo else {
        tapStorageOut.pointee = nil
        return
    }
    let shared = clientInfo.assumingMemoryBound(to: EqualizerTapShared.self)
    let storage = UnsafeMutablePointer<EqualizerTapStorage>.allocate(capacity: 1)
    var value = EqualizerTapStorage(
        dsp: EqualizerDSP.makeState(levelerSeed: shared.pointee.levelerSeed),
        shared: shared
    )
    #if DEBUG
    value.rate = EqualizerTapRateLog.isOn ? EqualizerTapRateLog() : nil
    #endif
    storage.initialize(to: value)
    tapStorageOut.pointee = UnsafeMutableRawPointer(storage)
}

nonisolated private func tapFinalize(tap: MTAudioProcessingTap) {
    let raw = MTAudioProcessingTapGetStorage(tap)
    let storage = raw.assumingMemoryBound(to: EqualizerTapStorage.self)
    EqualizerDSP.destroyState(storage.pointee.dsp)
    storage.deinitialize(count: 1)
    storage.deallocate()
}

nonisolated private func tapPrepare(
    tap: MTAudioProcessingTap,
    maxFrames: CMItemCount,
    processingFormat: UnsafePointer<AudioStreamBasicDescription>
) {
    let storage = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: EqualizerTapStorage.self)
    let shared = storage.pointee.shared
    // Not realtime: a blocking lock is fine here.
    os_unfair_lock_lock(shared.pointee.lock)
    let parameters = shared.pointee.parameters
    os_unfair_lock_unlock(shared.pointee.lock)

    let sampleRate = processingFormat.pointee.mSampleRate
    EqualizerDSP.setParameters(storage.pointee.dsp, parameters)
    EqualizerDSP.prepare(storage.pointee.dsp, sampleRate: sampleRate)
    #if DEBUG
    storage.pointee.rate?.sampleRate = sampleRate
    #endif
}

nonisolated private func tapUnprepare(tap: MTAudioProcessingTap) {
    // Nothing to release; the next prepare resets the DSP state.
}

nonisolated private func tapProcess(
    tap: MTAudioProcessingTap,
    numberFrames: CMItemCount,
    flags: MTAudioProcessingTapFlags,
    bufferListInOut: UnsafeMutablePointer<AudioBufferList>,
    numberFramesOut: UnsafeMutablePointer<CMItemCount>,
    flagsOut: UnsafeMutablePointer<MTAudioProcessingTapFlags>
) {
    var framesProvided: CMItemCount = 0
    let status = MTAudioProcessingTapGetSourceAudio(
        tap,
        numberFrames,
        bufferListInOut,
        flagsOut,
        nil,
        &framesProvided
    )
    numberFramesOut.pointee = framesProvided
    guard status == noErr else { return }

    let storage = MTAudioProcessingTapGetStorage(tap).assumingMemoryBound(to: EqualizerTapStorage.self)
    let shared = storage.pointee.shared
    let dsp = storage.pointee.dsp

    // Never block the audio thread: on contention keep the previous snapshot.
    let lock = shared.pointee.lock
    if os_unfair_lock_trylock(lock) {
        let parameters = shared.pointee.parameters
        os_unfair_lock_unlock(lock)
        EqualizerDSP.setParameters(dsp, parameters)
    }

    EqualizerDSP.process(dsp, bufferList: bufferListInOut, frameCount: Int(framesProvided))

    #if DEBUG
    if storage.pointee.rate != nil {
        storage.pointee.rate?.record(frames: Int(framesProvided))
    }
    #endif
}
