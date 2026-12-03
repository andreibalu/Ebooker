//
//  OnboardingScenes.swift
//  Pageless
//
//  The seven full-screen scenes of the welcome flow and their widgets.
//  Native rebuild of the prototype's `onboarding-scenes.jsx`. Preference controls bind
//  live to the app's existing @AppStorage keys (passed in as Bindings from the host), so
//  persistence, reversibility, and the final summary all share one source of truth.
//

import AVFoundation
import Speech
import SwiftUI

// MARK: - Choice model

enum OnboardingChoice: String {
    case free
    case own
}

// MARK: - Display helpers

private func resumeShort(_ option: ResumeBacktrackOption) -> String {
    switch option {
    case .exact:          "Exact"
    case .fifteenSeconds: "15s"
    case .thirtySeconds:  "30s"
    case .oneMinute:      "1 min"
    }
}

private func skipShort(_ value: Double) -> String { "\(Int(value))s" }

private func momentStepperLabel(_ option: MomentBacktrackOption) -> String {
    switch option {
    case .exact:          "At the moment"
    case .fifteenSeconds: "15s earlier"
    case .thirtySeconds:  "30s earlier"
    case .oneMinute:      "1 min earlier"
    case .twoMinutes:     "2 min earlier"
    }
}

// MARK: - Scene shell

/// Full-viewport panel: fixed 402pt content column (centered on wider screens), top/edge padding,
/// optional radial accent tint near the top, and gentle parallax drift away from center.
struct OBSceneShell<Content: View>: View {
    var tint: Bool = false
    /// Centers content both horizontally and vertically (used by the Done scene).
    var centered: Bool = false
    /// Centers content vertically only, keeping the default left alignment. Use for short scenes
    /// that otherwise hug the top.
    var verticalCenter: Bool = false
    let reduceMotion: Bool
    @ViewBuilder let content: () -> Content

    private var addSpacers: Bool { centered || verticalCenter }

    var body: some View {
        ZStack(alignment: .top) {
            if tint {
                RadialGradient(
                    colors: [OB.accentSoft, .clear],
                    center: UnitPoint(x: 0.5, y: 0.14),
                    startRadius: 0,
                    endRadius: 340
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
            }

            VStack(alignment: centered ? .center : .leading, spacing: 0) {
                if addSpacers { Spacer(minLength: 0) }
                content()
                if addSpacers { Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
            .padding(.horizontal, 26)
            .padding(.top, 64)
            .padding(.bottom, 52)
            .frame(maxWidth: 402)
            .frame(maxWidth: .infinity, alignment: .center)
            .obParallax(reduceMotion: reduceMotion)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: - Scene 1 · Choice

struct OBChoiceScene: View {
    let isActive: Bool
    let reduceMotion: Bool
    @Binding var choice: OnboardingChoice?
    let onPicked: () -> Void
    @State private var advanceTask: Task<Void, Never>?

    private func pick(_ value: OnboardingChoice) {
        advanceTask?.cancel()
        advanceTask = nil

        if choice == value {
            // Re-tapping the selected card clears it (Requirement B: reversible).
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : OBMotion.selection) { choice = nil }
        } else {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : OBMotion.selection) { choice = value }
            scheduleAdvance(for: value)
        }
    }

    private func scheduleAdvance(for value: OnboardingChoice) {
        advanceTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(620))
            guard !Task.isCancelled, isActive, choice == value else { return }
            onPicked()
        }
    }

    var body: some View {
        OBSceneShell(tint: true, reduceMotion: reduceMotion) {
            VStack(alignment: .leading, spacing: 0) {
                // Brand mark
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(OB.accent)
                        .frame(width: 26, height: 26)
                        .overlay(Image(systemName: "book.pages.fill").font(.system(size: 13)).foregroundStyle(.white))
                    Text("Unpaged")
                        .font(.system(size: 22, weight: .bold))
                        .tracking(-0.3)
                        .foregroundStyle(OB.label)
                }
                .padding(.bottom, 22)

                OBEyebrow(text: choice == nil ? "Welcome" : "Got it")
                OBHeadline(text: headline, size: 31)
                    .padding(.top, 10)
                OBSub(text: choice == nil
                      ? "Pick one — this sets your home tab. You can change it later."
                      : "You can switch anytime in your library.")
                    .padding(.top, 9)

                VStack(spacing: 14) {
                    choiceCard(.free, icon: "books.vertical.fill", title: "Shelves",
                               desc: "Thousands of free public-domain audiobooks, ready to play.",
                               tag: "No import needed")
                    choiceCard(.own, icon: "arrow.down.circle", title: "My books",
                               desc: "Bring audiobooks you already own. Import from Files.",
                               tag: "Your own library")
                }
                .padding(.top, 24)

                VStack(spacing: 6) {
                    Text(choice == nil ? "Scroll to continue" : "Setting up your playback…")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(OB.tertiary)
                    OBBounceChevron(isActive: isActive, reduceMotion: reduceMotion)
                }
                .frame(maxWidth: .infinity)
                .opacity(choice == nil ? 0.55 : 1)
                .padding(.top, 26)
            }
            .obReveal(active: isActive)
        }
        .onChange(of: isActive) { _, active in
            if !active {
                advanceTask?.cancel()
                advanceTask = nil
            }
        }
        .onDisappear {
            advanceTask?.cancel()
            advanceTask = nil
        }
    }

    private var headline: String {
        switch choice {
        case .free: "Starting with Shelves."
        case .own:  "Starting with your books."
        case nil:   "How do you want to start?"
        }
    }

    private func choiceCard(_ id: OnboardingChoice, icon: String, title: String, desc: String, tag: String) -> some View {
        let selected = choice == id
        return Button {
            pick(id)
        } label: {
            HStack(spacing: 15) {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(selected ? OB.accent : OB.accentSoft)
                    .frame(width: 52, height: 52)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 24))
                            .foregroundStyle(selected ? Color.white : OB.accent)
                    )
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text(title)
                            .font(.system(size: 19, weight: .bold))
                            .tracking(-0.38)
                            .foregroundStyle(OB.label)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 20, height: 20)
                                .background(Circle().fill(OB.accent))
                        }
                    }
                    Text(desc)
                        .font(.system(size: 13.5))
                        .foregroundStyle(OB.secondary)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text(tag)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(OB.accent)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(OB.accentSoft))
                        .padding(.top, 9)
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color.cardWhite)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(OB.accent, lineWidth: reduceMotion ? 2 : (selected ? 2 : 0))
                    .opacity(reduceMotion ? (selected ? 1 : 0) : 1)
            )
            .shadow(color: selected ? OB.accent.opacity(0.22) : .black.opacity(0.07),
                    radius: reduceMotion ? 7 : (selected ? 17 : 7),
                    y: reduceMotion ? 4 : (selected ? 14 : 4))
            .scaleEffect(reduceMotion ? 1 : (selected ? 1.025 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("onboarding.choice.\(id == .free ? "shelves" : "own")")
    }
}

