//
//  LibraryDownloadCards.swift
//  Pageless
//
//  The Library grid's download look, after the Home Screen's app download: the cover dims, a thin
//  ring fills clockwise from 12 o'clock around a stop square, and the overlay fades away when the
//  audio is in. Fresh LibriVox downloads, which have no book yet, show a placeholder card.
//

import SwiftUI

/// Geometry the grid card and its download overlay share. The overlay sits on the card's link,
/// outside its label, so it lines up with the cover through these numbers.
enum LibraryCardMetrics {
    static let padding: CGFloat = 14
    static let coverHeight: CGFloat = 185
    static let coverCornerRadius: CGFloat = 16
    static let cardCornerRadius: CGFloat = 22
}

/// One book's download, from whichever source owns it, reduced to what a card draws. Progress is
/// whole percent, so equal values skip the card's redraw.
struct LibraryDownloadState: Equatable {
    enum Source: Hashable {
        case librivox(catalogID: String)
        case audiobookshelf(bookID: UUID)
    }

    enum Phase: Equatable {
        case preparing
        case downloading
        case cancelling
        case failed
        case complete
    }

    let source: Source
    let phase: Phase
    /// 0...1 in whole-percent steps.
    let progress: Double
    let failureMessage: String?

    init(source: Source, phase: Phase, progress: Double = 0, failureMessage: String? = nil) {
        self.source = source
        self.phase = phase
        self.progress = min(1, max(0, (progress * 100).rounded() / 100))
        self.failureMessage = failureMessage
    }

    init(libriVox entry: LibriVoxDownloadManager.Entry) {
        let source = Source.librivox(catalogID: entry.catalogID)
        switch entry.phase {
        case .preparing:
            self.init(source: source, phase: .preparing)
        case .downloading:
            self.init(source: source, phase: .downloading, progress: entry.progress)
        case .cancelling:
            self.init(source: source, phase: .cancelling)
        case .failed:
            self.init(source: source, phase: .failed, failureMessage: entry.errorMessage)
        case .complete:
            self.init(source: source, phase: .complete, progress: 1)
        }
    }

    /// The Audiobookshelf book's state, or nil when it has no download.
    static func audiobookshelf(bookID: UUID, manager: ABSDownloadManager) -> LibraryDownloadState? {
        let source = Source.audiobookshelf(bookID: bookID)
        if let job = manager.jobs[bookID] {
            if let error = job.error {
                return LibraryDownloadState(source: source, phase: .failed, failureMessage: error)
            }
            return LibraryDownloadState(
                source: source,
                phase: .downloading,
                progress: manager.libraryProgress[bookID] ?? 0
            )
        }
        if manager.isPreparing(bookID) {
            return LibraryDownloadState(source: source, phase: .preparing)
        }
        if manager.isCompleting(bookID) {
            return LibraryDownloadState(source: source, phase: .complete, progress: 1)
        }
        return nil
    }

    var percent: Int { Int((progress * 100).rounded()) }

    /// Audiobookshelf has no job to cancel while it checks the connection, which takes a moment.
    var canCancel: Bool {
        switch phase {
        case .downloading: true
        case .preparing: if case .librivox = source { true } else { false }
        case .cancelling, .failed, .complete: false
        }
    }

    var isIndeterminate: Bool { phase == .preparing || phase == .cancelling }

    /// The short caption beside the card's duration, in the Home Screen's "Waiting…" register.
    var caption: String {
        switch phase {
        case .preparing: "Waiting…"
        case .downloading: "\(percent)%"
        case .cancelling: "Cancelling…"
        case .failed: "Failed"
        case .complete: "Downloaded"
        }
    }

    var accessibilityValue: String {
        switch phase {
        case .preparing: "Preparing download"
        case .downloading: "Downloading, \(percent) percent"
        case .cancelling: "Cancelling download"
        case .failed: "Download failed"
        case .complete: "Downloaded"
        }
    }
}

/// What the overlay, context menu and VoiceOver can do to a download. The owner wires these to the
/// source's manager; the card never reaches a manager itself.
struct LibraryDownloadActions {
    let cancel: () -> Void
    let retry: () -> Void
    let remove: () -> Void
}

// MARK: - Ring

