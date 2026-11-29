//
//  AudioDefaults.swift
//  Pageless
//

import Foundation

/// Global audio defaults for new books: playback speed and the full EQ configuration (Mono and
/// Leveling included). Device-local `UserDefaults` keys (`PlaybackSettingKey`), never synced.
///
/// Seed a row only where a site creates a brand-new `Audiobook`. Never when a site reuses an
/// existing or streaming row, adopts an orphan, receives a CloudKit arrival, or builds an E2E
/// fixture book.
enum AudioDefaults {
    static let factoryPlaybackRate: Double = 1.0

    // MARK: - Standard store (what callers use)

    static var playbackRate: Double {
        get { playbackRate(in: .standard) }
        set { setPlaybackRate(newValue, in: .standard) }
    }

    static var equalizerConfiguration: EqualizerConfiguration {
        get { equalizerConfiguration(in: .standard) }
        set { setEqualizerConfiguration(newValue, in: .standard) }
    }

    /// True when either default differs from 1.0× / flat.
    static var isCustomized: Bool { isCustomized(in: .standard) }

    /// Seeds a new row with both defaults.
    static func apply(to audiobook: Audiobook) {
        apply(to: audiobook, in: .standard)
    }

    /// Writes the explicit factory values (1.0×, flat), not "no value".
    static func reset() {
        reset(in: .standard)
    }

    // MARK: - Injectable store

    static func playbackRate(in defaults: UserDefaults) -> Double {
        let key = PlaybackSettingKey.defaultPlaybackRate.rawValue
        guard defaults.object(forKey: key) != nil else { return factoryPlaybackRate }
        return AudioPlayerManager.normalizedPlaybackRate(defaults.double(forKey: key))
    }

    static func setPlaybackRate(_ rate: Double, in defaults: UserDefaults) {
        defaults.set(
            AudioPlayerManager.normalizedPlaybackRate(rate),
            forKey: PlaybackSettingKey.defaultPlaybackRate.rawValue
        )
    }

    static func equalizerConfiguration(in defaults: UserDefaults) -> EqualizerConfiguration {
        EqualizerConfigurationCodec.decode(
            defaults.string(forKey: PlaybackSettingKey.defaultEqualizerConfigurationJSON.rawValue)
        ) ?? .flat
    }

    static func setEqualizerConfiguration(_ configuration: EqualizerConfiguration, in defaults: UserDefaults) {
        var clamped = configuration
        clamped.clamp()
        guard let json = EqualizerConfigurationCodec.encode(clamped) else { return }
        defaults.set(json, forKey: PlaybackSettingKey.defaultEqualizerConfigurationJSON.rawValue)
    }

    static func isCustomized(in defaults: UserDefaults) -> Bool {
        playbackRate(in: defaults) != factoryPlaybackRate
            || equalizerConfiguration(in: defaults) != .flat
    }

    static func apply(to audiobook: Audiobook, in defaults: UserDefaults) {
        audiobook.playbackRate = playbackRate(in: defaults)
        audiobook.equalizerConfiguration = equalizerConfiguration(in: defaults)
    }

    static func reset(in defaults: UserDefaults) {
        setPlaybackRate(factoryPlaybackRate, in: defaults)
        setEqualizerConfiguration(.flat, in: defaults)
    }

    // MARK: - Apply to All Books

    /// Writes `rate` to every row that doesn't already hold it. Returns the rows written. Rows
    /// already equal are left alone so CloudKit has nothing to sync for them.
    @discardableResult
    static func write(rate: Double, to audiobooks: [Audiobook]) -> Int {
        var written = 0
        for book in audiobooks where book.playbackRate != rate {
            book.playbackRate = rate
            written += 1
        }
        return written
    }

    /// Writes `configuration` to every row that doesn't already hold it. Returns the rows written.
    @discardableResult
    static func write(equalizer configuration: EqualizerConfiguration, to audiobooks: [Audiobook]) -> Int {
        var clamped = configuration
        clamped.clamp()
        var written = 0
        for book in audiobooks where book.equalizerConfiguration != clamped {
            book.equalizerConfiguration = clamped
            written += 1
        }
        return written
    }
}