private struct OBBounceChevron: View {
    let isActive: Bool
    let reduceMotion: Bool
    @State private var down = false

    var body: some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(OB.tertiary)
            .offset(y: down ? 5 : 0)
            .accessibilityHidden(true)
            .onAppear { updateAnimation(active: isActive) }
            .onChange(of: isActive) { _, active in updateAnimation(active: active) }
            .onChange(of: reduceMotion) { _, _ in updateAnimation(active: isActive) }
    }

    private func updateAnimation(active: Bool) {
        if active && !reduceMotion {
            withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                down = true
            }
        } else {
            withAnimation(nil) {
                down = false
            }
        }
    }
}

// MARK: - Scene 2 · Permissions

/// Asks for the two voice permissions (microphone + speech recognition) with real system prompts.
/// Skippable — scrolling is never blocked. Cards seed from the current authorization status, so a
/// returning user (or an onboarding re-run) starts with the right cards already "Allowed".
struct OBPermissionsScene: View {
    let isActive: Bool
    let reduceMotion: Bool
    @Binding var micGranted: Bool
    @Binding var speechGranted: Bool
    /// Called ~0.8s after the second permission lands; the host advances to the next scene.
    let onAllGranted: () -> Void

    @Environment(\.scenePhase) private var scenePhase

    private var bothGranted: Bool { micGranted && speechGranted }

    var body: some View {
        OBSceneShell(tint: true, verticalCenter: true, reduceMotion: reduceMotion) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    OBEyebrow(text: "Permissions")
                    OBHeadline(text: "Two quick permissions.", size: 30).padding(.top, 10)
                    OBSub(text: "Voice features need these. Everything is processed on your device.")
                        .padding(.top, 9)
                }
                .obReveal(active: isActive)

                VStack(spacing: 14) {
                    OBPermissionCard(icon: "mic.fill", title: "Microphone",
                                     desc: "So Unpaged can hear you when you use voice features.",
                                     identifier: "onboarding.permission.microphone",
                                     granted: micGranted, onAllow: allowMicrophone)
                        .obReveal(active: isActive, delay: 0.08)
                    OBPermissionCard(icon: "waveform", title: "Speech Recognition",
                                     desc: "Turns what you say into text — recognized on device.",
                                     identifier: "onboarding.permission.speech",
                                     granted: speechGranted, onAllow: allowSpeech)
                        .obReveal(active: isActive, delay: 0.16)
                }
                .padding(.top, 24)

                VStack(spacing: 6) {
                    Text(bothGranted ? "All set — moving on…"
                                     : "You can skip this and change it later in Settings.")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(OB.tertiary)
                        .multilineTextAlignment(.center)
                    OBBounceChevron(isActive: isActive, reduceMotion: reduceMotion)
                }
                .frame(maxWidth: .infinity)
                .opacity(bothGranted ? 1 : 0.55)
                .animation(reduceMotion ? .easeOut(duration: 0.2) : OBMotion.selection, value: bothGranted)
                .padding(.top, 26)
            }
        }
        .onAppear(perform: seedFromSystemStatus)
        // Catch grants made in the Settings app (the denied/restricted path sends users there).
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { seedFromSystemStatus() }
        }
    }

    // MARK: Authorization

    private func seedFromSystemStatus() {
        setGranted(mic: AVAudioApplication.shared.recordPermission == .granted,
                   speech: SFSpeechRecognizer.authorizationStatus() == .authorized)
    }

    private func allowMicrophone() {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            setGranted(mic: true, speech: speechGranted)
        case .undetermined:
            Task { @MainActor in
                let granted = await AVAudioApplication.requestRecordPermission()
                if granted {
                    setGranted(mic: true, speech: speechGranted)
                    scheduleAdvanceIfComplete()
                }
                // Denied: the Continue button stays available to open Settings — no extra error UI.
            }
        default:
            // .denied — the system prompt can't be shown again; route to Settings.
            openAppSettings()
        }
    }

    private func allowSpeech() {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            setGranted(mic: micGranted, speech: true)
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { status in
                Task { @MainActor in
                    if status == .authorized {
                        setGranted(mic: micGranted, speech: true)
                        scheduleAdvanceIfComplete()
                    }
                }
            }
        default:
            // .denied / .restricted — the system prompt can't be shown again; route to Settings.
            openAppSettings()
        }
    }

    private func setGranted(mic: Bool, speech: Bool) {
        guard mic != micGranted || speech != speechGranted else { return }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.2)) {
                micGranted = mic
                speechGranted = speech
            }
        } else {
            withAnimation(OBMotion.selection) {
                micGranted = mic
                speechGranted = speech
            }
        }
    }

    /// Auto-advance only when the second grant comes from this scene's own buttons.
    private func scheduleAdvanceIfComplete() {
        guard bothGranted else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.82) { onAllGranted() }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

