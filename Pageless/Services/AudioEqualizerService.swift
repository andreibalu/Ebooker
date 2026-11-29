//
//  AudioEqualizerService.swift
//  Pageless
//

import AVFoundation
import Combine
import Foundation
import SwiftData

/// Per-book audio equalizer + amplifier. Owns a shared `MTAudioProcessingTap` storage block that
/// survives across `AVPlayerItem` swaps; audio mixes attached to each new item point to the same
/// storage, so gain/band edits apply live without recreating the player.
@MainActor
final class AudioEqualizerService: ObservableObject {
    @Published private(set) var isEnabled: Bool = false
    @Published private(set) var preset: EqualizerPreset = .flat
    @Published private(set) var preampDB: Double = 0
    @Published private(set) var bandGainsDB: [Double] = EqualizerPreset.flat.bandGainsDB
    @Published private(set) var monoDownmix: Bool = false
    @Published private(set) var loudnessLeveling: Bool = false
    /// True when the tap does anything: bands on, Volume Boost above 0, Mono or Leveling.
    @Published private(set) var isProcessing: Bool = false

    private weak var boundAudiobook: Audiobook?
    private var modelContext: ModelContext?
    private let tapContext: EqualizerTapContext
    /// What the bound book's row holds, so `persist()` saves only when something changed.
    private var lastPersisted: EqualizerConfiguration?

    init() {
        self.tapContext = EqualizerTapContext()
        refreshTapCoefficients()
    }

    deinit {
        tapContext.release()
    }

    func configure(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    /// Loads the given audiobook's saved config into the published state and pushes to the tap.
    /// Pass `nil` to unbind (leaves prior state on the tap until a new book binds).
    /// Saves any pending change to the previously bound book first, so a drag whose commit never
    /// fired can't be lost or land on the new book.
    func bind(to audiobook: Audiobook?) {
        persist()
        boundAudiobook = audiobook
        let config = audiobook?.equalizerConfiguration ?? .flat
        isEnabled = config.isEnabled
        preset = config.preset
        preampDB = config.preampDB
        bandGainsDB = config.bandGainsDB
        monoDownmix = config.monoDownmix
        loudnessLeveling = config.loudnessLeveling
        lastPersisted = audiobook == nil ? nil : config
        refreshTapCoefficients()
    }

    // MARK: - User actions

    func setEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        persist()
        refreshTapCoefficients()
    }

    func applyPreset(_ newPreset: EqualizerPreset) {
        preset = newPreset
        if newPreset != .custom {
            bandGainsDB = newPreset.bandGainsDB
        }
        persist()
        refreshTapCoefficients()
    }

    func setMonoDownmix(_ enabled: Bool) {
        guard monoDownmix != enabled else { return }
        monoDownmix = enabled
        persist()
        refreshTapCoefficients()
    }

    func setLoudnessLeveling(_ enabled: Bool) {
        guard loudnessLeveling != enabled else { return }
        loudnessLeveling = enabled
        persist()
        refreshTapCoefficients()
    }

    /// Pass `persist: false` for live slider drags, then call `persist()` when the drag ends, so
    /// one gesture makes one SwiftData save.
    func setBandGain(_ band: EqualizerBand, dB: Double, persist shouldPersist: Bool = true) {
        var gains = bandGainsDB
        let clamped = min(max(dB, EqualizerConfiguration.bandRange.lowerBound),
                          EqualizerConfiguration.bandRange.upperBound)
        guard band.rawValue < gains.count else { return }
        gains[band.rawValue] = clamped
        bandGainsDB = gains
        if preset != .custom {
            preset = .custom
        }
        refreshTapCoefficients()
        if shouldPersist { persist() }
    }

    func setPreamp(_ dB: Double, persist shouldPersist: Bool = true) {
        let clamped = min(max(dB, EqualizerConfiguration.preampRange.lowerBound),
                          EqualizerConfiguration.preampRange.upperBound)
        guard preampDB != clamped else { return }
        preampDB = clamped
        refreshTapCoefficients()
        if shouldPersist { persist() }
    }

    /// Resets bands, preset and Volume Boost to flat / 0 dB. Leaves the EQ, Mono and Leveling
    /// switches untouched.
    func reset() {
        preset = .flat
        bandGainsDB = EqualizerPreset.flat.bandGainsDB
        preampDB = 0
        persist()
        refreshTapCoefficients()
    }

    // MARK: - Audio mix integration

    /// Creates an `AVAudioMix` that routes audio through this service's processing tap. Returns
    /// `nil` if the asset has no audio track. Call on each new `AVPlayerItem`.
    func makeAudioMix(for asset: AVAsset) async -> AVAudioMix? {
        let tracks: [AVAssetTrack]
        do {
            tracks = try await asset.loadTracks(withMediaType: .audio)
        } catch {
            return nil
        }
        guard let audioTrack = tracks.first else { return nil }

        let parameters = AVMutableAudioMixInputParameters(track: audioTrack)
        guard let tap = EqualizerTap.make(context: tapContext) else { return nil }
        parameters.audioTapProcessor = tap

        let mix = AVMutableAudioMix()
        mix.inputParameters = [parameters]
        return mix
    }

    // MARK: - Defaults

    /// Makes this book's full configuration (Mono and Leveling included) the default for new books.
    func setAsDefault() {
        AudioDefaults.equalizerConfiguration = currentConfiguration()
    }

    /// Writes this configuration to every `Audiobook` row (archived and cloud-only included),
    /// skipping rows that already hold it, with one save, and makes it the default for new books.
    /// The bound book is written from live state here, so a pending `persist()` can't overwrite
    /// it. Returns the rows written.
    @discardableResult
    func applyToAllBooks(modelContext: ModelContext) throws -> Int {
        let config = currentConfiguration()
        let books = try modelContext.fetch(FetchDescriptor<Audiobook>())
        let written = AudioDefaults.write(equalizer: config, to: books)
        if modelContext.hasChanges {
            try modelContext.save()
        }
        if boundAudiobook != nil { lastPersisted = config }
        AudioDefaults.equalizerConfiguration = config
        return written
    }

    // MARK: - Persistence

    func currentConfiguration() -> EqualizerConfiguration {
        var config = EqualizerConfiguration(
            isEnabled: isEnabled,
            preset: preset,
            preampDB: preampDB,
            bandGainsDB: bandGainsDB,
            monoDownmix: monoDownmix,
            loudnessLeveling: loudnessLeveling
        )
        config.clamp()
        return config
    }

    /// Writes the live configuration to the bound book, only when it changed since the last save.
    func persist() {
        guard let audiobook = boundAudiobook, audiobook.modelContext != nil, !audiobook.isDeleted else { return }
        let config = currentConfiguration()
        guard config != lastPersisted else { return }
        audiobook.equalizerConfiguration = config
        lastPersisted = config
        try? modelContext?.save()
    }

    // MARK: - Private

    private func refreshTapCoefficients() {
        let config = currentConfiguration()
        let processing = config.isProcessing
        if isProcessing != processing { isProcessing = processing }
        tapContext.update(with: config)
    }
}
