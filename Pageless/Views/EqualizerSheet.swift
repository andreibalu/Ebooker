//
//  EqualizerSheet.swift
//  Pageless
//

import SwiftUI

struct EqualizerSheet: View {
    @EnvironmentObject private var equalizer: AudioEqualizerService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    enableCard
                    amplifierCard
                    presetsCard
                    bandsCard
                    resetButton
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
                Text("Adjust tone and boost quiet books")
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
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Volume Boost")
                        .font(.subheadline.weight(.semibold))
                    Text("Override the max volume for quiet books")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("+\(Int(equalizer.preampDB)) dB")
                    .font(.title3.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.primary)
            }

            EqualizerHorizontalSlider(
                value: equalizer.preampDB,
                range: EqualizerConfiguration.preampRange,
                step: 1,
                // Volume Boost stays adjustable with the EQ off; the tap applies it once EQ is on.
                onChange: { equalizer.setPreamp($0) }
            )
            .accessibilityLabel("Volume Boost")
            .accessibilityValue("+\(Int(equalizer.preampDB)) dB")

            if equalizer.preampDB > 9 {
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
        .animation(.easeInOut(duration: 0.2), value: equalizer.preampDB > 9)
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
    }

    private func bandSlider(for band: EqualizerBand) -> some View {
        let index = band.rawValue
        let gain = index < equalizer.bandGainsDB.count ? equalizer.bandGainsDB[index] : 0

        return VStack(spacing: 6) {
            Text(gainLabel(gain))
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .frame(minWidth: 32)
                .accessibilityHidden(true)

            EqualizerVerticalSlider(
                value: gain,
                range: EqualizerConfiguration.bandRange,
                step: 1,
                onChange: {
                    guard equalizer.isEnabled else { return }
                    equalizer.setBandGain(band, dB: $0)
                }
            )
            .frame(width: 44, height: 180)
            .accessibilityLabel("\(band.shortLabel) Hz band")
            .accessibilityValue("\(gainLabel(gain)) dB")

            Text(band.shortLabel)
                .font(.caption2.monospacedDigit().weight(.medium))
                .foregroundStyle(.primary)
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
    }
}

/// Custom horizontal stepped slider exposing one adjustable accessibility element.
private struct EqualizerHorizontalSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    let step: Double
    let onChange: (Double) -> Void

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
                dragStartValue = nil
            }
        }
        .onDisappear {
            dragStartValue = nil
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
                onChange(next)
            }
        }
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
    let onChange: (Double) -> Void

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
                dragStartValue = nil
            }
        }
        .onDisappear {
            dragStartValue = nil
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
                onChange(next)
            }
        }
    }

    private func snappedValue(_ raw: Double) -> Double {
        let snapped = (raw / step).rounded() * step
        return min(max(snapped, range.lowerBound), range.upperBound)
    }
}