/// Icon tile + title + description with a full-width Continue button before authorization. Granted:
/// tile fills accent, button flips to accent-soft "Allowed" with a leading check, card gains an
/// accent ring + glow. Continue also routes to Settings when authorization was previously denied.
private struct OBPermissionCard: View {
    let icon: String
    let title: String
    let desc: String
    let identifier: String
    let granted: Bool
    let onAllow: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 15) {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(granted ? OB.accent : OB.accentSoft)
                    .frame(width: 52, height: 52)
                    .overlay(
                        Image(systemName: icon)
                            .font(.system(size: 24))
                            .foregroundStyle(granted ? Color.white : OB.accent)
                    )
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17.5, weight: .semibold))
                        .tracking(-0.35)
                        .foregroundStyle(OB.label)
                    Text(desc)
                        .font(.system(size: 13))
                        .foregroundStyle(OB.secondary)
                        .lineSpacing(2.5)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button(action: onAllow) {
                HStack(spacing: 7) {
                    if granted {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 19, height: 19)
                            .background(Circle().fill(OB.accent))
                    }
                    Text(granted ? "Allowed" : "Continue")
                        .font(.system(size: 15, weight: .bold))
                        .tracking(-0.15)
                }
                .foregroundStyle(granted ? OB.accent : Color.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(granted ? OB.accentSoft : OB.accent)
                )
                .shadow(color: granted ? .clear : OB.accent.opacity(0.3), radius: 10, y: 8)
            }
            .buttonStyle(OBPressButtonStyle())
            .disabled(granted)
            .accessibilityLabel(granted ? "\(title) allowed" : "Allow \(title)")
            .accessibilityIdentifier(identifier)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.cardWhite))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(OB.accent, lineWidth: granted ? 1.5 : 0)
        )
        .shadow(color: granted ? OB.accent.opacity(0.16) : .black.opacity(0.07),
                radius: granted ? 13 : 7, y: granted ? 5 : 4)
    }
}

// MARK: - Scene 3 · Playback

struct OBPlaybackScene: View {
    let isActive: Bool
    let reduceMotion: Bool
    @Binding var resume: Double
    @Binding var skipBack: Double
    @Binding var skipForward: Double
    @Binding var moment: Double

    var body: some View {
        OBSceneShell(reduceMotion: reduceMotion) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    OBEyebrow(text: "Playback")
                    OBHeadline(text: "Set up listening.", size: 30).padding(.top, 10)
                    OBSub(text: "Three quick choices. The defaults are good too.").padding(.top, 9)
                }
                .obReveal(active: isActive)

                VStack(spacing: 14) {
                    prefBlock(icon: "play.circle", title: "On resume",
                              caption: "Rewind a little when you press play after a break.",
                              delay: 0.08) {
                        OBResumeSlider(selection: $resume, reduceMotion: reduceMotion)
                    }

                    prefBlock(icon: "gobackward.30", title: "Skip buttons",
                              caption: "How far the back and forward buttons jump.",
                              delay: 0.16) {
                        VStack(spacing: 10) {
                            OBChipRow(value: $skipBack, label: "Skip back", identifier: "onboarding.skipBack",
                                      leadingSymbol: "gobackward.30", reduceMotion: reduceMotion)
                            OBChipRow(value: $skipForward, label: "Skip forward", identifier: "onboarding.skipForward",
                                      leadingSymbol: "goforward.30", reduceMotion: reduceMotion)
                        }
                    }

                    prefBlock(icon: "bookmark.fill", title: "Save moment offset",
                              caption: "Where a saved moment lands relative to now.",
                              delay: 0.24) {
                        OBStepper(value: $moment, reduceMotion: reduceMotion)
                    }
                }
                .padding(.top, 22)
            }
        }
    }

    private func prefBlock<Content: View>(
        icon: String, title: String, caption: String, delay: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 17)).foregroundStyle(OB.accent)
                Text(title)
                    .font(.system(size: 16, weight: .bold))
                    .tracking(-0.32)
                    .foregroundStyle(OB.label)
            }
            .padding(.bottom, 4)
            Text(caption)
                .font(.system(size: 12.5))
                .foregroundStyle(OB.secondary)
                .padding(.bottom, 15)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.cardWhite))
        .shadow(color: .black.opacity(0.06), radius: 7, y: 4)
        .obReveal(active: isActive, delay: delay)
    }
}