/// The ring alone: a faint full track and a progress arc clockwise from 12 o'clock, a stop square
/// while it can be cancelled, a retry arrow once it failed. Indeterminate phases spin a short arc.
struct LibraryDownloadRing: View {
    let state: LibraryDownloadState
    var diameter: CGFloat = 46
    var lineWidth: CGFloat = 3

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(state.phase == .failed ? 0.55 : 0.3), lineWidth: lineWidth)

            if state.isIndeterminate {
                SpinningArc(lineWidth: lineWidth)
            } else if state.phase != .failed {
                Circle()
                    .trim(from: 0, to: state.progress)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    // Critically damped, so a new percent retargets from where the arc is drawn now
                    // and carries its speed instead of restarting.
                    .animation(
                        reduceMotion ? .easeOut(duration: 0.2) : .spring(duration: 0.4, bounce: 0),
                        value: state.progress
                    )
            }

            centerGlyph
        }
        .frame(width: diameter, height: diameter)
    }

    @ViewBuilder
    private var centerGlyph: some View {
        switch state.phase {
        case .failed:
            Image(systemName: "arrow.clockwise")
                .font(.system(size: diameter * 0.36, weight: .semibold))
                .foregroundStyle(.white)
                .transition(.opacity)
        case .preparing, .downloading:
            if state.canCancel {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Color.white)
                    .frame(width: diameter * 0.26, height: diameter * 0.26)
                    .transition(.opacity)
            }
        case .cancelling, .complete:
            EmptyView()
        }
    }
}

/// A quarter arc that turns once every 0.9 s while the download prepares or cancels. Its own view,
/// so each appearance starts a fresh spin. Reduce Motion holds it still.
private struct SpinningArc: View {
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isSpinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.26)
            .stroke(Color.white, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            .rotationEffect(.degrees(-90 + (isSpinning ? 360 : 0)))
            .animation(
                isSpinning ? .linear(duration: 0.9).repeatForever(autoreverses: false) : nil,
                value: isSpinning
            )
            .onAppear { isSpinning = !reduceMotion }
            .onChange(of: reduceMotion) { _, reduce in isSpinning = !reduce }
    }
}

private struct LibraryDownloadRingButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .opacity(configuration.isPressed ? 0.8 : 1)
            .animation(AppMotion.press, value: configuration.isPressed)
    }
}

// MARK: - Cover overlay

/// Dims the cover and holds the ring button. Lives in an `.overlay` on the card's link, so the
/// button's tap never reaches the link. Completion fills the arc, then fades and slightly grows the
/// ring away while the cover un-dims.
struct LibraryDownloadCoverOverlay: View {
    let state: LibraryDownloadState?
    let title: String
    let actions: LibraryDownloadActions
    /// Names the ring for tests: `library.download.ring.<key>`.
    let accessibilityKey: String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var completionSettled = false
    @State private var isCancelDialogPresented = false
    @State private var isFailureDialogPresented = false

    /// How long a finished arc stays on screen before the overlay and the cover's blur leave.
    static func completionHold(reduceMotion: Bool) -> Double { reduceMotion ? 0.15 : 0.42 }

    private var isVisible: Bool {
        guard let state else { return false }
        return !(state.phase == .complete && completionSettled)
    }

    private var ringTransition: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.92)),
            removal: .opacity.combined(with: .scale(scale: 1.12))
        )
    }

    var body: some View {
        ZStack {
            if isVisible, let state {
                scrim
                    .transition(.opacity)
                ringButton(state)
                    .transition(ringTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion), value: isVisible)
        .animation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion), value: state?.phase)
        .task(id: state?.phase == .complete) {
            guard state?.phase == .complete else {
                completionSettled = false
                return
            }
            // Let the arc land on 100 % before the overlay leaves.
            try? await Task.sleep(for: .seconds(Self.completionHold(reduceMotion: reduceMotion)))
            completionSettled = true
        }
        .onChange(of: state?.phase) { _, phase in
            // A dialog about a download that already moved on would act on the wrong state.
            if phase != .downloading, phase != .preparing { isCancelDialogPresented = false }
            if phase != .failed { isFailureDialogPresented = false }
        }
    }

    /// Darkens the cover and the heart alike, like a downloading Home Screen icon. The cover's own
    /// blur (`libraryDownloadCoverTreatment`) turns its title to texture under the ring.
    private var scrim: some View {
        RoundedRectangle(cornerRadius: LibraryCardMetrics.coverCornerRadius, style: .continuous)
            .fill(Color.black.opacity(0.42))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func ringButton(_ state: LibraryDownloadState) -> some View {
        let isActionable = state.canCancel || state.phase == .failed
        Button {
            if state.phase == .failed {
                isFailureDialogPresented = true
            } else if state.canCancel {
                isCancelDialogPresented = true
            }
        } label: {
            LibraryDownloadRing(state: state)
                .frame(width: 56, height: 56)
                .contentShape(Circle())
        }
        .buttonStyle(LibraryDownloadRingButtonStyle())
        .disabled(!isActionable)
        .accessibilityLabel(state.phase == .failed ? "Retry Download" : "Cancel Download")
        .accessibilityValue(state.accessibilityValue)
        .accessibilityHidden(!isActionable)
        .accessibilityIdentifier("library.download.ring.\(accessibilityKey)")
        // On the ring, so the popover points at what was tapped.
        .confirmationDialog(
            "Cancel Download?",
            isPresented: $isCancelDialogPresented,
            titleVisibility: .visible
        ) {
            Button("Cancel Download", role: .destructive) { actions.cancel() }
            Button("Keep Downloading", role: .cancel) {}
        } message: {
            Text("“\(title)” stops downloading. You can download it again later.")
        }
        .confirmationDialog(
            "Download Failed",
            isPresented: $isFailureDialogPresented,
            titleVisibility: .visible
        ) {
            Button("Retry Download") { actions.retry() }
            Button("Remove", role: .destructive) { actions.remove() }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text(state.failureMessage ?? "“\(title)” couldn't finish downloading.")
        }
    }
}

