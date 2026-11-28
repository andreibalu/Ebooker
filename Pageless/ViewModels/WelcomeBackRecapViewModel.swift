import Foundation
import SwiftData

/// The welcome-back card's state. Eligibility and the card's universal content (elapsed days,
/// saved position, latest moment) need no AI and are computed synchronously; the on-device recap
/// is a separate, optional enrichment loaded after them.
@MainActor
@Observable
final class WelcomeBackRecapViewModel {
    static let returnInterval: TimeInterval = 3 * 86_400
    static let minimumProgress: Double = 180

    /// The saved position, snapshotted when the card became eligible.
    struct Position: Equatable {
        let trackIndex: Int
        let time: Double
        /// The saved track's title, used when the player has no chapters for this book loaded.
        let trackTitle: String?
        /// "NN% · Xh Ym left", remaining time at the book's playback speed. Nil without a duration.
        let summary: String?
    }

    struct MomentPreview: Equatable {
        let label: String
        let preview: String?
    }

    private let audiobook: Audiobook
    private let recapModel: AudiobookDetailViewModel
    private var cachedText: String?
    private var cachedHeadline: String?
    private var cachedTrack: Int?
    private var cachedTime: Double?
    /// Bumped by every `prepare` and `dismiss`, so a superseded run never writes state.
    private var generation = 0

    private(set) var isEligible = false
    private(set) var returnDate: Date?
    private(set) var position: Position?
    private(set) var moment: MomentPreview?
    /// The AI recap, set only when one exists.
    private(set) var text: String?
    private(set) var headline: String?
    private(set) var isLoading = false

    init(audiobook: Audiobook) {
        self.audiobook = audiobook
        var provider: (any RecapProviding)?
        var transcriber: (any SegmentTranscribing)?
        #if DEBUG
        if let fake = E2EFixtures.fakeRecapText {
            provider = E2EWelcomeRecapProvider(text: fake)
            transcriber = E2EWelcomeTranscriber()
        } else if let transcript = E2EFixtures.transcriptText {
            transcriber = E2EWelcomeTranscriber(text: transcript)
        }
        #endif
        recapModel = AudiobookDetailViewModel(audiobook: audiobook, recapProvider: provider,
                                             segmentTranscriber: transcriber)
        if audiobook.progressRecapMatchesProgress, let anchor = audiobook.progressRecapAnchorTime {
            cachedTrack = audiobook.progressRecapAnchorTrackIndex
            cachedTime = anchor
            cachedText = audiobook.progressRecapText
            cachedHeadline = audiobook.progressRecapHeadline
        }
    }

    private var dismissalKey: String { "welcomeBackDismissed.\(audiobook.id.uuidString)" }

    /// Whole days since the last listen, never negative.
    var elapsedDays: Int? {
        returnDate.map { max(0, Int(Date.now.timeIntervalSince($0) / 86_400)) }
    }

    func dismiss() {
        if let returnDate {
            UserDefaults.standard.set(returnDate.timeIntervalSince1970, forKey: dismissalKey)
        }
        generation += 1
        isEligible = false
        text = nil
        headline = nil
        isLoading = false
    }

    /// Recomputes the card. Universal state is set before the first suspension, so a rerun with the
    /// same inputs (an entitlement refresh restarting the task) never blinks the card.
    func prepare(cardsEnabled: Bool, aiEnabled: Bool, modelContext: ModelContext) async {
        generation += 1
        let run = generation
        isEligible = false
        returnDate = nil
        position = nil
        moment = nil
        text = nil
        headline = nil
        isLoading = false

        guard cardsEnabled, !audiobook.isFinished, audiobook.isInActiveLibrary,
              audiobook.progressListenedDuration >= Self.minimumProgress,
              let date = audiobook.lastPlayedAt,
              let track = audiobook.progressTrackIndex, let time = audiobook.progressTime
        else { return }
        var interval = Self.returnInterval
        #if DEBUG
        if let value = E2EFixtures.argument("-e2e-welcome-threshold-days"), let days = Double(value), days >= 0 {
            interval = days * 86_400
        }
        #endif
        guard Date.now.timeIntervalSince(date) >= interval, !isDismissed(for: date) else { return }

        returnDate = date
        position = makePosition(trackIndex: track, time: time)
        moment = makeMoment(trackIndex: track, time: time)
        isEligible = true

        guard aiEnabled, audiobook.isDownloaded else { return }
        if let cachedText, !cachedText.isEmpty, cachedTrack == track,
           let cachedTime, cachedTime <= time, time - cachedTime <= Audiobook.progressRecapTolerance {
            text = cachedText
            headline = cachedHeadline
            return
        }
        isLoading = true
        await recapModel.loadRecap(trackIndex: track, progressTime: time,
                                   includeProgressHeadline: true, requestSpeechAuthorization: false,
                                   modelContext: modelContext)
        guard run == generation else { return }
        isLoading = false
        // A failed or declined generation leaves the universal card in place.
        guard !Task.isCancelled, audiobook.lastPlayedAt == date,
              audiobook.progressTrackIndex == track, audiobook.progressTime == time,
              !isDismissed(for: date),
              recapModel.recapError == nil, let recap = recapModel.recapText, !recap.isEmpty
        else { return }
        text = recap
        headline = recapModel.recapProgressHeadline
    }

    private func isDismissed(for date: Date) -> Bool {
        UserDefaults.standard.double(forKey: dismissalKey) == date.timeIntervalSince1970
    }

    private func makePosition(trackIndex: Int, time: Double) -> Position {
        let tracks = audiobook.sortedTracks
        let trackTitle = tracks.indices.contains(trackIndex)
            ? tracks[trackIndex].displayTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        let total = audiobook.totalDuration
        var summary: String?
        if total > 0 {
            let listened = audiobook.progressListenedDuration
            summary = TimeFormatter.bookRemainingSummary(
                fraction: listened / total,
                remainingSeconds: max(total - listened, 0),
                rate: audiobook.playbackRate,
                isFinished: false
            )
        }
        return Position(trackIndex: trackIndex, time: time,
                        trackTitle: trackTitle?.isEmpty == false ? trackTitle : nil, summary: summary)
    }

    private func makeMoment(trackIndex: Int, time: Double) -> MomentPreview? {
        let moments = audiobook.moments
        let candidates = moments.map {
            WelcomeBackMomentPicker.Candidate(id: $0.id, trackIndex: $0.trackIndex, time: $0.time,
                                              createdAt: $0.createdAt)
        }
        guard let picked = WelcomeBackMomentPicker.latest(in: candidates, trackIndex: trackIndex, time: time),
              let source = moments.first(where: { $0.id == picked.id })
        else { return nil }
        let label = source.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return MomentPreview(label: label.isEmpty ? "Saved moment" : label,
                             preview: WelcomeBackMomentPicker.preview(quoteLine: source.quoteLine,
                                                                      notes: source.notes))
    }
}
