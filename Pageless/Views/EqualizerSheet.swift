//
//  EqualizerSheet.swift
//  Pageless
//

import SwiftData
import SwiftUI

struct EqualizerSheet: View {
    @EnvironmentObject private var equalizer: AudioEqualizerService
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var audiobooks: [Audiobook]
    /// Read only so the view redraws when the default changes; `AudioDefaults` decodes it.
    @AppStorage(PlaybackSettingKey.defaultEqualizerConfigurationJSON.rawValue)
    private var storedDefaultJSON = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    amplifierCard
                    clarityCard
                    enableCard
                    presetsCard
                    bandsCard
                    resetButton
                    if player.currentAudiobook != nil {
                        defaultsActions
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .scrollContentBackground(.hidden)
            .background(Color.cream.ignoresSafeArea())
            .navigationTitle("Equalizer")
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
    }

    // MARK: - Enable

    private var enableCard: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Equalizer")
                    .font(.subheadline.weight(.semibold))
                Text("Shape the tone with presets and bands")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("Equalizer", isOn: Binding(
                get: { equalizer.isEnabled },
                set: { equalizer.setEnabled($0) }
            ))
            .accessibilityIdentifier("equalizer.enabled")
            .labelsHidden()
            .tint(Color.primary.opacity(0.7))
        }
        .padding(16)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
    }

    // MARK: - Amplifier

    private var amplifierCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The caption spans the card so large text doesn't squeeze it beside the readout.
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Volume Boost")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    Text("+\(Int(equalizer.preampDB)) dB")
                        .font(.title3.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                        .fixedSize()
                }
                Text("Override the max volume for quiet books")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            EqualizerHorizontalSlider(
                value: equalizer.preampDB,
                range: EqualizerConfiguration.preampRange,
                step: 1,
                // Volume Boost works with the EQ off: the tap runs whenever any stage is active.
                onChange: { equalizer.setPreamp($0, persist: false) },
                onAccessibilityChange: { equalizer.setPreamp($0) },
                onCommit: { equalizer.persist() }
            )
            .accessibilityLabel("Volume Boost")
            .accessibilityValue("+\(Int(equalizer.preampDB)) dB")
            .accessibilityIdentifier("equalizer.boost")

            if showsDistortionWarning {
                Label("High boost may distort very quiet passages.", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .transition(.opacity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
        .animation(.easeInOut(duration: 0.2), value: showsDistortionWarning)
    }

    /// Gain after the bands: the Boost the tap applies plus the leveler's makeup when it is on.
    private var effectivePostGainDB: Double {
        let config = equalizer.currentConfiguration()
        return config.effectiveBoostDB + (config.loudnessLeveling ? EqualizerConfiguration.levelerMakeupDB : 0)
    }

    private var showsDistortionWarning: Bool { effectivePostGainDB > 9 }

    // MARK: - Clarity

    private var clarityCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Clarity")
                .font(.subheadline.weight(.semibold))
                .padding(.bottom, 6)

            clarityRow(
                title: "Mono Audio",
                caption: "Play both channels in each ear, for one AirPod or a lopsided recording",
                identifier: "equalizer.mono",
                isOn: Binding(
                    get: { equalizer.monoDownmix },
                    set: { equalizer.setMonoDownmix($0) }
                )
            )

            Divider()
                .padding(.vertical, 4)

            clarityRow(
                title: "Loudness Leveling",
                caption: "Lift quiet voices and soften loud ones",
                identifier: "equalizer.leveling",
                isOn: Binding(
                    get: { equalizer.loudnessLeveling },
                    set: { equalizer.setLoudnessLeveling($0) }
                )
            )
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
    }

    private func clarityRow(title: String, caption: String, identifier: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            Toggle(title, isOn: isOn)
                .accessibilityIdentifier(identifier)
                .labelsHidden()
                .tint(Color.primary.opacity(0.7))
        }
        .padding(.vertical, 6)
    }

    // MARK: - Presets

    private var presetsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Preset")
                .font(.subheadline.weight(.semibold))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(EqualizerPreset.allCases) { preset in
                        Button {
                            equalizer.applyPreset(preset)
                        } label: {
                            Text(preset.title)
                                .font(.subheadline.weight(.medium))
                                .lineLimit(1)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .background(
                                    preset == equalizer.preset
                                        ? Color.primary.opacity(0.1)
                                        : Color.cardWhite,
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                                )
                                .foregroundStyle(.primary)
                                .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("equalizer.preset.\(preset.rawValue)")
                        .accessibilityAddTraits(preset == equalizer.preset ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
        .opacity(equalizer.isEnabled ? 1.0 : 0.4)
        .disabled(!equalizer.isEnabled)
    }

    // MARK: - Bands

    private var bandsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Manual EQ")
                .font(.subheadline.weight(.semibold))

            HStack(alignment: .center, spacing: 6) {
                ForEach(EqualizerBand.allCases) { band in
                    bandSlider(for: band)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
        .opacity(equalizer.isEnabled ? 1.0 : 0.4)
        .disabled(!equalizer.isEnabled)
        // Five fixed-width columns: past this size the frequency labels break mid-number.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func bandSlider(for band: EqualizerBand) -> some View {
        let index = band.rawValue
        let gain = index < equalizer.bandGainsDB.count ? equalizer.bandGainsDB[index] : 0

        return VStack(spacing: 6) {
            Text(gainLabel(gain))
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 32)
                .accessibilityHidden(true)

            EqualizerVerticalSlider(
                value: gain,
                range: EqualizerConfiguration.bandRange,
                step: 1,
                onChange: {
                    guard equalizer.isEnabled else { return }
                    equalizer.setBandGain(band, dB: $0, persist: false)
                },
                onAccessibilityChange: {
                    guard equalizer.isEnabled else { return }
                    equalizer.setBandGain(band, dB: $0)
                },
                onCommit: { equalizer.persist() }
            )
            .frame(width: 44, height: 180)
            .accessibilityLabel("\(band.shortLabel) Hz band")
            .accessibilityValue("\(gainLabel(gain)) dB")

            Text(band.shortLabel)
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(minWidth: 32)
                .accessibilityHidden(true)

            Text("Hz")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity)
    }

    private func gainLabel(_ value: Double) -> String {
        let rounded = Int(value.rounded())
        if rounded > 0 { return "+\(rounded)" }
        return "\(rounded)"
    }

    // MARK: - Reset

    private var resetButton: some View {
        Button {
            equalizer.reset()
        } label: {
            Text("Reset to Flat")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("equalizer.reset")
    }

    // MARK: - Defaults

    private var defaultsActions: some View {
        let config = equalizer.currentConfiguration()
        _ = storedDefaultJSON  // redraw when the default changes
        return AudioDefaultsActions(
            identifierPrefix: "equalizer",
            // Field by field: JSONEncoder doesn't promise a stable key order, and a key that changes
            // on a redraw would clear the Apply result as soon as the alert closes.
            valueKey: "\(config.isEnabled)|\(config.preset.rawValue)|\(config.preampDB)|\(config.bandGainsDB)|\(config.monoDownmix)|\(config.loudnessLeveling)",
            isDefault: AudioDefaults.equalizerConfiguration == config,
            applyTitle: "Apply to All Books?",
            applyMessage: "Every book in your library (\(AudioDefaultsActions.bookCountText(activeBookCount))) gets this equalizer, Volume Boost and Clarity. New books start with them too.",
            setAsDefault: { equalizer.setAsDefault() },
            applyToAll: { try equalizer.applyToAllBooks(modelContext: modelContext) }
        )
    }

    private var activeBookCount: Int {
        audiobooks.filter(\.isInActiveLibrary).count
    }
}

/// "Set as Default" and "Apply to All Books" for the speed and equalizer sheets.
/// Set as Default confirms inline (the row turns into "Default for New Books" while the
/// value matches the default); Apply to All asks first in an alert.
struct AudioDefaultsActions: View {
    let identifierPrefix: String
    /// Identifies the value the actions apply; a change clears a stale Apply result caption.
    let valueKey: String
    let isDefault: Bool
    let applyTitle: String
    let applyMessage: String
    let setAsDefault: () -> Void
    let applyToAll: () throws -> Int

    @State private var showApplyConfirmation = false
    @State private var applyResult: String?
    @ScaledMetric(relativeTo: .body) private var iconWidth: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                setAsDefault()
            } label: {
                row(
                    systemImage: isDefault ? "checkmark.circle.fill" : "star",
                    title: isDefault ? "Default for New Books" : "Set as Default",
                    caption: isDefault ? nil : "New books start with this"
                )
            }
            .buttonStyle(.plain)
            .disabled(isDefault)
            .accessibilityIdentifier("\(identifierPrefix).setDefault")
            .accessibilityValue(isDefault ? "Default" : "")

            Divider()
                .padding(.leading, iconWidth + 24)

            Button {
                applyResult = nil
                showApplyConfirmation = true
            } label: {
                row(
                    systemImage: "square.stack.3d.up",
                    title: "Apply to All Books",
                    caption: applyResult ?? "Change every book in your library"
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("\(identifierPrefix).applyAll")
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
        // Two full-width rows read fine up to here; past it the labels outgrow the sheet.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .onChange(of: valueKey) { applyResult = nil }
        .alert(applyTitle, isPresented: $showApplyConfirmation) {
            Button("Cancel", role: .cancel) {}
            Button("Apply") { apply() }
                .accessibilityIdentifier("\(identifierPrefix).applyAll.confirm")
        } message: {
            Text(applyMessage)
        }
    }

    private func row(systemImage: String, title: String, caption: String?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(.primary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                if let caption {
                    Text(caption)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func apply() {
        do {
            let changed = try applyToAll()
            applyResult = changed == 0
                ? "Every book already matches"
                : "Updated \(Self.bookCountText(changed))"
        } catch {
            applyResult = "Couldn't apply. Try again."
        }
    }

    static func bookCountText(_ count: Int) -> String {
        count == 1 ? "1 book" : "\(count) books"
    }
}

/// Custom horizontal stepped slider exposing one adjustable accessibility element.
private struct EqualizerHorizontalSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// Each drag tick: live audio only.
    let onChange: (Double) -> Void
    /// A VoiceOver step: applied and saved at once.
    let onAccessibilityChange: (Double) -> Void
    /// Drag ended, was cancelled or the slider disappeared mid-drag: save once.
    let onCommit: () -> Void

    @GestureState private var isDragging = false
    @State private var dragStartValue: Double?
    @State private var coordinateSpaceID = UUID()

    private let trackHeight: CGFloat = 6
    private let thumbSize: CGFloat = 24
    private let hitTargetSize: CGFloat = 44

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
                    .fill(Color.primary.opacity(0.7))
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
                                let clamped = snappedValue(start + delta)
                                if clamped != value {
                                    onChange(clamped)
                                }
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
            let next: Double
            switch direction {
            case .increment:
                next = snappedValue(value + step)
            case .decrement:
                next = snappedValue(value - step)
            @unknown default:
                return
            }
            if next != value {
                onAccessibilityChange(next)
            }
        }
    }

    private func commitDragIfNeeded() {
        guard dragStartValue != nil else { return }
        dragStartValue = nil
        onCommit()
    }

    private func snappedValue(_ raw: Double) -> Double {
        let snapped = (raw / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }
}

/// Custom vertical stepped slider for EQ bands, replacing rotated `UISlider`.
private struct EqualizerVerticalSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    /// Each drag tick: live audio only.
    let onChange: (Double) -> Void
    /// A VoiceOver step: applied and saved at once.
    let onAccessibilityChange: (Double) -> Void
    /// Drag ended, was cancelled or the slider disappeared mid-drag: save once.
    let onCommit: () -> Void

    @GestureState private var isDragging = false
    @State private var dragStartValue: Double?
    @State private var coordinateSpaceID = UUID()

    private let trackWidth: CGFloat = 6
    private let thumbSize: CGFloat = 22
    private let hitTargetSize: CGFloat = 44

    var body: some View {
        GeometryReader { geo in
            let inset = thumbSize / 2
            let span = max(geo.size.height - thumbSize, 1)
            let rangeSpan = max(range.upperBound - range.lowerBound, step)
            let progress = min(max((value - range.lowerBound) / rangeSpan, 0), 1)
            // Higher gain sits at the top of the track.
            let thumbY = geo.size.height - inset - CGFloat(progress) * span
            let fillHeight = max(geo.size.height - thumbY, trackWidth)

            ZStack(alignment: .bottom) {
                Capsule()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: trackWidth)

                Capsule()
                    .fill(Color.primary.opacity(0.7))
                    .frame(width: trackWidth, height: fillHeight)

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
                    .position(x: geo.size.width / 2, y: thumbY)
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
                                // Dragging up (negative height) increases gain.
                                let delta = Double(-drag.translation.height / span) * rangeSpan
                                let clamped = snappedValue(start + delta)
                                if clamped != value {
                                    onChange(clamped)
                                }
                            }
                    )
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .coordinateSpace(name: coordinateSpaceID)
        }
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
            let next: Double
            switch direction {
            case .increment:
                next = snappedValue(value + step)
            case .decrement:
                next = snappedValue(value - step)
            @unknown default:
                return
            }
            if next != value {
                onAccessibilityChange(next)
            }
        }
    }

    private func commitDragIfNeeded() {
        guard dragStartValue != nil else { return }
        dragStartValue = nil
        onCommit()
    }

    private func snappedValue(_ raw: Double) -> Double {
        let snapped = (raw / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }
}
