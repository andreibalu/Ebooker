//
//  PlaybackSpeedSheet.swift
//  Pageless
//

import SwiftData
import SwiftUI
import UIKit

struct PlaybackSpeedSheet: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    @Query private var audiobooks: [Audiobook]
    @AppStorage(PlaybackSettingKey.defaultPlaybackRate.rawValue) private var defaultPlaybackRate = 1.0

    @State private var selectionHaptic = UISelectionFeedbackGenerator()
    /// The player's preset speeds; Settings → Default Speed offers the same list.
    static let presets: [Double] = [0.8, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
    private var presets: [Double] { Self.presets }

    var body: some View {
        NavigationStack {
            ViewThatFits(in: .vertical) {
                VStack(spacing: 16) {
                    speedControlCard
                    presetsStrip
                    defaultsActionsIfLoaded
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)

                ScrollView {
                    VStack(spacing: 16) {
                        speedControlCard
                        presetsStrip
                        defaultsActionsIfLoaded
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
                .scrollContentBackground(.hidden)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(Color.cream.ignoresSafeArea())
            .navigationTitle("Playback Speed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color.cream, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            selectionHaptic.prepare()
        }
    }

    // MARK: - Speed Control Card

    private var speedControlCard: some View {
        VStack(spacing: 16) {
            VStack(spacing: 4) {
                Text(PlayerQuickActionDisplay.playbackRateSymbolTitle(for: player.playbackRate))
                    .font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("speed.readout")

                Text(remainingCaption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .contentTransition(.numericText())
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("speed.remaining")
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: player.playbackRate)

            HStack(spacing: 14) {
                stepButton(
                    systemImage: "minus",
                    label: "Decrease speed",
                    identifier: "speed.decrement",
                    disabled: player.playbackRate <= AudioPlayerManager.minPlaybackRate + 0.001
                ) {
                    step(by: -AudioPlayerManager.playbackRateStep)
                }

                SpeedSlider(
                    value: player.playbackRate,
                    range: AudioPlayerManager.minPlaybackRate...AudioPlayerManager.maxPlaybackRate,
                    step: AudioPlayerManager.playbackRateStep,
                    onChange: { newValue in
                        let normalized = AudioPlayerManager.normalizedPlaybackRate(newValue)
                        if abs(normalized - player.playbackRate) >= 0.001 {
                            selectionHaptic.selectionChanged()
                            player.setPlaybackRate(normalized, persist: false)
                        }
                    },
                    onCommit: { newValue in
                        let normalized = AudioPlayerManager.normalizedPlaybackRate(newValue)
                        if abs(normalized - player.playbackRate) >= 0.001 {
                            selectionHaptic.selectionChanged()
                        }
                        player.setPlaybackRate(normalized)
                    }
                )
                .accessibilityLabel("Playback speed")
                .accessibilityValue(PlayerQuickActionDisplay.playbackRateSymbolTitle(for: player.playbackRate))
                .accessibilityIdentifier("speed.slider")

                stepButton(
                    systemImage: "plus",
                    label: "Increase speed",
                    identifier: "speed.increment",
                    disabled: player.playbackRate >= AudioPlayerManager.maxPlaybackRate - 0.001
                ) {
                    step(by: AudioPlayerManager.playbackRateStep)
                }
            }

            HStack {
                Text("0.5×")
                Spacer()
                Text("3×")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 54)
            .accessibilityHidden(true)
        }
        .padding(18)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
    }

    private func stepButton(
        systemImage: String,
        label: String,
        identifier: String,
        disabled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary)
                .frame(width: 40, height: 40)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.94))
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Presets Grid

    private let presetColumns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)

    private var presetsStrip: some View {
        LazyVGrid(columns: presetColumns, spacing: 8) {
            ForEach(presets, id: \.self) { rate in
                let isSelected = abs(player.playbackRate - rate) < 0.005
                Button {
                    selectionHaptic.selectionChanged()
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        player.setPlaybackRate(rate)
                    }
                } label: {
                    Text(PlayerQuickActionDisplay.playbackRateSymbolTitle(for: rate))
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(
                            isSelected ? Color.primary : Color.cardWhite,
                            in: Capsule()
                        )
                        .foregroundStyle(isSelected ? Color.cream : Color.primary)
                        .overlay(
                            Capsule()
                                .strokeBorder(
                                    isSelected ? Color.clear : Color.primary.opacity(0.08),
                                    lineWidth: 1
                                )
                        )
                }
                .buttonStyle(TactileScaleButtonStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier("speed.preset.\(Int((rate * 100).rounded()))")
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    // MARK: - Defaults

    @ViewBuilder
    private var defaultsActionsIfLoaded: some View {
        if player.currentAudiobook != nil {
            let speed = PlayerQuickActionDisplay.playbackRateSymbolTitle(for: player.playbackRate)
            let count = audiobooks.filter(\.isInActiveLibrary).count
            AudioDefaultsActions(
                identifierPrefix: "speed",
                isDefault: abs(defaultPlaybackRate - player.playbackRate) < 0.005,
                applyTitle: "Play All Books at \(speed)?",
                applyMessage: "Every book in your library (\(AudioDefaultsActions.bookCountText(count))) plays at \(speed). New books start at \(speed) too.",
                setAsDefault: { player.setPlaybackRateAsDefault() },
                applyToAll: { try player.applyPlaybackRateToAllBooks(modelContext: modelContext) }
            )
        }
    }

    // MARK: - Helpers

    private func step(by delta: Double) {
        let next = AudioPlayerManager.normalizedPlaybackRate(player.playbackRate + delta)
        guard abs(next - player.playbackRate) >= 0.001 else { return }
        selectionHaptic.selectionChanged()
        player.setPlaybackRate(next)
    }

    private var remainingCaption: String {
        let rawRemaining = player.currentBookRemainingDuration
        guard rawRemaining > 0 else {
            return abs(player.playbackRate - 1.0) < 0.005 ? "Normal speed" : "Custom speed"
        }
        let adjusted = TimeFormatter.speedAdjustedSeconds(rawRemaining, rate: player.playbackRate)
        let summary = TimeFormatter.durationSummary(seconds: adjusted)
        if abs(player.playbackRate - 1.0) < 0.005 {
            return "\(summary) left in book · normal speed"
        }
        return "\(summary) left in book at \(PlayerQuickActionDisplay.playbackRateSymbolTitle(for: player.playbackRate))"
    }
}

/// Custom stepped slider matching the player scrubber and onboarding resume slider.
/// Exposes one adjustable accessibility element instead of a UIKit `UISlider`.
private struct SpeedSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let onChange: (Double) -> Void
    let onCommit: (Double) -> Void

    @GestureState private var isDragging = false
    @State private var dragStartValue: Double?
    @State private var latestDragValue: Double?
    @State private var coordinateSpaceID = UUID()

    private let trackHeight: CGFloat = 6
    private let thumbSize: CGFloat = 24
    private let hitTargetSize: CGFloat = 44
    private let accessibilityStep: Double = 0.25

    var body: some View {
        GeometryReader { geo in
            let inset = thumbSize / 2
            let span = max(geo.size.width - thumbSize, 1)
            let rangeSpan = max(range.upperBound - range.lowerBound, step)
            let progress = min(max((value - range.lowerBound) / rangeSpan, 0), 1)
            let thumbX = inset + CGFloat(progress) * span

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(Color.amber)
                    .frame(width: max(thumbX, trackHeight), height: trackHeight)

                Color.clear
                    .frame(width: hitTargetSize, height: hitTargetSize)
                    .contentShape(Rectangle())
                    .overlay(
                        Circle()
                            .fill(Color.white)
                            .overlay(
                                Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                            )
                            .frame(width: thumbSize, height: thumbSize)
                            .shadow(color: .black.opacity(0.2), radius: 3, y: 1.5)
                    )
                    .position(x: thumbX, y: geo.size.height / 2)
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 0, coordinateSpace: .named(coordinateSpaceID))
                            .updating($isDragging) { _, state, _ in
                                state = true
                            }
                            .onChanged { drag in
                                let start = dragStartValue ?? value
                                if dragStartValue == nil {
                                    dragStartValue = start
                                }
                                let delta = Double(drag.translation.width / span) * rangeSpan
                                let next = snappedValue(start + delta)
                                latestDragValue = next
                                onChange(next)
                            }
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: coordinateSpaceID)
        }
        .frame(height: hitTargetSize)
        .onChange(of: isDragging) { wasDragging, nowDragging in
            if wasDragging && !nowDragging {
                commitDragIfNeeded()
            }
        }
        .onDisappear {
            commitDragIfNeeded()
        }
        .accessibilityElement()
        .accessibilityAdjustableAction { direction in
            let delta: Double
            switch direction {
            case .increment:
                delta = accessibilityStep
            case .decrement:
                delta = -accessibilityStep
            @unknown default:
                return
            }
            let next = snappedValue(value + delta)
            guard abs(next - value) >= 0.001 else { return }
            onCommit(next)
        }
    }

    private func commitDragIfNeeded() {
        guard let start = dragStartValue else { return }
        let committed = latestDragValue ?? start
        dragStartValue = nil
        latestDragValue = nil
        onCommit(committed)
    }

    private func snappedValue(_ raw: Double) -> Double {
        let snapped = (raw / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }
}