/// Resume-rewind amount as a magnetic snap slider. Four stops (Exact → 1 min); the thumb locks to
/// the nearest stop as you drag — no free glide to fight, no value to "land" — and the whole track
/// is tappable. The amber fill is the rewind amount: more fill = more rewind. The serif value above
/// updates live so it doubles as a readout while dragging.
private struct OBResumeSlider: View {
    @Binding var selection: Double
    let reduceMotion: Bool

    private let options = ResumeBacktrackOption.allCases   // .exact, 15s, 30s, 1 min (left → right)
    private let inset: CGFloat = 17           // half the thumb — keeps the thumb fully on-track at the ends
    private let thumbSize: CGFloat = 34
    private let trackHeight: CGFloat = 8

    /// Live stop while dragging; falls back to the committed selection when idle.
    @State private var dragIndex: Int? = nil
    @State private var lastHaptic = -1
    private let haptics = UISelectionFeedbackGenerator()

    private var index: Int {
        options.firstIndex(where: { $0.rawValue == selection }) ?? options.count - 1
    }
    private var liveIndex: Int { dragIndex ?? index }

    var body: some View {
        VStack(spacing: 15) {
            obSerif(resumeShort(options[liveIndex]), size: 40, color: OB.accent)
                .accessibilityHidden(true)

            GeometryReader { geo in
                let w = geo.size.width
                let span = max(1, w - inset * 2)
                let midY = thumbSize / 2
                let x: (Int) -> CGFloat = { i in inset + span * CGFloat(i) / CGFloat(options.count - 1) }
                let thumbX = x(liveIndex)

                ZStack {
                    // Base track (runs between the first and last stops)
                    Capsule()
                        .fill(OB.fill(0.08))
                        .frame(width: span, height: trackHeight)
                        .position(x: w / 2, y: midY)

                    // Amber fill from the first stop up to the thumb
                    Capsule()
                        .fill(OB.accent)
                        .frame(width: max(0, thumbX - inset), height: trackHeight)
                        .position(x: inset + max(0, thumbX - inset) / 2, y: midY)

                    // Stop dots — white once the fill has passed them, faint otherwise
                    ForEach(options.indices, id: \.self) { i in
                        Circle()
                            .fill(i <= liveIndex ? Color.white.opacity(0.9) : OB.fill(0.22))
                            .frame(width: 5, height: 5)
                            .position(x: x(i), y: midY)
                    }

                    // Thumb
                    Circle()
                        .fill(Color.cardWhite)
                        .frame(width: thumbSize, height: thumbSize)
                        .overlay(Circle().strokeBorder(OB.accent, lineWidth: 2.5))
                        .overlay(Circle().fill(OB.accent).frame(width: 12, height: 12))
                        .shadow(color: OB.accent.opacity(0.3), radius: 6, y: 3)
                        .position(x: thumbX, y: midY)
                }
                .frame(width: w, height: thumbSize)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in update(toX: v.location.x, span: span) }
                        .onEnded { _ in commit() }
                )
            }
            .frame(height: thumbSize)
            .accessibilityElement()
            .accessibilityLabel("Rewind on resume")
            .accessibilityValue(resumeShort(options[index]))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(by: 1)
                case .decrement: step(by: -1)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("onboarding.resume")

            // Stop labels, aligned under each dot
            HStack(spacing: 0) {
                ForEach(options.indices, id: \.self) { i in
                    Text(resumeShort(options[i]))
                        .font(.system(size: 11.5, weight: i == liveIndex ? .bold : .semibold))
                        .foregroundStyle(i == liveIndex ? OB.accent : OB.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        }
        .onAppear { haptics.prepare() }
    }

    /// VoiceOver swipe up/down moves one stop.
    private func step(by delta: Int) {
        dragIndex = max(0, min(options.count - 1, index + delta))
        commit()
    }

    /// Nearest stop to a touch x within the track span.
    private func nearestIndex(toX px: CGFloat, span: CGFloat) -> Int {
        let frac = (px - inset) / span
        let raw = frac * CGFloat(options.count - 1)
        return max(0, min(options.count - 1, Int(raw.rounded())))
    }

    private func update(toX px: CGFloat, span: CGFloat) {
        let i = nearestIndex(toX: px, span: span)
        if i != lastHaptic {
            lastHaptic = i
            if !reduceMotion { haptics.selectionChanged() }
        }
        guard i != dragIndex else { return }
        if reduceMotion {
            dragIndex = i
        } else {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) { dragIndex = i }
        }
    }

    private func commit() {
        let target = dragIndex ?? index
        lastHaptic = -1
        if reduceMotion {
            selection = options[target].rawValue
            dragIndex = nil
        } else {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.78)) {
                selection = options[target].rawValue
                dragIndex = nil
            }
        }
    }
}

/// Three equal chips (15s / 30s / 45s) led by a skip glyph.
private struct OBChipRow: View {
    @Binding var value: Double
    let label: String
    let identifier: String
    let leadingSymbol: String
    let reduceMotion: Bool
    private let options = SkipIntervalOption.allCases

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: leadingSymbol)
                .font(.system(size: 20))
                .foregroundStyle(OB.secondary)
                .frame(width: 30)
                .accessibilityHidden(true)
            ForEach(options) { option in
                let on = option.rawValue == value
                Button {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.2) : OBMotion.selection) {
                        value = option.rawValue
                    }
                } label: {
                    Text(skipShort(option.rawValue))
                        .font(.system(size: 14.5, weight: .semibold))
                        .tracking(-0.14)
                        .foregroundStyle(on ? Color.white : OB.label)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(on ? OB.accent : OB.fill(0.06))
                        )
                        .shadow(color: on ? OB.accent.opacity(0.28) : .clear, radius: 8, y: 6)
                        .offset(y: reduceMotion ? 0 : (on ? -1 : 0))
                }
                .buttonStyle(.plain)
                // Both rows show the same chips; the row name tells VoiceOver which one this is.
                .accessibilityLabel("\(label) \(option.title)")
                .accessibilityAddTraits(on ? .isSelected : [])
                .accessibilityIdentifier("\(identifier).\(Int(option.rawValue))")
            }
        }
    }
}

