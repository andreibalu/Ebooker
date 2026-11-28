import SwiftData
import SwiftUI

/// Book-detail card for a listener returning after days away: where they left off, their latest
/// moment, and, when the AI gate holds, an on-device recap.
struct WelcomeBackRecapCard: View {
    let audiobook: Audiobook
    /// The detail view's offline state; a streaming-only Audiobookshelf book can't resume offline.
    let isOffline: Bool
    let openPlayer: () -> Void
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var plusEntitlement: PlusEntitlementStore
    @AppStorage(PlaybackSettingKey.welcomeBackCards.rawValue) private var welcomeBackCards = true
    @AppStorage(AISettingsKey.welcomeBackRecaps.rawValue) private var welcomeBackRecaps = true
    @AppStorage("useLocalAIFeatures") private var useLocalAIFeatures = false
    @State private var viewModel: WelcomeBackRecapViewModel

    init(audiobook: Audiobook, isOffline: Bool = false, openPlayer: @escaping () -> Void) {
        self.audiobook = audiobook
        self.isOffline = isOffline
        self.openPlayer = openPlayer
        _viewModel = State(initialValue: WelcomeBackRecapViewModel(audiobook: audiobook))
    }

    /// The AI recap gate. The view model also requires downloaded audio.
    private var aiEnabled: Bool {
        guard #available(iOS 26, *), welcomeBackRecaps else { return false }
        #if DEBUG
        if E2EFixtures.fakeRecapText != nil { return true }
        // The transcript hook skips Plus and the AI setting; the model and its availability stay real.
        if E2EFixtures.transcriptText != nil { return AppleIntelligenceCapability.isSmartNamingAvailable }
        #endif
        return useLocalAIFeatures && plusEntitlement.isPlus && AppleIntelligenceCapability.isSmartNamingAvailable
    }

    private var hiddenWhileOffline: Bool {
        isOffline && audiobook.isAudiobookshelfBook && audiobook.isStreamingOnly
    }

    private var showsCard: Bool {
        welcomeBackCards && viewModel.isEligible && !audiobook.isFinished && !hiddenWhileOffline
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if showsCard {
                card
            }
            #if DEBUG
            if E2EFixtures.fakeRecapText != nil {
                Text("\(E2EFixtures.welcomeRecapCalls)").font(.caption2)
                    .accessibilityIdentifier("welcomeBack.providerCalls")
            }
            #endif
        }
        .task(id: taskID) {
            await viewModel.prepare(cardsEnabled: welcomeBackCards, aiEnabled: aiEnabled,
                                    modelContext: modelContext)
        }
    }

    private var taskID: String {
        "\(welcomeBackCards)-\(aiEnabled)-\(audiobook.lastPlayedAt?.timeIntervalSince1970 ?? 0)-\(audiobook.progressUpdatedAt?.timeIntervalSince1970 ?? 0)"
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome back").font(.headline)
                if let days = viewModel.elapsedDays {
                    Text(Self.elapsedText(days: days))
                        .font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("welcomeBack.elapsed")
                }
            }
            Text(viewModel.text != nil ? (viewModel.headline ?? "Where you left off") : "Where you left off")
                .font(.subheadline.weight(.medium))
                .accessibilityIdentifier("welcomeBack.headline")
            if viewModel.isLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Preparing your recap…").font(.subheadline).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("welcomeBack.loading")
            } else if let text = viewModel.text {
                Text(text).font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("welcomeBack.text")
            }
            if let position = viewModel.position {
                positionView(position)
            }
            if let moment = viewModel.moment {
                momentView(moment)
            }
            ViewThatFits(in: .horizontal) {
                HStack { resumeButton; dismissButton }
                VStack(alignment: .leading) { resumeButton; dismissButton }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 24))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("welcomeBack.card")
    }

    private func positionView(_ position: WelcomeBackRecapViewModel.Position) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if let title = positionTitle(position) {
                Text(title).font(.subheadline)
                    .lineLimit(2)
            }
            if let summary = position.summary {
                Text(summary).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("welcomeBack.position")
    }

    private func momentView(_ moment: WelcomeBackRecapViewModel.MomentPreview) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "bookmark.fill")
                .font(.caption)
                .foregroundStyle(Color.amber)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(moment.label).font(.subheadline.weight(.medium))
                    .lineLimit(2)
                if let preview = moment.preview {
                    Text(preview).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("welcomeBack.moment")
    }

    /// The chapter at the saved position when the player has this book's chapters loaded,
    /// otherwise the saved track's title.
    private func positionTitle(_ position: WelcomeBackRecapViewModel.Position) -> String? {
        if player.currentAudiobook?.id == audiobook.id,
           let index = PlaybackChapterList.chapterIndex(in: player.chapters, trackIndex: position.trackIndex,
                                                         time: position.time),
           let chapter = player.chapters.first(where: { $0.index == index }) {
            let title = chapter.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { return title }
        }
        return position.trackTitle
    }

    static func elapsedText(days: Int) -> String {
        switch days {
        case ..<1: "You last listened today"
        case 1: "You last listened 1 day ago"
        default: "You last listened \(days) days ago"
        }
    }

    private var resumeButton: some View {
        Button("Resume") {
            viewModel.dismiss()
            Task {
                await player.startPlaybackFromSavedProgress(for: audiobook)
                openPlayer()
            }
        }
        .buttonStyle(.borderedProminent).tint(.primary)
        .accessibilityIdentifier("welcomeBack.resume")
    }

    private var dismissButton: some View {
        Button("Not now") { viewModel.dismiss() }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("welcomeBack.notNow")
    }
}
