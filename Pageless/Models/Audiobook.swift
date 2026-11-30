//
//  Audiobook.swift
//  Pageless
//

import Foundation
import SwiftData

@Model
final class Audiobook: Identifiable {
    // CloudKit-backed SwiftData stores cannot declare @Attribute(.unique);
    // app-level UUID uniqueness is enforced by `id` semantics.
    var id: UUID = UUID()
    var title: String = ""
    var author: String = ""
    var folderName: String = ""
    @Attribute(.externalStorage) var coverArtData: Data?
    var createdAt: Date = Date.distantPast
    var lastPlayedAt: Date?
    var totalDuration: Double = 0
    var currentTrackIndex: Int = 0
    var currentTime: Double = 0
    var playbackRate: Double = 1
    var isFinished: Bool = false

    // Set the first time this row is observed locally; used to sort orphan books
    // in the Cloud Library picker so the most-recently-synced appear first.
    private var _iCloudRecordCreatedAt: Date?
    var iCloudRecordCreatedAt: Date? {
        get { _iCloudRecordCreatedAt }
        set { _iCloudRecordCreatedAt = newValue }
    }

    // Stored as Bool? so CoreData can add this column as NULL for existing rows
    // during automatic lightweight migration. The computed wrapper below keeps
    // the public API non-optional everywhere else in the codebase.
    private var _isFavorite: Bool?

    // Nullable for lightweight migration (same pattern as _isFavorite).
    private var _isFreeBook: Bool?
    private var _catalogId: String?

    // Legacy and synced, so it can't say anything about this device: written once when the record
    // is created (older app versions on other devices still read it) and never read here. Whether
    // the audio is on this device lives in `DeviceDownloadState`, which never syncs.
    private var _isDownloaded: Bool?

    var isFreeBook: Bool {
        get { _isFreeBook ?? false }
        set { _isFreeBook = newValue }
    }

    var catalogId: String? {
        get { _catalogId }
        set { _catalogId = newValue }
    }

    /// The book's audio is on this device. Per device and never synced (`DeviceDownloadState`);
    /// with no cached answer yet, the files in the book's folder decide.
    var isDownloaded: Bool {
        get { DeviceDownloadState.shared.isDownloaded(id) { hasLocalAudio() } }
        set { DeviceDownloadState.shared.set(newValue, for: id) }
    }

    /// Whether this device holds the audio. Audiobookshelf books need every track file (a partial
    /// download would fail playback); a book with a streaming-only track has none; any other book
    /// counts once its folder has a file.
    func hasLocalAudio(root: URL = LibraryMutationTransaction.defaultAudiobooksRoot()) -> Bool {
        guard let folderURL = try? LibraryMutationTransaction.folderURL(for: folderName, rootURL: root) else {
            return false
        }
        let fileManager = FileManager.default
        if isAudiobookshelfBook {
            return !tracks.isEmpty && tracks.allSatisfy { track in
                !track.storedFileName.isEmpty
                    && fileManager.fileExists(atPath: folderURL.appendingPathComponent(track.storedFileName).path)
            }
        }
        if tracks.contains(where: { $0.remoteURL != nil && $0.storedFileName.isEmpty }) { return false }
        return !((try? fileManager.contentsOfDirectory(atPath: folderURL.path)) ?? []).isEmpty
    }

    #if DEBUG
    /// E2E only: writes the legacy synced flag the way another device's (or an older app's) import would.
    func e2eSetSyncedDownloadedFlag(_ value: Bool) { _isDownloaded = value }
    #endif

    // Nullable for lightweight migration. Marks a FREE book the user removed from their library
    // while keeping its synced record (progress, moments, EQ, remote URLs) in the iCloud Library.
    // It syncs on purpose: removing a book from the library removes it on every device. Archived
    // free books are hidden from the main grid and surface only in the iCloud Library, where
    // "Stream" un-archives them. Own books never set this — they orphan via isDownloaded, which is
    // unambiguous for them (an own book is only ever downloaded or orphaned).
    private var _isArchived: Bool?

    var isArchived: Bool {
        get { _isArchived ?? false }
        set { _isArchived = newValue }
    }