/// − / value / + stepper across the moment-offset options.
private struct OBStepper: View {
    @Binding var value: Double
    let reduceMotion: Bool
    private let options = MomentBacktrackOption.allCases

    private var index: Int { options.firstIndex(where: { $0.rawValue == value }) ?? 0 }

    var body: some View {
        HStack(spacing: 12) {
            stepButton("minus", label: "Earlier moment offset", disabled: index <= 0) {
                set(index - 1)
            }
            Text(momentStepperLabel(options[index]))
                .font(.system(size: 17, weight: .bold))
                .tracking(-0.17)
                .foregroundStyle(OB.accent)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(OB.accentSoft))
                .accessibilityIdentifier("onboarding.momentOffset")
            stepButton("plus", label: "Later moment offset", disabled: index >= options.count - 1) {
                set(index + 1)
            }
        }
    }

    private func set(_ newIndex: Int) {
        let clamped = max(0, min(options.count - 1, newIndex))
        if reduceMotion {
            value = options[clamped].rawValue
        } else {
            withAnimation(OBMotion.selection) { value = options[clamped].rawValue }
        }
    }

    private func stepButton(_ symbol: String, label: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .regular))
                .foregroundStyle(disabled ? OB.tertiary : OB.label)
                .frame(width: 46, height: 46)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(OB.fill(0.06)))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(label)
    }
}

// MARK: - Scene 4 · Stats

struct OBStatsScene: View {
    let isActive: Bool
    let reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        OBSceneShell(tint: true, reduceMotion: reduceMotion) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    HStack(spacing: 8) {
                        OBEyebrow(text: "If you stick with it")
                        Text("A sample year")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(OB.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(OB.fill(0.06)))
                    }
                    OBHeadline(text: "Imagine your year.", size: 32).padding(.top, 10)
                    OBSub(text: "Unpaged keeps count, quietly. Here's what a year can look like.").padding(.top, 9)
                }
                .obReveal(active: isActive)

                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if reduceMotion {
                        // Reduce Motion: show the final figure immediately, no count-up.
                        obSerif("127", size: 92, color: OB.accent)
                    } else {
                        CountUpText(target: 127, duration: 1.7, ease: .easeOutQuint, trigger: isActive) { value in
                            obSerif("\(Int(value))", size: 92, color: OB.accent)
                        }
                    }
                    obSerif("hours", size: 30).opacity(0.75)
                }
                .padding(.top, 26)

                (Text("across ").foregroundColor(OB.secondary)
                 + Text("240 sessions").foregroundColor(OB.label).fontWeight(.semibold)
                 + Text(" and ").foregroundColor(OB.secondary)
                 + Text("168 days").foregroundColor(OB.label).fontWeight(.semibold)
                 + Text(".").foregroundColor(OB.secondary))
                    .font(.system(size: 15.5))
                    .padding(.top, 6)
                    .obReveal(active: isActive, delay: 0.2)

                VStack(spacing: 12) {
                    OBHeatmap(active: isActive, reduceMotion: reduceMotion, dark: colorScheme == .dark)
                    HStack {
                        ForEach(["JAN", "APR", "JUL", "OCT", "DEC"], id: \.self) { label in
                            Text(label)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(OB.tertiary)
                            if label != "DEC" { Spacer() }
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .padding(.vertical, 18)
                .padding(.horizontal, 14)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.cardWhite))
                .shadow(color: .black.opacity(0.06), radius: 7, y: 4)
                .padding(.top, 26)
                .obReveal(active: isActive, delay: 0.12)

                HStack(spacing: 10) {
                    metric("34", sub: "d", label: "Best streak", delay: 0.08)
                    metric("9", sub: nil, label: "Books done", delay: 0.18)
                    metric("9", sub: "PM", label: "Peak hour", delay: 0.28)
                }
                .padding(.top, 14)
            }
        }
    }

    private func metric(_ big: String, sub: String?, label: String, delay: Double) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                obSerif(big, size: 26)
                if let sub {
                    Text(sub).font(.system(size: 11, weight: .semibold)).foregroundStyle(OB.secondary)
                }
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(OB.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.cardWhite))
        .shadow(color: .black.opacity(0.05), radius: 5, y: 3)
        .obReveal(active: isActive, delay: delay)
    }
}

private struct OBHeatmap: View {
    let active: Bool
    let reduceMotion: Bool
    let dark: Bool

    private let weeks = 17
    private let days = 7
    private let levels: [Int] = OBHeatmap.makeLevels(seed: 99, count: 17 * 7)
    @State private var revealed = false