// MARK: - Cover treatment

extension View {
    /// The artwork's half of the download look: blurred and desaturated, so a generated cover's
    /// title recedes under the ring while its colour still names the book. Applied to the cover
    /// image only, inside its clip, so badges and the heart stay sharp under the overlay's scrim.
    /// It clears together with the overlay, after the finished arc's hold.
    func libraryDownloadCoverTreatment(_ state: LibraryDownloadState?) -> some View {
        modifier(LibraryDownloadCoverTreatment(state: state))
    }
}

private struct LibraryDownloadCoverTreatment: ViewModifier {
    let state: LibraryDownloadState?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isTreated: Bool { state != nil && state?.phase != .complete }

    func body(content: Content) -> some View {
        content
            .blur(radius: isTreated ? 6 : 0, opaque: true)
            .saturation(isTreated ? 0.55 : 1)
            .animation(
                AppMotion.stateChangeAnimation(reduceMotion: reduceMotion).delay(
                    isTreated ? 0 : LibraryDownloadCoverOverlay.completionHold(reduceMotion: reduceMotion)
                ),
                value: isTreated
            )
    }
}

// MARK: - Caption

/// The status that replaces the card's size or "Stream" while a download runs.
struct LibraryDownloadCaption: View {
    let state: LibraryDownloadState

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: state.phase == .failed ? "exclamationmark.circle" : "arrow.down.circle")
                .accessibilityHidden(true)
            Text(state.caption)
                .monospacedDigit()
                .contentTransition(.numericText(value: state.progress))
                .animation(AppMotion.stateChange, value: state.percent)
        }
        .font(.caption2)
        .foregroundStyle(state.phase == .failed ? Color.red : Color.secondary)
        .lineLimit(1)
    }
}

// MARK: - Placeholder card

/// A fresh LibriVox download has no book row until it finishes, so the grid shows this card in its
/// place: the same shape as `AudiobookCardView`, a generated cover, and the download overlay.
struct LibraryDownloadPlaceholderCard: View {
    let title: String
    let author: String
    let durationSeconds: Double?
    let state: LibraryDownloadState

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Color.clear
                .frame(
                    maxWidth: .infinity,
                    minHeight: LibraryCardMetrics.coverHeight,
                    maxHeight: LibraryCardMetrics.coverHeight
                )
                .overlay { GeneratedCoverView(title: title).libraryDownloadCoverTreatment(state) }
                .clipShape(RoundedRectangle(cornerRadius: LibraryCardMetrics.coverCornerRadius, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .foregroundStyle(.primary)

                if !author.isEmpty {
                    Text(author)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                HStack(spacing: 4) {
                    if let durationSeconds, durationSeconds > 0 {
                        Image(systemName: "clock")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                        Text(TimeFormatter.durationSummary(seconds: durationSeconds))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    LibraryDownloadCaption(state: state)
                }

                if state.phase == .failed, let message = state.failureMessage {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)

            Spacer(minLength: 0)
            // Stands in for the listening-progress capsule, so rows line up with real cards.
            Color.clear.frame(height: 4)
        }
        .padding(LibraryCardMetrics.padding)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            Color.cardWhite,
            in: RoundedRectangle(cornerRadius: LibraryCardMetrics.cardCornerRadius, style: .continuous)
        )
        .shadow(color: .black.opacity(0.07), radius: 12, x: 0, y: 4)
    }
}