    // Nullable for lightweight migration (same pattern as _catalogId). The Audiobookshelf library
    // item id for a book added from the user's own ABS server; nil for every other book. No
    // `.unique` — this is a synced model. Never store a server token alongside it.
    private var _absItemID: String?

    var absItemID: String? {
        get { _absItemID }
        set { _absItemID = newValue }
    }

    // When Unpaged last wrote this ABS book's position (locally or adopted from the server).
    // Reconciliation compares it with the server's `lastUpdate`; nullable for lightweight migration.
    private var _absProgressWrittenAt: Date?
    var absProgressWrittenAt: Date? {
        get { _absProgressWrittenAt }
        set { _absProgressWrittenAt = newValue }
    }

    /// From the user's Audiobookshelf server. Downloads keep this identity.
    /// Missing audio returns to streaming, so orphan checks must exclude ABS identity.
    var isAudiobookshelfBook: Bool { !(absItemID ?? "").isEmpty }

    // Own books that synced from iCloud but lack local files on this device are not downloaded too —
    // isFreeBook / isAudiobookshelfBook distinguish them from genuinely streaming entries.
    var isStreamingOnly: Bool { !isDownloaded && (isFreeBook || isAudiobookshelfBook) }

    /// An own (imported) book whose audio is missing on this device: restorable from Cloud Library
    /// via "Locate…". Free and Audiobookshelf books stream from a URL and are never orphans.
    var isCloudOnlyOrphan: Bool { !isDownloaded && !isFreeBook && !isAudiobookshelfBook }

    /// Belongs in the main grid (and CarPlay / Siri) on this device: playable here, not removed.
    var isInActiveLibrary: Bool { (isDownloaded || isFreeBook || isAudiobookshelfBook) && !isArchived }

    var isFavorite: Bool {
        get { _isFavorite ?? false }
        set { _isFavorite = newValue }
    }

    // Series and user lists (slice 07). Nullable backing fields for lightweight migration and CloudKit,
    // like `Moment._categoriesRaw`. The setters below normalize, so every writer stores the same shape.
    private var _seriesName: String?
    private var _seriesSequence: String?
    private var _listNamesRaw: String?

    /// The series this book belongs to (trimmed, nil when empty).
    var seriesName: String? {
        get { Self.trimmedOrNil(_seriesName) }
        set { _seriesName = Self.trimmedOrNil(newValue) }
    }

    /// The position in the series as text ("1", "2.5", "Prequel"). Order it with `SeriesSequence.compare`.
    var seriesSequence: String? {
        get { Self.trimmedOrNil(_seriesSequence) }
        set { _seriesSequence = Self.trimmedOrNil(newValue) }
    }