    static func makeLevels(seed: UInt32, count: Int) -> [Int] {
        var s = seed
        var out: [Int] = []
        for _ in 0..<count {
            s = s &* 1664525 &+ 1013904223
            let r = Double(s) / 4294967296.0
            out.append(r < 0.18 ? 0 : r < 0.42 ? 1 : r < 0.68 ? 2 : r < 0.88 ? 3 : 4)
        }
        return out
    }

    var body: some View {
        HStack(spacing: 3.5) {
            ForEach(0..<weeks, id: \.self) { wi in
                VStack(spacing: 3.5) {
                    ForEach(0..<days, id: \.self) { di in
                        let level = levels[wi * days + di]
                        RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                            .fill(revealed ? OB.heat(level, dark: dark)
                                  : (dark ? Color.white.opacity(0.05) : Color.black.opacity(0.05)))
                            .frame(width: 13, height: 13)
                            .scaleEffect(revealed ? 1 : 0.4)
                            .opacity(revealed ? 1 : 0)
                            .animation(reduceMotion ? nil
                                       : OBMotion.settle.delay(Double(wi + di) * 0.011),
                                       value: revealed)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .onAppear { if active { revealed = true } }
        .onChange(of: active) { _, isActive in if isActive { revealed = true } }
    }
}

// MARK: - Scene 5 · Apple Intelligence

struct OBIntelligenceScene: View {
    let isActive: Bool
    let reduceMotion: Bool

    var body: some View {
        OBSceneShell(verticalCenter: true, reduceMotion: reduceMotion) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    HStack(spacing: 7) {
                        Image(systemName: "sparkles").font(.system(size: 14)).foregroundStyle(OB.accent)
                        OBEyebrow(text: "Apple Intelligence")
                    }
                    OBHeadline(text: "Moments, named for you.", size: 30).padding(.top, 10)
                    OBSub(text: "Save a spot and Unpaged suggests a title from what you just heard.").padding(.top, 9)
                }
                .obReveal(active: isActive)

                OBMomentNameCard(active: isActive, reduceMotion: reduceMotion)
                    .padding(.top, 22)
                    .obReveal(active: isActive, delay: 0.14)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.uturn.left").font(.system(size: 14)).foregroundStyle(OB.accent)
                        Text("Pick up where you left off")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(OB.label)
                    }
                    Text("You left off as Bingley settles at Netherfield and Mrs. Bennet plans the Meryton ball.")
                        .font(.system(size: 14))
                        .foregroundStyle(OB.secondary)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 12)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(OB.accentSoft).frame(width: 2)
                        }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.cardWhite))
                .shadow(color: .black.opacity(0.06), radius: 7, y: 4)
                .padding(.top, 14)
                .obReveal(active: isActive, delay: 0.22)

                HStack(spacing: 8) {
                    Image(systemName: "internaldrive").font(.system(size: 13)).foregroundStyle(OB.tertiary)
                    Text("Runs on your device. Nothing leaves your phone.")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(OB.tertiary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 16)
                .obReveal(active: isActive, delay: 0.3)
            }
        }
    }
}

private struct OBMomentNameCard: View {
    let active: Bool
    let reduceMotion: Bool
    @State private var named = false

    var body: some View {
        HStack(spacing: 13) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: "7B6CE5"), Color(hex: "3B2E9E")],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 46, height: 58)
                .overlay(
                    Text("P")
                        .font(.system(size: 22, weight: .regular, design: .serif))
                        .foregroundStyle(Color.white.opacity(0.92))
                )

            VStack(alignment: .leading, spacing: 3) {
                Text("SAVED MOMENT · 1:24:07")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(OB.secondary)
                ZStack(alignment: .leading) {
                    Text("Untitled moment")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(OB.tertiary)
                        .opacity(named ? 0 : 1)
                        .offset(y: named ? -8 : 0)
                    Text("First impression of Mr. Darcy")
                        .font(.system(size: 16, weight: .semibold))
                        .tracking(-0.16)
                        .foregroundStyle(OB.label)
                        .lineLimit(1)
                        .opacity(named ? 1 : 0)
                        .offset(y: named ? 0 : 8)
                }
                .frame(height: 22, alignment: .leading)
                .clipped()
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: "sparkles")
                .font(.system(size: 14))
                .foregroundStyle(named ? OB.accent : OB.tertiary)
                .frame(width: 30, height: 30)
                .background(Circle().fill(named ? OB.accentSoft : OB.fill(0.06)))
                .scaleEffect(named ? 1 : 0.8)
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.cardWhite))
        .shadow(color: .black.opacity(0.06), radius: 7, y: 4)
        .onChange(of: active) { _, isActive in if isActive { schedule() } }
        .onAppear { if active { schedule() } }
    }

    private func schedule() {
        guard !named else { return }
        if reduceMotion {
            named = true
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) {
            withAnimation(OBMotion.settle) { named = true }
        }
    }
}

// MARK: - Scene 6 · iCloud sync

/// Explains sync and offers it as an opt-in. Sync is free, so the toggle binds the same
/// `iCloudSyncEnabled` key Settings uses; like Settings, it takes effect on the next launch.
struct OBCloudScene: View {
    let isActive: Bool
    let reduceMotion: Bool
    @Binding var syncEnabled: Bool

    @State private var hasAccount = IcloudSyncGate.hasUbiquityIdentity()

