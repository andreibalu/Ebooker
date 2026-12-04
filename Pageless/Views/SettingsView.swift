//
//  SettingsView.swift
//  Pageless
//

import SwiftData
import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(OnboardingManager.self) private var onboarding
    @EnvironmentObject private var plusEntitlement: PlusEntitlementStore
    @EnvironmentObject private var coffeeTip: CoffeeTipStore
    /// Called by Audiobookshelf → "Open in Shelves"; the presenter dismisses Settings and switches
    /// the Shelves tab to the server.
    var onOpenAudiobookshelf: () -> Void = {}
    @State private var absAccount = ABSAccount.shared

    init(onOpenAudiobookshelf: @escaping () -> Void = {}) {
        self.onOpenAudiobookshelf = onOpenAudiobookshelf
    }
    @Query private var existingAudiobooks: [Audiobook]

    @State private var navigationPath: [SettingsDestination] = []
    @State private var selectedDetent: PresentationDetent = .medium
    @State private var showResetConfirmation = false
    @State private var expandedPicker: PlaybackPicker?

    @AppStorage("resumeBacktrackSeconds") private var resumeBacktrackSeconds = ResumeBacktrackOption.oneMinute.rawValue
    @AppStorage("skipBackSeconds") private var skipBackSeconds = SkipIntervalOption.thirty.rawValue
    @AppStorage("skipForwardSeconds") private var skipForwardSeconds = SkipIntervalOption.thirty.rawValue
    @AppStorage("momentBacktrackSeconds") private var momentBacktrackSeconds = MomentBacktrackOption.exact.rawValue
    @AppStorage("startOnFreeBooks") private var startOnFreeBooks = false
    @AppStorage(PlaybackSettingKey.welcomeBackCards.rawValue) private var welcomeBackCards = true
    @AppStorage(PlaybackSettingKey.defaultPlaybackRate.rawValue) private var defaultPlaybackRate = 1.0
    /// Read only so the Reset row redraws when the EQ default changes; `AudioDefaults` decodes it.
    @AppStorage(PlaybackSettingKey.defaultEqualizerConfigurationJSON.rawValue)
    private var defaultEqualizerJSON = ""
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system
    @AppStorage(IcloudSyncGate.preferenceKey) private var iCloudSyncEnabled = false

    /// Identifies which inline playback picker (if any) is currently expanded, so only one
    /// option tray is open at a time.
    private enum PlaybackPicker { case resume, moment, skipBack, skipForward, defaultSpeed }

    private var hideAIEntirely: Bool {
        AppleIntelligenceCapability.availabilityState == .unsupportedDevice
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            rootScreen
                .navigationDestination(for: SettingsDestination.self) { destination in
                    switch destination {
                    case .ai:
                        AISettingsView(
                            onDismissSheet: { dismiss() },
                            onShowPlusCard: showPlusCard
                        )
                    case .icloud:
                        ICloudSettingsView(onDismissSheet: { dismiss() })
                    case .plus:
                        PlusHubScreen(
                            backLabel: "Settings",
                            onDismissSheet: { dismiss() },
                            onAISettings: { navigationPath.append(.ai) }
                        )
                    case .cloudLibrary:
                        CloudLibraryView()
                    case .coffee:
                        BuyMeACoffeeView(onDismissSheet: { dismiss() })
                    case .audiobookshelf:
                        ABSServerSettingsView(
                            onDismissSheet: { dismiss() },
                            onOpenInShelves: onOpenAudiobookshelf,
                            account: absAccount
                        )
                    case .readingActivity:
                        ReadingStatsScreen(backLabel: "Settings")
                    case .downloadedAudio:
                        SettingsDownloadedAudioView(onDismissSheet: { dismiss() })
                    case .otherFiles:
                        SettingsOtherFilesView(onDismissSheet: { dismiss() })
                    }
                }
        }
        .presentationDetents([.medium, .large], selection: $selectedDetent)
        .onChange(of: navigationPath) { _, newPath in
            // Long lists get the whole screen.
            if newPath.contains(.readingActivity) || newPath.contains(.downloadedAudio)
                || newPath.contains(.otherFiles) {
                selectedDetent = .large
            }
        }
    }

    // MARK: - Root screen

    private var rootScreen: some View {
        VStack(spacing: 0) {
            SettingsSheetHeader(onDone: { dismiss() })
                .padding(.top, 6)

            ScrollView {
                LazyVStack(spacing: 22) {
                    readingActivitySection
                    sourcesSection
                    playbackSection
                    appSection
                    iCloudSection
                    plusSection
                    systemSection
                    supportSection
                    aboutSection
                    #if DEBUG
                    developerSection
                    #endif
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
            }
        }
        .background(Color.cream.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await plusEntitlement.refreshEntitlements()
            await plusEntitlement.loadProduct()
            await coffeeTip.loadProduct()
        }
        .plusPurchaseErrorAlert(store: plusEntitlement)
    }

    /// "View Unpaged Plus" from the AI page: show the Plus hub inside Settings.
    private func showPlusCard() {
        navigationPath = [.plus]
    }

    // MARK: - Reading Activity

    private var readingActivitySection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "Activity", title: "Your listening.")

            SettingsCard {
                navigationRow(
                    title: "Reading Activity",
                    caption: "Streaks, daily goal and listening history",
                    symbol: "chart.bar.xaxis",
                    destination: .readingActivity,
                    identifier: "settings.readingActivity"
                )
            }
        }
    }

    // MARK: - Unpaged Plus

    /// A plain entry into the Plus hub (the main entry point is the library header's Plus button)
    /// plus the Plus features' own settings pages.
    private var plusSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "Plus", title: "Membership & features.")

            SettingsCard {
                VStack(spacing: 0) {
                    navigationRow(
                        title: "Unpaged Plus",
                        caption: plusEntitlement.isPlus ? "Active" : "Plans, status and restore",
                        symbol: "sparkles",
                        destination: .plus,
                        identifier: "settings.plus"
                    )
                    if !hideAIEntirely {
                        SettingsHairline().padding(.leading, 50)
                        navigationRow(
                            title: "Apple Intelligence",
                            caption: "Choose which local AI features to use",
                            symbol: "wand.and.sparkles",
                            destination: .ai,
                            identifier: "settings.ai"
                        )
                    }
                }
            }
        }
    }

    // MARK: - iCloud

    /// Free for everyone, so it sits apart from the Plus section.
    private var iCloudSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "iCloud", title: "Sync & backup.")

            SettingsCard {
                VStack(spacing: 0) {
                    navigationRow(
                        title: "iCloud Sync",
                        caption: iCloudSyncCaption,
                        symbol: "icloud",
                        destination: .icloud,
                        identifier: "settings.icloud"
                    )
                    if IcloudSyncGate.isEnabled() {
                        SettingsHairline().padding(.leading, 50)
                        navigationRow(
                            title: "iCloud Library",
                            caption: "Everything backed up to iCloud",
                            symbol: "books.vertical",
                            destination: .cloudLibrary,
                            identifier: "settings.cloudLibrary"
                        )
                    }
                }
            }
        }
    }

    private var iCloudSyncCaption: String {
        let active = IcloudSyncGate.isEnabled()
        // Signed out, a preference left on (an upgraded subscriber's) can't start on reopen.
        if !active && !IcloudSyncGate.hasUbiquityIdentity() {
            return iCloudSyncEnabled ? "Off · sign in to iCloud to sync" : "Off · free with your iCloud account"
        }
        if iCloudSyncEnabled != active {
            return iCloudSyncEnabled ? "Turns on after you reopen Unpaged" : "Turns off after you reopen Unpaged"
        }
        return active ? "On · free with your iCloud account" : "Off · free with your iCloud account"
    }

    private func navigationRow(
        title: String,
        caption: String,
        symbol: String,
        destination: SettingsDestination,
        identifier: String
    ) -> some View {
        NavigationLink(value: destination) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.amber)
                    .frame(width: 24)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                SettingsRowLabel(title: title, caption: caption)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(SettingsDesign.tertiaryLabel)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    private var supportSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "Support", title: "Support Unpaged.")

            NavigationLink(value: SettingsDestination.coffee) {
                SettingsCard {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(Color.amber.opacity(0.16))
                            Image(systemName: "cup.and.saucer.fill")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(Color.amber)
                        }
                        .frame(width: 44, height: 44)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Buy me a coffee")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text("Optional one-time support. No features attached.")
                                .font(.caption2)
                                .foregroundStyle(SettingsDesign.secondaryLabel)
                                .lineSpacing(1)
                        }

                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(SettingsDesign.tertiaryLabel)
                    }
                    .padding(16)
                }
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Sources

    private var sourcesSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "Sources", title: "Your own shelf.")

            NavigationLink(value: SettingsDestination.audiobookshelf) {
                SettingsCard {
                    HStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(SettingsDesign.chipFill)
                            Image(systemName: "books.vertical")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                        .frame(width: 44, height: 44)
                        .dynamicTypeSize(...DynamicTypeSize.xLarge)
                        .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 3) {
                            Text("Audiobookshelf Server")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(absStatusText)
                                .font(.footnote)
                                .foregroundStyle(SettingsDesign.secondaryLabel)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .accessibilityIdentifier("settings.audiobookshelf.status")
                        }

                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(SettingsDesign.tertiaryLabel)
                            .accessibilityHidden(true)
                    }
                    .padding(16)
                }
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("settings.audiobookshelf")
        }
    }

    private var absStatusText: String {
        guard let summary = absAccount.summary else { return "Not connected" }
        if let username = summary.username, !username.isEmpty {
            return "\(username) · \(summary.host)"
        }
        return summary.host
    }

    // MARK: - Playback section

    private var playbackSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "Playback", title: "Listening preferences.")

            SettingsCard {
                VStack(spacing: 0) {
                    HomeTabRow(startOnFreeBooks: $startOnFreeBooks)

                    SettingsHairline()

                    SettingsInlinePicker(
                        title: "On Resume",
                        caption: "Rewind after a break; longer breaks rewind more",
                        selection: $resumeBacktrackSeconds,
                        options: Array(ResumeBacktrackOption.allCases),
                        rowTitle: \.title,
                        isExpanded: expandedPicker == .resume,
                        onToggle: { togglePicker(.resume) },
                        isLast: false
                    )
                    SettingsInlinePicker(
                        title: "Save Moment Offset",
                        caption: "How far back the timestamp is set when you save a moment",
                        selection: $momentBacktrackSeconds,
                        options: Array(MomentBacktrackOption.allCases),
                        rowTitle: \.title,
                        isExpanded: expandedPicker == .moment,
                        onToggle: { togglePicker(.moment) },
                        isLast: false
                    )
                    SettingsInlinePicker(
                        title: "Skip Backward",
                        caption: "How far the back button jumps",
                        selection: $skipBackSeconds,
                        options: Array(SkipIntervalOption.allCases),
                        rowTitle: \.title,
                        isExpanded: expandedPicker == .skipBack,
                        onToggle: { togglePicker(.skipBack) },
                        isLast: false
                    )
                    SettingsInlinePicker(
                        title: "Skip Forward",
                        caption: "How far the forward button jumps",
                        selection: $skipForwardSeconds,
                        options: Array(SkipIntervalOption.allCases),
                        rowTitle: \.title,
                        isExpanded: expandedPicker == .skipForward,
                        onToggle: { togglePicker(.skipForward) },
                        isLast: false
                    )
                    SettingsInlinePicker(
                        title: "Default Speed",
                        caption: "The speed new books start at",
                        selection: $defaultPlaybackRate,
                        options: DefaultSpeedOption.options(including: defaultPlaybackRate),
                        rowTitle: \.title,
                        isExpanded: expandedPicker == .defaultSpeed,
                        onToggle: { togglePicker(.defaultSpeed) },
                        isLast: false,
                        identifier: "settings.defaultSpeed"
                    )
                    if audioDefaultsCustomized {
                        resetAudioDefaultsRow
                    }
                    SettingsToggleRow(isOn: $welcomeBackCards) {
                        SettingsRowLabel(
                            title: "Welcome-back cards",
                            caption: "Show where you left off after three days away from a book"
                        )
                    }
                    .padding(.horizontal, 12)
                    .accessibilityIdentifier("settings.welcomeBackCards")
                }
            }
        }
    }

    /// Either default differs from 1× / flat. Reads both stored values so the row redraws.
    private var audioDefaultsCustomized: Bool {
        _ = (defaultPlaybackRate, defaultEqualizerJSON)
        return AudioDefaults.isCustomized
    }

    private var resetAudioDefaultsRow: some View {
        Button {
            withAnimation(.snappy(duration: 0.3)) {
                AudioDefaults.reset()
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Reset Audio Defaults")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(Color.amber)
                    Text("New books start at 1× with no equalizer or boost")
                        .font(.caption2)
                        .foregroundStyle(SettingsDesign.secondaryLabel)
                        .lineSpacing(1)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.resetAudioDefaults")
        .overlay(alignment: .bottom) { SettingsHairline() }
    }

    /// Opens the tapped picker (closing any other) or closes it if already open. The whole
    /// transition is animated in one place so the option tray slides rather than pops.
    private func togglePicker(_ picker: PlaybackPicker) {
        withAnimation(.snappy(duration: 0.34, extraBounce: 0.04)) {
            expandedPicker = (expandedPicker == picker) ? nil : picker
        }
    }

    // MARK: - App section

    private var appSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "App", title: "Appearance & tour.")

            SettingsCard {
                VStack(spacing: 0) {
                    AppearanceRow(appearance: $appearance)

                    SettingsHairline()

                    actionRow(
                        title: "Reset Onboarding",
                        caption: "Show the welcome walkthrough again",
                        actionLabel: "Reset"
                    ) {
                        showResetConfirmation = true
                    }
                    .confirmationDialog(
                        "Reset Onboarding?",
                        isPresented: $showResetConfirmation
                    ) {
                        Button("Reset", role: .destructive) {
                            onboarding.reset()
                            dismiss()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("The onboarding walkthrough will start again from the beginning.")
                    }
                }
            }
        }
    }

    // MARK: - About section

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "About", title: "The fine print.")

            SettingsCard {
                VStack(spacing: 0) {
                    linkRow(title: "Support", destination: LegalURLs.support, isLast: false, identifier: "settings.support")
                    linkRow(title: "Privacy Policy", destination: LegalURLs.privacyPolicy, isLast: false, identifier: "settings.privacy")
                    linkRow(title: "Terms of Use", destination: LegalURLs.termsOfUse, isLast: true, identifier: "settings.terms")
                }
            }

            Text("Unpaged \(AppVersionInfo.displayString())")
                .font(.caption2)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .frame(maxWidth: .infinity)
                .padding(.top, 14)
                .textSelection(.enabled)
                .accessibilityIdentifier("settings.version")
        }
    }

    private func linkRow(title: String, destination: URL, isLast: Bool, identifier: String) -> some View {
        Link(destination: destination) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right.square")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(SettingsDesign.tertiaryLabel)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier(identifier)
        .overlay(alignment: .bottom) {
            if !isLast {
                SettingsHairline()
            }
        }
    }

    // MARK: - System section (Shortcuts, permissions, storage)

    private var systemSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "System", title: "Shortcuts & storage.")

            SettingsCard {
                VStack(spacing: 0) {
                    SettingsShortcutsRow()
                    SettingsHairline()
                    SettingsPermissionsRow()
                    SettingsHairline()
                    SettingsStorageRow()
                }
            }
        }
    }

    // MARK: - Developer section (DEBUG only)

    #if DEBUG
    private var developerSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader(eyebrow: "Developer", title: "Seeders & debug.")

            SettingsCard {
                VStack(spacing: 0) {
                    debugButton("Seed Reading Activity · 7 days") {
                        ReadingActivitySeeder.seed(daysTracked: 7, audiobooks: existingAudiobooks, context: modelContext)
                    }
                    SettingsHairline()
                    debugButton("Seed Reading Activity · 30 days") {
                        ReadingActivitySeeder.seed(daysTracked: 30, audiobooks: existingAudiobooks, context: modelContext)
                    }
                    SettingsHairline()
                    debugButton("Seed Reading Activity · 113 days") {
                        ReadingActivitySeeder.seed(daysTracked: 113, audiobooks: existingAudiobooks, context: modelContext)
                    }
                    SettingsHairline()
                    debugButton("Clear Reading Activity", role: .destructive) {
                        ReadingActivitySeeder.clear(context: modelContext)
                    }
                }
            }
        }
    }

    private func debugButton(_ title: String, role: ButtonRole? = nil, action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.medium))
                Spacer()
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    #endif

    // MARK: - Generic action row (Refresh / Reset)

    private func actionRow(
        title: String,
        caption: String,
        actionLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 12) {
            SettingsRowLabel(title: title, caption: caption)
            Spacer(minLength: 8)
            Button(action: action) {
                Text(actionLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(SettingsDesign.pillFill, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

// MARK: - Navigation destinations

enum SettingsDestination: Hashable {
    case ai
    case icloud
    case coffee
    case audiobookshelf
    case plus
    case cloudLibrary
    case readingActivity
    case downloadedAudio
    case otherFiles
}

// MARK: - Inline expanding option picker (replaces the pushed option list)

/// A playback-preference row that reveals its choices in place. Tapping the header slides an
/// option tray open beneath it instead of pushing a new screen — keeping everything inside the
/// detented sheet so the surface never jumps/resizes.
private struct SettingsInlinePicker<Option: Identifiable & RawRepresentable>: View
    where Option.RawValue == Double {
    let title: String
    let caption: String
    @Binding var selection: Double
    let options: [Option]
    let rowTitle: KeyPath<Option, String>
    let isExpanded: Bool
    let onToggle: () -> Void
    let isLast: Bool
    /// Overrides the default `settings.picker.<title>` accessibility identifier.
    var identifier: String? = nil

    private var currentTitle: String {
        options.first { $0.rawValue == selection }?[keyPath: rowTitle] ?? ""
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        // At accessibility sizes the value goes under the title, so neither wraps a word per line.
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
        VStack(spacing: 0) {
            Button(action: onToggle) {
                layout {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                        Text(caption)
                            .font(.caption2)
                            .foregroundStyle(SettingsDesign.secondaryLabel)
                            .lineSpacing(1)
                            .multilineTextAlignment(.leading)
                    }
                    if !stacked {
                        Spacer(minLength: 8)
                    }
                    HStack(spacing: 12) {
                        Text(currentTitle)
                            .font(.subheadline.weight(isExpanded ? .semibold : .regular))
                            .foregroundStyle(isExpanded ? Color.amber : SettingsDesign.secondaryLabel)
                            .multilineTextAlignment(stacked ? .leading : .trailing)
                        Image(systemName: "chevron.down")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(isExpanded ? Color.amber : SettingsDesign.tertiaryLabel)
                            .rotationEffect(.degrees(isExpanded ? 0 : -90))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(identifier ?? "settings.picker.\(title)")
            .accessibilityValue(currentTitle)

            if isExpanded {
                VStack(spacing: 2) {
                    ForEach(options) { option in
                        optionRow(option)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .clipped()
        .overlay(alignment: .bottom) {
            if !isLast {
                SettingsHairline()
            }
        }
    }

    private func optionRow(_ option: Option) -> some View {
        let isSelected = selection == option.rawValue
        return Button {
            selection = option.rawValue
            onToggle()
        } label: {
            HStack(spacing: 10) {
                Text(option[keyPath: rowTitle])
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : SettingsDesign.secondaryLabel)
                Spacer(minLength: 8)
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.amber)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.amber.opacity(0.12) : SettingsDesign.chipFill.opacity(0.5))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A Default Speed choice: the player's preset speeds, plus the stored default when it is
/// another speed (Set as Default in the speed sheet takes any slider value).
private struct DefaultSpeedOption: Identifiable, RawRepresentable {
    let rawValue: Double
    init(rawValue: Double) { self.rawValue = rawValue }

    var id: Double { rawValue }
    var title: String { PlayerQuickActionDisplay.playbackRateSymbolTitle(for: rawValue) }

    static func options(including current: Double) -> [DefaultSpeedOption] {
        var rates = PlaybackSpeedSheet.presets
        if !rates.contains(where: { abs($0 - current) < 0.005 }) {
            rates.append(current)
            rates.sort()
        }
        return rates.map(DefaultSpeedOption.init(rawValue:))
    }
}

// MARK: - Home-tab selector (mirrors the onboarding landing-page choice)

/// A two-segment sliding selector for the launch tab, bound to the same `startOnFreeBooks`
/// `@AppStorage` key the onboarding writes — so the choice stays editable after onboarding.
private struct HomeTabRow: View {
    @Binding var startOnFreeBooks: Bool
    @Namespace private var pill

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Open To")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Text("The library that greets you when you launch Unpaged")
                    .font(.caption2)
                    .foregroundStyle(SettingsDesign.secondaryLabel)
                    .lineSpacing(1)
            }

            HStack(spacing: 4) {
                segment(title: "Shelves", icon: "books.vertical.fill", isOn: startOnFreeBooks) {
                    startOnFreeBooks = true
                }
                segment(title: LibraryTab.allBooks.title, icon: "square.stack.fill", isOn: !startOnFreeBooks) {
                    startOnFreeBooks = false
                }
            }
            .padding(4)
            // Single persistent pill tracking the selected segment's geometry. Keeping it out of
            // the segments means selection changes never insert/remove it, so rapid taps retarget
            // the spring instead of fighting a transition.
            .background {
                Capsule()
                    .fill(Color.amber)
                    .matchedGeometryEffect(
                        id: startOnFreeBooks ? LibraryTab.freeBooks.title : LibraryTab.allBooks.title,
                        in: pill,
                        isSource: false
                    )
            }
            .background(SettingsDesign.chipFill, in: Capsule())
            // Segmented pill: fixed one-row chrome.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private func segment(title: String, icon: String, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.22, extraBounce: 0.04)) { action() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.caption.weight(.semibold))
                Text(title)
                    .font(.footnote.weight(.semibold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isOn ? .white : SettingsDesign.secondaryLabel)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .matchedGeometryEffect(id: title, in: pill, isSource: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.home.\(title)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Appearance selector

/// System / Light / Dark, styled like `HomeTabRow`. Stored under `AppAppearance.storageKey` and
/// applied at the window by `PagelessApp`, so every option works whatever the phone is set to.
private struct AppearanceRow: View {
    @Binding var appearance: AppAppearance
    @Namespace private var pill

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SettingsRowLabel(
                title: "Appearance",
                caption: "Follow your iPhone, or always use light or dark"
            )

            HStack(spacing: 4) {
                ForEach(AppAppearance.allCases) { option in
                    segment(option)
                }
            }
            .padding(4)
            .background {
                Capsule()
                    .fill(Color.amber)
                    .matchedGeometryEffect(id: appearance, in: pill, isSource: false)
            }
            .background(SettingsDesign.chipFill, in: Capsule())
            // Segmented pill: fixed one-row chrome.
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
    }

    private func segment(_ option: AppAppearance) -> some View {
        let isOn = appearance == option
        return Button {
            withAnimation(.snappy(duration: 0.22, extraBounce: 0.04)) { appearance = option }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: option.symbolName)
                    .font(.caption.weight(.semibold))
                Text(option.title)
                    .font(.footnote.weight(.semibold))
            }
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(isOn ? .white : SettingsDesign.secondaryLabel)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .matchedGeometryEffect(id: option, in: pill, isSource: true)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.appearance.\(option.rawValue)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - System rows

/// Icon, label and trailing content that stack at accessibility text sizes, so the label never
/// squeezes to a sliver beside a value or button.
private struct SettingsAdaptiveRow<Trailing: View>: View {
    let symbol: String
    let title: String
    let caption: String
    @ViewBuilder var trailing: Trailing
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            : AnyLayout(HStackLayout(alignment: .center, spacing: 12))
        layout {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.amber)
                    .frame(width: 24)
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityHidden(true)
                SettingsRowLabel(title: title, caption: caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 8)
            }
            // Values and buttons keep their full width; the label wraps instead.
            trailing
                .fixedSize()
                // Stacked under the label, it lines up with the label, past the icon column.
                .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 36 : 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
    }
}

/// What Unpaged's App Shortcuts are and how to say them. iOS lists them in Spotlight, Siri and
/// the Shortcuts app on its own, so this explains rather than links: a `ShortcutsLink` would read
/// the bundle name ("Pageless"), and `shortcuts://` opens the Shortcuts app on whatever was last
/// shown there. The titles, symbols and phrases mirror `UnpagedAppShortcuts`.
private struct SettingsShortcutsRow: View {
    private struct Shortcut: Identifiable {
        let id: String
        let symbol: String
        let title: String
        let phrase: Text
        let spokenPhrase: String
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let shortcuts: [Shortcut] = [
        Shortcut(
            id: "saveMoment",
            symbol: "bookmark.fill",
            title: "Save Moment",
            phrase: Text("\u{201C}Save a moment in Unpaged\u{201D}"),
            spokenPhrase: "Save a moment in Unpaged"
        ),
        Shortcut(
            id: "playLatest",
            symbol: "headphones",
            title: "Play Latest Book",
            phrase: Text("\u{201C}Play my latest book in Unpaged\u{201D}"),
            spokenPhrase: "Play my latest book in Unpaged"
        ),
        Shortcut(
            id: "playBook",
            symbol: "play.circle.fill",
            title: "Play a Book",
            phrase: Text("\u{201C}Play \(Text("book title").italic()) in Unpaged\u{201D}"),
            spokenPhrase: "Play, then a book title, then in Unpaged"
        ),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsAdaptiveRow(
                symbol: "square.2.layers.3d",
                title: "Shortcuts & Action Button",
                caption: "Ask Siri, or find these in the Shortcuts app"
            ) {
                EmptyView()
            }
            .padding(.bottom, -2)

            VStack(alignment: .leading, spacing: 12) {
                ForEach(Self.shortcuts) { shortcut in
                    shortcutLine(shortcut)
                }
                actionButtonNote
            }
            // Under the title; at accessibility sizes the header stacks, so the list takes the width.
            .padding(.leading, dynamicTypeSize.isAccessibilitySize ? 14 : 50)
            .padding(.trailing, 14)
            .padding(.bottom, 14)
        }
    }

    private func shortcutLine(_ shortcut: Shortcut) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            glyph(shortcut.symbol)
            VStack(alignment: .leading, spacing: 1) {
                Text(shortcut.title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                shortcut.phrase
                    .font(.caption)
                    .foregroundStyle(SettingsDesign.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcut.title)
        .accessibilityValue("Say: \(shortcut.spokenPhrase)")
        .accessibilityIdentifier("settings.shortcuts.\(shortcut.id)")
    }

    /// A small leading symbol in the text column's gutter. At accessibility sizes the lines take
    /// the whole width and the symbols go: capped, they shrink to specks beside the large text.
    @ViewBuilder
    private func glyph(_ symbol: String) -> some View {
        if !dynamicTypeSize.isAccessibilitySize {
            Image(systemName: symbol)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .frame(width: 20)
                .accessibilityHidden(true)
        }
    }

    /// The Action Button runs a shortcut picked in iOS Settings; there is no link into that page.
    private var actionButtonNote: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            glyph("button.programmable")
            Text("On iPhones with an Action Button, open iOS Settings \u{203A} Action Button \u{203A} Shortcut, then pick an Unpaged action.")
                .font(.caption2)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("settings.shortcuts.actionButton")
    }
}

/// Microphone and Speech Recognition status, read-only. It never prompts: the onboarding
/// Permissions scene is the app's one up-front request, so this only links to iOS Settings.
private struct SettingsPermissionsRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var microphone = PermissionDisplayState.microphone
    @State private var speech = PermissionDisplayState.speechRecognition

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsAdaptiveRow(
                symbol: "mic",
                title: "Permissions",
                caption: "Voice search and transcription use these. Change them in iOS Settings."
            ) {
                Button {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    openURL(url)
                } label: {
                    Text("Open Settings")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(SettingsDesign.pillFill, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.permissions.openSettings")
            }
            VStack(spacing: 8) {
                statusLine("Microphone", state: microphone, identifier: "settings.permissions.microphone")
                statusLine("Speech Recognition", state: speech, identifier: "settings.permissions.speech")
            }
            .padding(.leading, 50)
            .padding(.trailing, 14)
            .padding(.bottom, 14)
        }
        .onAppear(perform: refresh)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refresh() }
        }
    }

    private func refresh() {
        microphone = PermissionDisplayState.microphone
        speech = PermissionDisplayState.speechRecognition
    }

    private func statusLine(_ name: String, state: PermissionDisplayState, identifier: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Text(name).foregroundStyle(.primary)
                Spacer(minLength: 8)
                status(state)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(.primary)
                status(state)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.footnote)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(name)
        .accessibilityValue(state.title)
        .accessibilityIdentifier(identifier)
    }

    /// Neutral on purpose: a granted permission is the quiet default, not a success to celebrate.
    /// Allowed reads in primary text behind a small check; Off and Not asked recede.
    @ViewBuilder
    private func status(_ state: PermissionDisplayState) -> some View {
        if state == .allowed {
            HStack(spacing: 4) {
                Image(systemName: "checkmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(SettingsDesign.secondaryLabel)
                    .accessibilityHidden(true)
                Text(state.title).foregroundStyle(.primary)
            }
        } else {
            Text(state.title).foregroundStyle(SettingsDesign.secondaryLabel)
        }
    }
}

/// Total downloaded audio on this iPhone, summed off the main actor each time Settings opens.
/// Opens the per-book breakdown.
private struct SettingsStorageRow: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var bytes: Int64?
    /// Bumped on returning to the foreground; `.task(id:)` cancels a walk still running.
    @State private var reloadToken = 0

    var body: some View {
        NavigationLink(value: SettingsDestination.downloadedAudio) {
            SettingsAdaptiveRow(
                symbol: "internaldrive",
                title: "Downloaded audio",
                caption: "Imported, free and Audiobookshelf books stored on this iPhone"
            ) {
                HStack(spacing: 10) {
                    Group {
                        if let bytes {
                            Text(DownloadedAudioStorage.displayString(bytes: bytes))
                        } else {
                            Text("Counting…")
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(SettingsDesign.secondaryLabel)
                    .monospacedDigit()
                    .lineLimit(1)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(SettingsDesign.tertiaryLabel)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Downloaded audio")
        .accessibilityValue(bytes.map(DownloadedAudioStorage.displayString(bytes:)) ?? "Counting")
        .accessibilityHint("Shows which books use it")
        .accessibilityIdentifier("settings.storage")
        .task(id: reloadToken) {
            let total = await DownloadedAudioStorage.totalBytes()
            guard !Task.isCancelled else { return }
            bytes = total
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { reloadToken += 1 }
        }
    }
}

#Preview {
    SettingsView()
        .environmentObject(PlusEntitlementStore.shared)
        .environmentObject(CoffeeTipStore(startTasks: false))
        .environment(OnboardingManager())
}