    /// The user's lists this book is on, normalized by `LibraryLists.normalized` (Up Next included).
    var listNames: [String] {
        get {
            guard let raw = _listNamesRaw, let data = raw.data(using: .utf8),
                  let names = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return LibraryLists.normalized(names)
        }
        set {
            let names = LibraryLists.normalized(newValue)
            guard !names.isEmpty else { _listNamesRaw = nil; return }
            _listNamesRaw = (try? JSONEncoder().encode(names)).flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    private static func trimmedOrNil(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// One answer for "where is this book": finished, started (listened time or a progress marker),
    /// or not started. Filters, context menus and the detail screen all use it.
    var listeningStatus: AudiobookListeningStatus {
        if isFinished { return .finished }
        if listenedDuration > 0 || hasProgressPosition { return .inProgress }
        return .notStarted
    }

    // High-water mark: the furthest point the user has reached through listening.
    // Nullable for lightweight migration (same pattern as _isFavorite).
    private var _progressTrackIndex: Int?
    private var _progressTime: Double?
    private var _progressUpdatedAt: Date?

    var progressTrackIndex: Int? { get { _progressTrackIndex } set { _progressTrackIndex = newValue } }
    var progressTime: Double? { get { _progressTime } set { _progressTime = newValue } }
    var progressUpdatedAt: Date? { get { _progressUpdatedAt } set { _progressUpdatedAt = newValue } }
    var hasProgressPosition: Bool { _progressTrackIndex != nil && _progressTime != nil }

    // Smart summary persisted until the progress marker moves (nullable for lightweight migration).
    private var _progressRecapText: String?
    private var _progressRecapHeadline: String?
    private var _progressRecapAnchorTrackIndex: Int?
    private var _progressRecapAnchorTime: Double?

    var progressRecapText: String? {
        get { _progressRecapText }
        set { _progressRecapText = newValue }
    }

    var progressRecapHeadline: String? {
        get { _progressRecapHeadline }
        set { _progressRecapHeadline = newValue }
    }

    var progressRecapAnchorTrackIndex: Int? {
        get { _progressRecapAnchorTrackIndex }
        set { _progressRecapAnchorTrackIndex = newValue }
    }

    var progressRecapAnchorTime: Double? {
        get { _progressRecapAnchorTime }
        set { _progressRecapAnchorTime = newValue }
    }

    // Per-book equalizer + amplifier state. Nullable for lightweight migration.
    // `_eqBandGainsJSON` stores a JSON array of 5 Doubles representing dB gains.
    private var _eqEnabled: Bool?
    private var _eqPreampDB: Double?
    private var _eqPresetRaw: String?
    private var _eqBandGainsJSON: String?
    // Added with Mono Audio and Loudness Leveling. nil (every older row) reads false.
    private var _eqMonoDownmix: Bool?
    private var _eqLoudnessLeveling: Bool?

    var equalizerConfiguration: EqualizerConfiguration {
        get {
            let enabled = _eqEnabled ?? false
            let preamp = _eqPreampDB ?? 0
            let preset = EqualizerPreset(rawValue: _eqPresetRaw ?? "") ?? .flat
            let bands = decodeBandGains(_eqBandGainsJSON) ?? preset.bandGainsDB
            var config = EqualizerConfiguration(
                isEnabled: enabled,
                preset: preset,
                preampDB: preamp,
                bandGainsDB: bands,
                monoDownmix: _eqMonoDownmix ?? false,
                loudnessLeveling: _eqLoudnessLeveling ?? false
            )
            config.clamp()
            return config
        }
        set {
            var clamped = newValue
            clamped.clamp()
            _eqEnabled = clamped.isEnabled
            _eqPreampDB = clamped.preampDB
            _eqPresetRaw = clamped.preset.rawValue
            _eqBandGainsJSON = encodeBandGains(clamped.bandGainsDB)
            _eqMonoDownmix = clamped.monoDownmix
            _eqLoudnessLeveling = clamped.loudnessLeveling
        }
    }

    private func decodeBandGains(_ json: String?) -> [Double]? {
        guard let json, let data = json.data(using: .utf8) else { return nil }
        guard let array = try? JSONDecoder().decode([Double].self, from: data) else { return nil }
        return array.count == EqualizerBand.allCases.count ? array : nil
    }

    private func encodeBandGains(_ gains: [Double]) -> String? {
        guard let data = try? JSONEncoder().encode(gains) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // CloudKit requires to-many relationships to be optional. We keep the public API
    // non-optional via computed wrappers so existing callsites don't have to change.
    // `originalName` preserves data from the pre-iCloud store where these were named `tracks`/`moments`.
    @Relationship(deleteRule: .cascade, originalName: "tracks", inverse: \AudioTrack.audiobook)
    private var _tracks: [AudioTrack]? = []

    @Relationship(deleteRule: .cascade, originalName: "moments", inverse: \Moment.audiobook)
    private var _moments: [Moment]? = []

    var tracks: [AudioTrack] {
        get { _tracks ?? [] }
        set { _tracks = newValue }
    }

    var moments: [Moment] {
        get { _moments ?? [] }
        set { _moments = newValue }
    }

    init(
        title: String,
        author: String = "",
        folderName: String,
        coverArtData: Data? = nil,
        createdAt: Date = .now,
        lastPlayedAt: Date? = nil,
        totalDuration: Double = 0,
        currentTrackIndex: Int = 0,
        currentTime: Double = 0,
        playbackRate: Double = 1,
        isFinished: Bool = false,
        isFavorite: Bool = false,
        isFreeBook: Bool = false,
        catalogId: String? = nil,
        absItemID: String? = nil,
        isDownloaded: Bool = true,
        tracks: [AudioTrack] = []
    ) {
        self.id = UUID()
        self.title = title
        self.author = author
        self.folderName = folderName
        self.coverArtData = coverArtData
        self.createdAt = createdAt
        self.lastPlayedAt = lastPlayedAt
        self.totalDuration = totalDuration
        self.currentTrackIndex = currentTrackIndex
        self.currentTime = currentTime
        self.playbackRate = playbackRate
        self.isFinished = isFinished
        self._isFavorite = isFavorite
        self._isFreeBook = isFreeBook
        self._catalogId = catalogId
        self._absItemID = absItemID
        self._isDownloaded = isDownloaded
        self._tracks = tracks
        DeviceDownloadState.shared.set(isDownloaded, for: id)
    }

    /// Play order. Ties on `orderIndex` (possible in merged iCloud records) break on file name and
    /// then id, so every caller — player, track list, CarPlay — sees the same order every time
    /// instead of whatever order the relationship faulted in.
    var sortedTracks: [AudioTrack] {
        tracks.sorted { lhs, rhs in
            if lhs.orderIndex != rhs.orderIndex { return lhs.orderIndex < rhs.orderIndex }
            if lhs.originalFileName != rhs.originalFileName { return lhs.originalFileName < rhs.originalFileName }
            return lhs.id.uuidString < rhs.id.uuidString
        }
    }

    var listenedDuration: Double {
        guard !sortedTracks.isEmpty else { return 0 }

        let completed = sortedTracks
            .filter { $0.orderIndex < currentTrackIndex }
            .reduce(0) { $0 + $1.duration }

        return min(completed + currentTime, totalDuration)
    }

    var progress: Double {
        guard totalDuration > 0 else { return 0 }
        return listenedDuration / totalDuration
    }

    var progressListenedDuration: Double {
        guard let trackIdx = progressTrackIndex, let time = progressTime else { return 0 }
        let completed = sortedTracks
            .filter { $0.orderIndex < trackIdx }
            .reduce(0) { $0 + $1.duration }
        return min(completed + time, totalDuration)
    }

    var remainingDuration: Double {
        max(totalDuration - listenedDuration, 0)
    }

    /// Wall-clock listening time remaining at the book's saved playback speed.
    var adjustedRemainingDuration: Double {
        TimeFormatter.speedAdjustedSeconds(remainingDuration, rate: playbackRate)
    }

    var currentTrackTitle: String {
        guard sortedTracks.indices.contains(currentTrackIndex) else { return "Ready to play" }
        return sortedTracks[currentTrackIndex].title
    }

    var displayAuthor: String {
        author.isEmpty ? "Unknown author" : author
    }

    /// Deduplicated, case-insensitive, first-seen order list of character names from all moments.
    var castList: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for moment in moments {
            for character in moment.characters {
                let key = character.lowercased()
                if !seen.contains(key) {
                    seen.insert(key)
                    result.append(character)
                }
            }
        }
        return result
    }

    // MARK: - Progress recap (smart summary)

    /// Removes any persisted recap/headline and anchor.
    func clearProgressRecap() {
        _progressRecapText = nil
        _progressRecapHeadline = nil
        _progressRecapAnchorTrackIndex = nil
        _progressRecapAnchorTime = nil
    }

    /// Stores recap output tied to the progress position it was generated for (sorted track index + time).
    func storeProgressRecap(text: String, headline: String?, anchorTrackIndex: Int, anchorTime: Double) {
        _progressRecapText = text
        _progressRecapHeadline = headline
        _progressRecapAnchorTrackIndex = anchorTrackIndex
        _progressRecapAnchorTime = anchorTime
    }

    /// How far progress may move past a recap's anchor, in the same track, before the recap is stale.
    static let progressRecapTolerance: Double = 60

    /// True when the persisted recap still describes the high-water progress marker: same track,
    /// anchored at or up to `progressRecapTolerance` seconds before it.
    var progressRecapMatchesProgress: Bool {
        guard let pt = _progressTrackIndex, let ptm = _progressTime,
              let at = _progressRecapAnchorTrackIndex, let atm = _progressRecapAnchorTime else { return false }
        return pt == at && atm <= ptm && ptm - atm <= Self.progressRecapTolerance
    }

    /// Drops persisted recap if it no longer matches the current high-water progress marker.
    func discardProgressRecapIfAnchorMismatched() {
        guard _progressRecapText != nil else { return }
        if !progressRecapMatchesProgress { clearProgressRecap() }
    }
}