    var body: some View {
        OBSceneShell(tint: true, verticalCenter: true, reduceMotion: reduceMotion) {
            VStack(alignment: .leading, spacing: 0) {
                Group {
                    HStack(spacing: 7) {
                        Image(systemName: "icloud.fill").font(.system(size: 15)).foregroundStyle(OB.accent)
                        OBEyebrow(text: "iCloud Sync")
                    }
                    OBHeadline(text: "Everything in sync.", size: 31).padding(.top, 10)
                    OBSub(text: "Pick up on another iPhone, right where you stopped.").padding(.top, 9)
                }
                .obReveal(active: isActive)

                OBSyncGraphic(active: isActive, reduceMotion: reduceMotion)
                    .padding(.top, 18)
                    .padding(.bottom, 18)
                    .obReveal(active: isActive, delay: 0.12)

                VStack(alignment: .leading, spacing: 10) {
                    benefitRow("play.circle", "Progress, moments and history stay in sync.", delay: 0.18)
                    benefitRow("icloud.and.arrow.up", "Your books’ audio can come along too.", delay: 0.26)
                    benefitRow("lock", "Private — through your own iCloud account.", delay: 0.34)
                }

                syncCard
                    .padding(.top, 16)
                    .obReveal(active: isActive, delay: 0.42)
            }
        }
    }

    private var syncCard: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(syncEnabled ? OB.accent : OB.accentSoft)
                .frame(width: 44, height: 44)
                .overlay(
                    Image(systemName: "arrow.triangle.2.circlepath.icloud")
                        .font(.system(size: 20))
                        .foregroundStyle(syncEnabled ? Color.white : OB.accent)
                )
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sync with iCloud · Free")
                    .font(.system(size: 16, weight: .semibold))
                    .tracking(-0.3)
                    .foregroundStyle(OB.label)
                    .lineLimit(1)
                Text(caption)
                    .font(.system(size: 12.5))
                    .foregroundStyle(OB.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Toggle("Sync with iCloud", isOn: $syncEnabled)
                .labelsHidden()
                .tint(OB.accent)
                .disabled(!hasAccount)
                .accessibilityIdentifier("onboarding.icloud.toggle")
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.cardWhite))
        .shadow(color: .black.opacity(0.07), radius: 7, y: 4)
        .animation(reduceMotion ? .easeOut(duration: 0.2) : OBMotion.selection, value: syncEnabled)
    }

    private var caption: String {
        guard hasAccount else { return "Sign in to iCloud in Settings to use sync." }
        let active = IcloudSyncGate.isEnabled()
        switch (syncEnabled, active) {
        case (true, false): return "Starts the next time you open Unpaged."
        case (false, true): return "Stops the next time you open Unpaged."
        case (true, true): return "On. Your library syncs across your iPhones."
        case (false, false): return "Off. You can turn it on in Settings anytime."
        }
    }

    private func benefitRow(_ symbol: String, _ text: String, delay: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17))
                .foregroundStyle(OB.accent)
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(OB.accentSoft))
            Text(text)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundStyle(OB.label)
                .fixedSize(horizontal: false, vertical: true)
        }
        .obReveal(active: isActive, delay: delay)
    }
}

/// Two iPhone glyphs across the top, a central pulsing iCloud badge, dotted accent connectors.
/// Requirement C: captions sit *above* each glyph and connectors run from the glyph's bottom edge
/// down to the cloud, so a line never crosses a device box or its caption.
private struct OBSyncGraphic: View {
    let active: Bool
    let reduceMotion: Bool

    private let canvasW: CGFloat = 360
    private let canvasH: CGFloat = 168

    // Device glyph centers and box sizes. Tops aligned so all captions share one row above them.
    private struct Device { let center: CGPoint; let size: CGSize; let cornerRadius: CGFloat; let label: String }
    // Unpaged is iPhone-only, so the art shows one iPhone syncing with another.
    private var devices: [Device] {
        let topY: CGFloat = 30
        let size = CGSize(width: 34, height: 60)
        return [
            Device(center: CGPoint(x: 78, y: topY + size.height / 2), size: size, cornerRadius: 9, label: "This iPhone"),
            Device(center: CGPoint(x: canvasW - 78, y: topY + size.height / 2), size: size, cornerRadius: 9, label: "Another iPhone")
        ]
    }
    private var cloudCenter: CGPoint { CGPoint(x: canvasW / 2, y: 122) }

    @State private var pulse = false
    @State private var drawn = false

