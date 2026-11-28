//
//  SleepTimerSheet.swift
//  Pageless
//

import SwiftUI
import UIKit

struct SleepTimerSheet: View {
    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(SleepTimerSettingsKey.lastSeconds.rawValue)
    private var lastSleepTimerSeconds: Double = 0

    @AppStorage(SleepTimerSettingsKey.rewindSeconds.rawValue)
    private var rewindSeconds: Double = SleepTimerRewindOption.thirty.rawValue

    @AppStorage(SleepTimerSettingsKey.shakeToExtend.rawValue)
    private var shakeToExtend: Bool = false

    @State private var selectionHaptic = UISelectionFeedbackGenerator()
    @State private var isCustomExpanded = false
    @State private var customMinutes: Int = 20

    private let minutePresets: [SleepTimerOption] = [
        .fiveMinutes,
        .fifteenMinutes,
        .thirtyMinutes,
        .sixtyMinutes
    ]

    private let presetColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)

    private var isMinuteTimerActive: Bool {
        !player.sleepAtChapterEnd && player.sleepTimerEndsAt != nil
    }

    private var isTimerActive: Bool {
        player.sleepAtChapterEnd || player.sleepTimerEndsAt != nil
    }

    private var selectedRewindOption: SleepTimerRewindOption {
        SleepTimerRewindOption(rawValue: rewindSeconds) ?? .thirty
    }

    private var lastUsedTitle: String? {
        PlayerQuickActionDisplay.lastUsedSleepTimerTitle(seconds: lastSleepTimerSeconds)
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            ScrollView {
                VStack(spacing: 16) {
                    if isTimerActive {
                        activeTimerCard
                    }

                    if let lastUsedTitle {
                        lastUsedChip(title: lastUsedTitle)
                    }

                    presetsSection
                    customDurationCard
                    optionsSection
                }
                .padding(.horizontal, 20)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .scrollContentBackground(.hidden)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color.cream.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onAppear {
            selectionHaptic.prepare()
            if lastSleepTimerSeconds > 0, lastSleepTimerSeconds.isFinite {
                let savedMinutes = Int((lastSleepTimerSeconds / 60).rounded())
                customMinutes = SleepTimerDurationScale.clamped(savedMinutes)
            }
        }
        .onChange(of: shakeToExtend) { _, _ in
            player.sleepTimerShakeSettingChanged()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Text("Sleep Timer")
                .font(.title3.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.cream)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(Color(uiColor: .label), in: Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityIdentifier("sleep.done")
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 12)
    }

    // MARK: - Active Timer

    private var activeTimerCard: some View {
        VStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                VStack(spacing: 4) {
                    HStack(spacing: 6) {
                        Image(systemName: "moon.zzz.fill")
                            .font(.caption.weight(.semibold))
                            .accessibilityHidden(true)
                        Text(player.sleepAtChapterEnd ? "END OF CHAPTER" : "SLEEPING IN")
                            .font(.caption2.weight(.semibold))
                            .tracking(1.2)
                    }
                    .foregroundStyle(Color.amber)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)

                    Text(activeCountdownText(now: timeline.date))
                        .font(.system(size: 36, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .accessibilityIdentifier("player.sleep.remaining")
                }
            }

            if isMinuteTimerActive {
                HStack(spacing: 10) {
                    extendButton(
                        title: "+5 min",
                        deltaSeconds: 5 * 60,
                        identifier: "player.sleep.extend5"
                    )
                    extendButton(
                        title: "+15 min",
                        deltaSeconds: 15 * 60,
                        identifier: "player.sleep.extend15"
                    )
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }

            Button {
                selectionHaptic.selectionChanged()
                withAnimation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion)) {
                    player.setSleepTimer(seconds: nil)
                }
            } label: {
                Text("Cancel")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(TactileScaleButtonStyle())
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .accessibilityIdentifier("player.sleep.off")
        }
        .padding(18)
        .frame(maxWidth: .infinity)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.amber.opacity(0.32), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
    }

    private func activeCountdownText(now: Date) -> String {
        if player.sleepAtChapterEnd {
            return TimeFormatter.clockString(seconds: player.chapterSleepRemaining)
        }
        return PlayerQuickActionDisplay.sleepTimerTitle(endsAt: player.sleepTimerEndsAt, now: now)
    }

    private func extendButton(title: String, deltaSeconds: Double, identifier: String) -> some View {
        Button {
            selectionHaptic.selectionChanged()
            player.extendSleepTimer(by: deltaSeconds)
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundStyle(Color.amber)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(Color.amber.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.amber.opacity(0.28), lineWidth: 1)
                )
        }
        .buttonStyle(TactileScaleButtonStyle())
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Last Used

    private func lastUsedChip(title: String) -> some View {
        Button {
            selectionHaptic.selectionChanged()
            player.setSleepTimer(seconds: lastSleepTimerSeconds)
            dismiss()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.amber)
                    .accessibilityHidden(true)

                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                Image(systemName: "play.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Color.amber)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.amber.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.amber.opacity(0.28), lineWidth: 1)
            )
        }
        .buttonStyle(TactileScaleButtonStyle())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityLabel(title)
        .accessibilityIdentifier("player.sleep.lastUsed")
    }

    // MARK: - Presets

    private var presetsSection: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: presetColumns, spacing: 10) {
                ForEach(minutePresets) { option in
                    presetButton(for: option)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)

            presetButton(for: .endOfChapter, isFullWidth: true)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
    }

    private func presetButton(for option: SleepTimerOption, isFullWidth: Bool = false) -> some View {
        let isSelected = option == .endOfChapter && player.sleepAtChapterEnd
        let identifier = option == .endOfChapter
            ? "player.sleep.endOfChapter"
            : "player.sleep.\(Int(option.rawValue))"

        return Button {
            selectionHaptic.selectionChanged()
            player.setSleepTimer(seconds: option.rawValue)
            dismiss()
        } label: {
            HStack(spacing: 8) {
                if isFullWidth {
                    Image(systemName: "book.pages")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isSelected ? Color.amber : .secondary)
                        .accessibilityHidden(true)
                }

                Text(option.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(isSelected ? Color.amber : .primary)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
            .background(
                isSelected ? Color.amber.opacity(0.14) : Color.cardWhite,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.amber.opacity(0.35) : Color.primary.opacity(0.08),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
        }
        .buttonStyle(TactileScaleButtonStyle())
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Custom Duration

    private var customDurationCard: some View {
        VStack(spacing: 0) {
            Button {
                selectionHaptic.selectionChanged()
                withAnimation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion)) {
                    isCustomExpanded.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "timer")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(isCustomExpanded ? Color.amber : .secondary)
                        .accessibilityHidden(true)

                    Text("Custom…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    Text("\(customMinutes) min")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Image(systemName: isCustomExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .accessibilityIdentifier("player.sleep.custom")

            if isCustomExpanded {
                SettingsHairline()
                    .padding(.horizontal, 16)

                VStack(spacing: 14) {
                    HStack(spacing: 16) {
                        stepButton(
                            systemImage: "minus",
                            label: "Decrease duration",
                            identifier: "player.sleep.custom.decrement",
                            disabled: customMinutes <= SleepTimerDurationScale.minuteRange.lowerBound
                        ) {
                            let next = SleepTimerDurationScale.steppedDown(customMinutes)
                            if next != customMinutes {
                                selectionHaptic.selectionChanged()
                                customMinutes = next
                            }
                        }

                        VStack(spacing: 2) {
                            Text("\(customMinutes) min")
                                .font(.system(size: 28, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                                .accessibilityIdentifier("player.sleep.custom.readout")

                            Text("1–180 min")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: customMinutes)

                        stepButton(
                            systemImage: "plus",
                            label: "Increase duration",
                            identifier: "player.sleep.custom.increment",
                            disabled: customMinutes >= SleepTimerDurationScale.minuteRange.upperBound
                        ) {
                            let next = SleepTimerDurationScale.steppedUp(customMinutes)
                            if next != customMinutes {
                                selectionHaptic.selectionChanged()
                                customMinutes = next
                            }
                        }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)

                    Button {
                        selectionHaptic.selectionChanged()
                        player.setSleepTimer(seconds: Double(customMinutes * 60))
                        dismiss()
                    } label: {
                        Text("Start")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.amber, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityIdentifier("player.sleep.custom.start")
                }
                .padding(16)
            }
        }
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(
                    isCustomExpanded ? Color.amber.opacity(0.28) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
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
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary)
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(TactileScaleButtonStyle(pressedScale: 0.94))
        .disabled(disabled)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - Options

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("OPTIONS")
                .font(.system(size: 11, weight: .semibold))
                .tracking(1.4)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)

            VStack(spacing: 0) {
                rewindRow
                SettingsHairline()
                    .padding(.horizontal, 16)
                shakeRow
            }
            .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.04), radius: 4, y: 2)
        }
    }

    private var rewindRow: some View {
        Menu {
            ForEach(SleepTimerRewindOption.allCases) { option in
                Button {
                    selectionHaptic.selectionChanged()
                    rewindSeconds = option.rawValue
                } label: {
                    if selectedRewindOption == option {
                        Label(option.title, systemImage: "checkmark")
                    } else {
                        Text(option.title)
                    }
                }
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    rewindTitleLabel
                    Spacer(minLength: 8)
                    rewindValueLabel
                }

                VStack(alignment: .leading, spacing: 6) {
                    rewindTitleLabel
                    rewindValueLabel
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("player.sleep.rewind")
    }

    private var rewindTitleLabel: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Rewind on expiry")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text("Step back gently when a minute timer stops")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var rewindValueLabel: some View {
        HStack(spacing: 4) {
            Text(selectedRewindOption.title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.amber)
                .lineLimit(1)
            Image(systemName: "chevron.up.chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color.amber.opacity(0.8))
                .accessibilityHidden(true)
        }
        .fixedSize()
    }

    private var shakeRow: some View {
        Toggle(isOn: $shakeToExtend) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Shake to extend")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text("Shake to add 10 minutes. Works while the timer runs; after it stops, keep Unpaged on screen.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .tint(Color.amber)
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .accessibilityIdentifier("player.sleep.shake")
    }
}