    var body: some View {
        ZStack {
            // Dotted connectors — run from the cloud up to the bottom edge of each device box
            // (+ small gap). Captions live above the boxes, so a line never reaches a label.
            ForEach(devices.indices, id: \.self) { i in
                let d = devices[i]
                let end = CGPoint(x: d.center.x, y: d.center.y + d.size.height / 2 + 6)
                Path { p in
                    p.move(to: cloudCenter)
                    p.addLine(to: end)
                }
                .trim(from: 0, to: drawn ? 1 : 0)
                .stroke(OB.accent.opacity(0.55),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [5, 6]))
            }

            // Device glyphs — box centered at `d.center`; caption placed *above* the box so neither
            // the box nor the label sits on the downward connector path.
            ForEach(devices.indices, id: \.self) { i in
                let d = devices[i]
                RoundedRectangle(cornerRadius: d.cornerRadius, style: .continuous)
                    .fill(Color.cardWhite)
                    .frame(width: d.size.width, height: d.size.height)
                    .overlay(
                        RoundedRectangle(cornerRadius: d.cornerRadius, style: .continuous)
                            .strokeBorder(OB.fill(0.10), lineWidth: 1.5)
                    )
                    .overlay(alignment: .top) {
                        // Dynamic Island, so the glyph reads as an iPhone.
                        Capsule()
                            .fill(OB.fill(0.16))
                            .frame(width: 11, height: 3.5)
                            .padding(.top, 5)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 4)
                    .position(d.center)
                    .opacity(drawn ? 1 : 0)

                Text(d.label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(OB.tertiary)
                    .position(x: d.center.x, y: d.center.y - d.size.height / 2 - 11)
                    .opacity(drawn ? 1 : 0)
            }

            // Central cloud badge
            ZStack {
                if !reduceMotion {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(OB.accent.opacity(0.4), lineWidth: 2)
                        .frame(width: 76, height: 76)
                        .scaleEffect(pulse ? 1.6 : 1)
                        .opacity(pulse ? 0 : 0.5)
                }
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(OB.accent)
                    .frame(width: 76, height: 76)
                    .overlay(Image(systemName: "icloud.fill").font(.system(size: 34)).foregroundStyle(.white))
                    .shadow(color: OB.accent.opacity(0.4), radius: 15, y: 12)
            }
            .position(cloudCenter)
            .scaleEffect(drawn ? 1 : 0.7)
            .opacity(drawn ? 1 : 0)
        }
        .frame(width: canvasW, height: canvasH)
        .frame(maxWidth: .infinity)
        .onAppear { if active { start() } }
        .onChange(of: active) { _, isActive in if isActive { start() } }
    }

    private func start() {
        if reduceMotion {
            drawn = true
            return
        }
        withAnimation(OBMotion.reveal()) { drawn = true }
        withAnimation(.easeOut(duration: 2.4).repeatForever(autoreverses: false)) { pulse = true }
    }
}

// MARK: - Scene 7 · Done

struct OBDoneScene: View {
    let isActive: Bool
    let reduceMotion: Bool
    let choice: OnboardingChoice?
    let micGranted: Bool
    let speechGranted: Bool
    let resume: Double
    let skipBack: Double
    let skipForward: Double
    let moment: Double
    let onOpen: () -> Void

    @State private var popped = false

    var body: some View {
        OBSceneShell(tint: true, centered: true, reduceMotion: reduceMotion) {
            VStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(OB.accent)
                    .frame(width: 72, height: 72)
                    .overlay(Image(systemName: "checkmark").font(.system(size: 34, weight: .bold)).foregroundStyle(.white))
                    .shadow(color: OB.accent.opacity(0.4), radius: 18, y: 16)
                    .scaleEffect(popped ? 1 : 0.5)
                    .opacity(popped ? 1 : 0)

                OBHeadline(text: "You're all set.", size: 34).padding(.top, 22)

                (Text("Starting with ").foregroundColor(OB.secondary)
                 + Text(choice == .own ? "your books" : "Shelves").foregroundColor(OB.label).fontWeight(.semibold)
                 + Text(". Adjust anything in Settings whenever you like.").foregroundColor(OB.secondary))
                    .font(.system(size: 15.5))
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 280)
                    .padding(.top, 10)

                summaryCard.padding(.top, 22)

                Button(action: onOpen) {
                    Text("Open Library")
                        .font(.system(size: 16.5, weight: .bold))
                        .tracking(-0.16)
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 16)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(OB.accent))
                        .shadow(color: OB.accent.opacity(0.36), radius: 13, y: 10)
                }
                .buttonStyle(OBPressButtonStyle())
                .frame(maxWidth: 320)
                .padding(.top, 24)

                Text("Takes you straight to your books.")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(OB.tertiary)
                    .padding(.top, 12)
            }
            .frame(maxWidth: .infinity)
            .onAppear { if isActive { pop() } }
            .onChange(of: isActive) { _, active in if active { pop() } }
        }
    }

    private func pop() {
        guard !popped else { return }
        if reduceMotion { popped = true } else {
            withAnimation(OBMotion.settle) { popped = true }
        }
    }

    private var voiceAccess: String {
        switch (micGranted, speechGranted) {
        case (true, true):   "Allowed"
        case (true, false):  "Mic only"
        case (false, true):  "Speech only"
        case (false, false): "Skipped"
        }
    }

    private var summaryCard: some View {
        let rows: [(String, String)] = [
            ("Home tab", choice == .own ? "My books" : "Shelves"),
            ("Voice access", voiceAccess),
            ("On resume", resumeShort(ResumeBacktrackOption(rawValue: resume) ?? .oneMinute)),
            ("Skip", "\(skipShort(skipBack)) / \(skipShort(skipForward))"),
            ("Moment offset", momentStepperLabel(MomentBacktrackOption(rawValue: moment) ?? .exact).lowercased())
        ]
        return VStack(spacing: 0) {
            ForEach(rows.indices, id: \.self) { i in
                HStack {
                    Text(rows[i].0).font(.system(size: 13.5)).foregroundStyle(OB.secondary)
                    Spacer()
                    Text(rows[i].1).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(OB.label)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("onboarding.summary.\(i)")
                .padding(.vertical, 11)
                if i < rows.count - 1 {
                    Rectangle().fill(OB.separator).frame(height: 0.5)
                }
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: 320)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.cardWhite))
        .shadow(color: .black.opacity(0.06), radius: 7, y: 4)
    }
}

private struct OBPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : 1))
            .opacity(reduceMotion && configuration.isPressed ? 0.82 : 1)
            .animation(OBMotion.press, value: configuration.isPressed)
    }
}
