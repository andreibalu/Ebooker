//
//  AudiobookDetailView.swift
//  Pageless
//

import PhotosUI
import SwiftData
import SwiftUI

struct AudiobookDetailView: View {
    let audiobook: Audiobook
    let openPlayer: () -> Void
    /// A moment to show on arrival (`unpaged://moment/<uuid>`, a Spotlight tap): the list opens,
    /// scrolls to it and marks it for a moment. Never starts playback.
    let highlightMomentID: UUID?

    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var plusEntitlement: PlusEntitlementStore
    @Environment(\.modelContext) private var modelContext
    @Environment(LibriVoxDownloadManager.self) private var downloadManager
    @Environment(\.dismiss) private var dismiss

    @AppStorage(AppSettings.useLocalAIFeatures) private var useLocalAIFeatures
    @AppStorage(AppSettings.useSmartSummary) private var useSmartSummary
    @AppStorage(AppSettings.shortenSummary) private var shortenSummary

    @State private var viewModel: AudiobookDetailViewModel
    @State private var selectedCoverItem: PhotosPickerItem?
    @State private var pendingCropImage: UIImage?
    @State private var showCropSheet = false
    @State private var showFilterSheet = false
    @State private var tracksExpanded = false
    @State private var momentsExpanded = false
    @State private var highlightedMomentID: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var didApplyMomentHighlight = false
    @State private var folderSizeMB: Int?
    @State private var showMatchSheet = false
    @State private var hasCloudCandidates = false
    @State private var freeBackup: Audiobook?
    @State private var showFreeRestoreConfirm = false
    @State private var catalogBook: LibriVoxBook?
    @State private var isABSOffline = false
    @State private var cloudAudio = CloudAudioStore.shared
    @State private var showEditDetails = false
    @State private var showListPicker = false
    @State private var showResetProgressConfirm = false
    @State private var actionErrorMessage: String?

    /// The "Match with iCloud backup" affordance only appears when sync is active, this is a
    /// downloaded own book, and there's at least one cloud-only backup to match against. With sync
    /// off, `IcloudSyncGate` is false and the button is simply absent.
    private var canMatchWithCloud: Bool {
        IcloudSyncGate.isEnabled()
            && audiobook.isDownloaded
            && !audiobook.isFreeBook
            && !audiobook.isAudiobookshelfBook
            && hasCloudCandidates
    }

    /// Free-book counterpart: this book was added as new even though an archived iCloud backup with
    /// the same catalog id exists. The button lets the user import that backup's progress/moments.
    private var canRestoreFreeBackup: Bool {
        IcloudSyncGate.isEnabled()
            && audiobook.isFreeBook
            && freeBackup != nil
    }

    init(audiobook: Audiobook, openPlayer: @escaping () -> Void, highlightMomentID: UUID? = nil) {
        self.audiobook = audiobook
        self.openPlayer = openPlayer
        self.highlightMomentID = highlightMomentID
        self._viewModel = State(initialValue: AudiobookDetailViewModel(audiobook: audiobook))
    }

    /// Non-`@Query` fetch (a live query on this view would re-render on a deleted model and crash):
    /// just checks whether any cloud-only own book exists to offer as a match target.
    private func refreshCloudCandidates() {
        hasCloudCandidates = OrphanRestoreService
            .fetchOrphanCandidates(modelContext: modelContext)
            .contains { $0.id != audiobook.id }
        if audiobook.isFreeBook, let catalogId = audiobook.catalogId {
            let match = OrphanRestoreService.fetchFreeBackup(catalogId: catalogId, modelContext: modelContext)
            freeBackup = match?.id == audiobook.id ? nil : match
        } else {
            freeBackup = nil
        }
    }

    /// Free books carry the LibriVox project id; the cached catalog row (local store,
    /// same split container) drives the "Other Recordings" section. Missing row
    /// (catalog not yet synced) just hides the section.
    private func resolveCatalogBook() {
        guard audiobook.isFreeBook, let catalogId = audiobook.catalogId else { return }
        var descriptor = FetchDescriptor<LibriVoxBook>(predicate: #Predicate { $0.id == catalogId })
        descriptor.fetchLimit = 1
        catalogBook = try? modelContext.fetch(descriptor).first
    }

    private func restoreFreeBackup() {
        guard let backup = freeBackup else { return }
        do {
            try OrphanRestoreService.restoreFreeBackup(replacing: audiobook, with: backup, modelContext: modelContext)
            dismiss()
        } catch {
            // Leave the view in place; the book is unchanged on failure.
        }
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                WelcomeBackRecapCard(audiobook: audiobook,
                                     isOffline: isABSOffline || !NetworkMonitor.shared.isConnected,
                                     openPlayer: openPlayer)
                header
                listsRow
                if audiobook.isAudiobookshelfBook {
                    ABSDownloadControls(book: audiobook, isOffline: isABSOffline || !NetworkMonitor.shared.isConnected)
                }
                if (audiobook.isStreamingOnly && !audiobook.isAudiobookshelfBook) || downloadEntry != nil {
                    streamingDownloadSection
                }
                if cloudAudio.isActive && CloudAudioStore.isEligible(audiobook) && audiobook.isDownloaded {
                    CloudAudioBookCard(audiobook: audiobook)
                }
                resumeAnchorRow
                momentsSection
                tracksDisclosureSection
                if let catalogBook {
                    LibriVoxAlternativesSection(book: catalogBook, onOpenPlayer: openPlayer)
                }
            }
            .padding(20)
        }
        .task { await applyMomentHighlight(scrollProxy) }
        }
        .background(Color.cream.ignoresSafeArea())
        .navigationTitle(audiobook.title)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showCropSheet) {
            if let img = pendingCropImage {
                CoverCropView(
                    uiImage: img,
                    onConfirm: { cropped in
                        audiobook.coverArtData = cropped.jpegData(compressionQuality: 0.85)
                        // Autosave alone loses the cover if the app is killed right after.
                        try? modelContext.save()
                        showCropSheet = false
                        pendingCropImage = nil
                    },
                    onCancel: {
                        showCropSheet = false
                        pendingCropImage = nil
                    }
                )
            }
        }
        .toolbar {
            if player.currentAudiobook?.id == audiobook.id {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Player") {
                        openPlayer()
                    }
                }
            }
            if canMatchWithCloud {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showMatchSheet = true
                    } label: {
                        Image(systemName: "icloud.and.arrow.down")
                    }
                    .accessibilityLabel("Match with iCloud backup")
                }
            }
            if canRestoreFreeBackup {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showFreeRestoreConfirm = true
                    } label: {
                        Image(systemName: "icloud.and.arrow.down")
                    }
                    .accessibilityLabel("Match with iCloud backup")
                }
            }
            if hasBookActions {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if !audiobook.isFreeBook {
                            Button("Edit Details", systemImage: "pencil") {
                                showEditDetails = true
                            }
                        }
                        if audiobook.listeningStatus != .finished {
                            Button("Mark as Finished", systemImage: "checkmark.circle") {
                                do {
                                    try LibraryViewModel.markFinished(
                                        audiobook,
                                        player: player,
                                        modelContext: modelContext
                                    )
                                } catch {
                                    actionErrorMessage = error.localizedDescription
                                }
                            }
                        }
                        if canResetProgress {
                            Button("Reset Progress", systemImage: "arrow.counterclockwise") {
                                showResetProgressConfirm = true
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Book options")
                    .accessibilityIdentifier("book.actions")
                }
            }
        }
        .sheet(isPresented: $showEditDetails) {
            EditBookDetailsSheet(audiobook: audiobook)
                .environmentObject(player)
        }
        .sheet(isPresented: $showListPicker) {
            ListPickerSheet(audiobook: audiobook)
        }
        .confirmationDialog(
            "Reset Progress?",
            isPresented: $showResetProgressConfirm,
            titleVisibility: .visible
        ) {
            Button("Reset Progress", role: .destructive) {
                do {
                    try LibraryViewModel.resetProgress(
                        audiobook,
                        player: player,
                        modelContext: modelContext
                    )
                } catch {
                    actionErrorMessage = error.localizedDescription
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Starts ‘\(audiobook.title)’ from the beginning. Your saved moments stay intact.")
        }
        .alert("Something Went Wrong", isPresented: Binding(
            get: { actionErrorMessage != nil },
            set: { if !$0 { actionErrorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { actionErrorMessage = nil }
        } message: {
            Text(actionErrorMessage ?? "")
        }
        .sheet(isPresented: $showMatchSheet) {
            MatchCloudEntrySheet(localBook: audiobook) {
                dismiss()
            }
        }
        .confirmationDialog(
            "Import from iCloud backup?",
            isPresented: $showFreeRestoreConfirm,
            titleVisibility: .visible
        ) {
            Button("Import Everything", role: .destructive) {
                restoreFreeBackup()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current progress and moments for ‘\(audiobook.title)’ will be replaced by your iCloud backup.")
        }
        .sheet(isPresented: $showFilterSheet) {
            MomentFilterSheet(audiobook: audiobook, viewModel: viewModel)
        }
        .task {
            if let itemID = audiobook.absItemID {
                let cacheUse = ABSCacheUse()
                let item = await ABSCacheUse.$current.withValue(cacheUse) {
                    try? await ABSAccount.shared.client.item(id: itemID)
                }
                isABSOffline = cacheUse.used || item == nil
                await ABSBookmarkSync.shared.reconcile(itemID: itemID)
            }
        }
        .onAppear {
            viewModel.reconcileStoredRecap(modelContext: modelContext)
            folderSizeMB = LibraryImportService.folderSizeMB(for: audiobook)
            refreshCloudCandidates()
            resolveCatalogBook()
        }
        // A new progress marker (manual mark, high-water advance, or finish) invalidates
        // the displayed recap; onAppear alone misses markers set while this view stays
        // in the hierarchy under the player cover.
        .onChange(of: audiobook.progressUpdatedAt) { _, _ in
            viewModel.reconcileStoredRecap(modelContext: modelContext)
        }
    }

    // MARK: - Streaming Download

    private var downloadEntry: LibriVoxDownloadManager.Entry? {
        guard let catalogId = audiobook.catalogId else { return nil }
        return downloadManager.entry(for: catalogId)
    }

    private func startOfflineDownload() {
        guard let catalogId = audiobook.catalogId else { return }
        downloadManager.start(request: .init(
            catalogID: catalogId,
            metadata: .init(title: audiobook.title),
            target: .existing(audiobookID: audiobook.id)
        ))
    }

    @ViewBuilder
    private var streamingDownloadSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(Color.amber)
                    .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Download for Offline")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("Save this LibriVox book to listen without internet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            if let entry = downloadEntry {
                LibriVoxDetailDownloadStatus(entry: entry)
            } else {
                Button {
                    startOfflineDownload()
                } label: {
                    Label("Download for Offline", systemImage: "arrow.down")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .padding(.vertical, 11)
                .background(Color.primary, in: Capsule())
                .foregroundStyle(Color.cream)
            }
        }
        .padding(16)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.04), radius: 8, y: 3)
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 16) {
                cover

                VStack(alignment: .leading, spacing: 10) {
                    Text(audiobook.title)
                        .font(.title3.weight(.semibold))
                        .lineLimit(3)

                    Text(audiobook.displayAuthor)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if let series = BookSeriesLabel.text(for: audiobook) {
                        Text(series)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .accessibilityIdentifier("bookDetail.series")
                    }

                    if let mb = folderSizeMB {
                        HStack(spacing: 4) {
                            Image(systemName: "internaldrive")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                            Text("\(mb) MB")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Text(currentTimestampLabel)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)

                    ICloudBackupBadge(style: .inlineLabel)

                    Button {
                        if audiobook.isStreamingOnly {
                            openPlayer()
                        }
                        Task {
                            await player.startPlayback(for: audiobook)
                            if !audiobook.isStreamingOnly {
                                openPlayer()
                            }
                        }
                    } label: {
                        Label(
                            playButtonTitle,
                            systemImage: audiobook.isFinished ? "arrow.counterclockwise" : "play.fill"
                        )
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color.primary, in: Capsule())
                        .foregroundStyle(Color.cream)
                    }
                    .buttonStyle(TactileScaleButtonStyle())
                    .accessibilityIdentifier("book.play")
                    .padding(.top, 2)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 5)
                        Capsule()
                            .fill(Color.primary.opacity(0.5))
                            .frame(width: geo.size.width * audiobook.progress, height: 5)
                    }
                }
                .frame(height: 5)

                Text(progressSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .accessibilityIdentifier("book.progressSummary")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
    }

    // MARK: - Lists

    /// Which of the user's lists hold this book; opens the list picker.
    private var listsRow: some View {
        // Up Next first, then A to Z, as the list picker orders them.
        let stored = audiobook.listNames
        let names = stored.filter(LibraryLists.isUpNext)
            + stored.filter { !LibraryLists.isUpNext($0) }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        return Button {
            showListPicker = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lists")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text(names.isEmpty ? "Add to Up Next or a list of your own" : names.joined(separator: ", "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Choose the lists this book is on")
        .accessibilityIdentifier("bookDetail.lists")
    }

    // MARK: - Moments Section

    private var momentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            let saved = sortedFilteredMoments
            if audiobook.moments.isEmpty {
                momentsHeader
                Text("Tap the bookmark in the player to save a moment")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 12)
            } else if saved.isEmpty {
                momentsHeader
                VStack(spacing: 8) {
                    Text("No moments match your filters")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Clear Filters") {
                        viewModel.clearFilters()
                    }
                    .font(.caption.weight(.medium))
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 12)
            } else {
                DisclosureGroup(isExpanded: $momentsExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
                        momentsActionsRow
                        momentsFilterChipsRow
                        VStack(spacing: 10) {
                            ForEach(saved) { moment in
                                MomentRow(audiobook: audiobook, moment: moment, openPlayer: openPlayer) {
                                    ABSBookmarkSync.shared.momentWillBeDeleted(moment)
                                    modelContext.delete(moment)
                                    try? modelContext.save()
                                }
                                .overlay {
                                    if highlightedMomentID == moment.id {
                                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                                            .strokeBorder(Color.amber, lineWidth: 2)
                                            .allowsHitTesting(false)
                                            .accessibilityIdentifier("audiobookDetail.highlightedMoment")
                                            .transition(.opacity)
                                    }
                                }
                                .id(moment.id)
                            }
                        }
                        .padding(.top, 6)
                    }
                } label: {
                    // Only the count lives in the label: a disclosure label shares its row with the
                    // chevron, and any control inside it squeezes the count at large text sizes (and
                    // lends its accessibility id to the whole label). Filter and Export sit in the
                    // content's first row instead.
                    HStack(spacing: 8) {
                        Image(systemName: "bookmark.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(momentsDisclosureLabel(count: saved.count))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .layoutPriority(1)
                        Spacer(minLength: 0)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                    .padding(.vertical, 2)
                }
                .tint(.primary.opacity(0.55))
                .padding(16)
                .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
            }
        }
    }

    // MARK: - Tracks

    @ViewBuilder
    private var tracksDisclosureSection: some View {
        let tracks = audiobook.sortedTracks
        if !tracks.isEmpty {
            DisclosureGroup(isExpanded: $tracksExpanded) {
                VStack(spacing: 10) {
                    ForEach(tracks) { track in
                        AudiobookTrackRow(audiobook: audiobook, track: track, openPlayer: openPlayer)
                    }
                }
                .padding(.top, 6)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "list.bullet")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    Text(tracksLabel(count: tracks.count))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 2)
            }
            .tint(.primary.opacity(0.55))
            .padding(16)
            .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 6, y: 2)
        }
    }

    private func tracksLabel(count: Int) -> String {
        if count == 1 { return "1 track" }
        return "\(count) tracks"
    }

    // MARK: - Resume Anchor Row

    @ViewBuilder
    private var resumeAnchorRow: some View {
        if let progressTrackIndex = audiobook.progressTrackIndex,
           let progressTime = audiobook.progressTime {
            VStack(spacing: 8) {
                HStack(alignment: .center, spacing: 14) {
                    Image(systemName: "bookmark.fill")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(progressSectionTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)

                        let subtitle: String = {
                            var parts = TimeFormatter.clockString(seconds: progressTime)
                            if let updatedAt = audiobook.progressUpdatedAt {
                                parts += " \u{00B7} \(TimeFormatter.relativeDateString(for: updatedAt))"
                            }
                            return parts
                        }()
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if smartSummaryEnabled {
                        if viewModel.isLoadingRecap {
                            ProgressView()
                                .progressViewStyle(.circular)
                                .scaleEffect(0.7)
                        } else if viewModel.recapText == nil {
                            Button {
                                Task {
                                    await viewModel.loadRecap(
                                        trackIndex: progressTrackIndex,
                                        progressTime: progressTime,
                                        includeProgressHeadline: shortenSummary,
                                        modelContext: modelContext
                                    )
                                }
                            } label: {
                                Image(systemName: "sparkles")
                                    .foregroundStyle(.primary)
                                    .font(.subheadline)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Button {
                        if audiobook.isStreamingOnly {
                            openPlayer()
                        }
                        Task {
                            await player.playProgressBookmark(at: progressTrackIndex, in: audiobook, time: progressTime)
                            if !audiobook.isStreamingOnly {
                                openPlayer()
                            }
                        }
                    } label: {
                        Image(systemName: "play.circle.fill")
                            .foregroundStyle(.primary)
                            .font(.title3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Play saved progress")
                    .accessibilityIdentifier("book.playProgress")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                )

                if let recap = viewModel.recapText {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Where Was I?", systemImage: "sparkles")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                        Text(recap)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if let error = viewModel.recapError {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    /// Opens the moments list on the routed moment once per screen. A filter hiding it is
    /// cleared first, so the moment the user tapped in Spotlight is always the one shown.
    private func applyMomentHighlight(_ proxy: ScrollViewProxy) async {
        guard !didApplyMomentHighlight, let id = highlightMomentID,
              audiobook.moments.contains(where: { $0.id == id })
        else { return }
        didApplyMomentHighlight = true
        if !sortedFilteredMoments.contains(where: { $0.id == id }) { viewModel.clearFilters() }
        momentsExpanded = true
        highlightedMomentID = id
        // Let the disclosure lay out its rows before scrolling to one.
        try? await Task.sleep(for: .milliseconds(350))
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) {
            proxy.scrollTo(id, anchor: .center)
        }
        try? await Task.sleep(for: .seconds(4))
        withAnimation(.easeOut(duration: 0.4)) { highlightedMomentID = nil }
    }

    // MARK: - Moments / filters

    /// Opens the moment filter sheet; sits in the moments actions row, expanded or in an empty-state section.
    private var filterSheetCapsuleButton: some View {
        Button {
            showFilterSheet = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.3.horizontal.decrease.circle")
                    .font(.caption.weight(.semibold))
                Text("Filter")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.1), in: Capsule())
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Filter moments")
    }

    /// Active filter chips only (no Filter button). Sits under the “N moments” row when the list is expanded.
    @ViewBuilder
    private var momentsFilterChipsRow: some View {
        if viewModel.hasActiveFilters {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(viewModel.filterCategories), id: \.self) { cat in
                        filterChip(text: cat.displayName) {
                            viewModel.filterCategories.remove(cat)
                        }
                    }
                    ForEach(Array(viewModel.filterMoods), id: \.self) { mood in
                        filterChip(text: mood.displayName) {
                            viewModel.filterMoods.remove(mood)
                        }
                    }
                    ForEach(Array(viewModel.filterCharacters).sorted(), id: \.self) { char in
                        // Filter keys are lower-cased for matching; show the name as the cast list spells it.
                        filterChip(text: audiobook.castList.first { $0.lowercased() == char } ?? char) {
                            viewModel.filterCharacters.remove(char)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    /// Exports all moments for this book as Markdown via the system share sheet.
    private var exportMomentsShareLink: some View {
        ShareLink(
            item: MomentsMarkdownExport(book: audiobook, container: modelContext.container),
            preview: SharePreview("\(audiobook.title) — Moments")
        ) {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.up")
                    .font(.caption.weight(.semibold))
                    // ShareLink already says "Share"; without this VoiceOver reads "Share, Export Moments…".
                    .accessibilityHidden(true)
                Text("Export Moments…")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color.primary.opacity(0.1), in: Capsule())
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("audiobookDetail.exportMoments")
    }

    /// Filter and Export controls above the moment rows (or the empty state). Fixed-size capsules, so the
    /// row stacks them when they don't fit side by side instead of squeezing either label.
    @ViewBuilder
    private var momentsActionsRow: some View {
        let showsFilter = hasAiAnalyzedMoments
        let showsExport = !audiobook.moments.isEmpty
        if showsFilter || showsExport {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    if showsFilter { filterSheetCapsuleButton }
                    if showsExport { exportMomentsShareLink }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if showsFilter { filterSheetCapsuleButton }
                    if showsExport { exportMomentsShareLink }
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        }
    }

    /// Empty states: the same controls sit above the filter chips (no disclosure row).
    private var momentsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            momentsActionsRow
            momentsFilterChipsRow
        }
    }

    private var sortedFilteredMoments: [Moment] {
        let sorted = audiobook.moments.sorted { $0.createdAt > $1.createdAt }
        let base: [Moment]
        if viewModel.hasActiveFilters {
            base = sorted.filter { moment in
                let matchesCategory =
                    viewModel.filterCategories.isEmpty
                    || !viewModel.filterCategories.isDisjoint(with: moment.categories)
                let momentCharacters = Set(moment.characters.map { $0.lowercased() })
                let matchesCharacter =
                    viewModel.filterCharacters.isEmpty
                    || !viewModel.filterCharacters.isDisjoint(with: momentCharacters)
                let matchesMood =
                    viewModel.filterMoods.isEmpty
                    || (moment.mood.map { viewModel.filterMoods.contains($0) } ?? false)
                return matchesCategory && matchesCharacter && matchesMood
            }
        } else {
            base = sorted
        }
        return base.filter(\.isPinned) + base.filter { !$0.isPinned }
    }

    private var hasAiAnalyzedMoments: Bool {
        audiobook.moments.contains {
            !$0.categories.isEmpty || $0.mood != nil || !$0.characters.isEmpty
        }
    }

    private func momentsDisclosureLabel(count: Int) -> String {
        var parts: [String] = []
        if count == 1 {
            parts.append("1 moment")
        } else {
            parts.append("\(count) moments")
        }
        if viewModel.hasActiveFilters {
            parts.append("filtered")
        }
        return parts.joined(separator: " · ")
    }

    private func filterChip(text: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(text)
                .font(.caption.weight(.medium))
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.1), in: Capsule())
        .foregroundStyle(.primary)
    }

    // MARK: - Cover

    private var cover: some View {
        PhotosPicker(
            selection: $selectedCoverItem,
            matching: .images
        ) {
            Group {
                if let coverArtData = audiobook.coverArtData, let image = UIImage(data: coverArtData) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .clipped()
                } else {
                    GeneratedCoverView(title: audiobook.title)
                }
            }
            .frame(width: 130, height: 130)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .overlay(alignment: .bottom) {
                Text("Change cover")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
            }
        }
        .buttonStyle(.plain)
        .onChange(of: selectedCoverItem) { _, newItem in
            Task {
                await loadSelectedCover(newItem)
            }
        }
        .contextMenu {
            if audiobook.coverArtData != nil {
                Button(role: .destructive) {
                    audiobook.coverArtData = nil
                    try? modelContext.save()
                } label: {
                    Label("Remove cover", systemImage: "trash")
                }
            }
        }
    }

    private func loadSelectedCover(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        guard let image = UIImage(data: data) else { return }

        await MainActor.run {
            selectedCoverItem = nil
            pendingCropImage = image
            showCropSheet = true
        }
    }

    // MARK: - Helpers

    private var currentTimestampLabel: String {
        let currentTime: Double
        if player.currentAudiobook?.id == audiobook.id {
            currentTime = player.currentTime
        } else {
            currentTime = audiobook.currentTime
        }
        return "at \(TimeFormatter.clockString(seconds: currentTime))"
    }

    private var canResetProgress: Bool {
        audiobook.listeningStatus != .notStarted
    }

    private var hasBookActions: Bool {
        !audiobook.isFreeBook || audiobook.listeningStatus != .finished || canResetProgress
    }

    private var playButtonTitle: String {
        switch audiobook.listeningStatus {
        case .finished: "Play Again"
        case .inProgress: "Continue"
        case .notStarted: "Play"
        }
    }

    private var progressSummary: String {
        if audiobook.isFinished { return "Finished" }
        let pct = TimeFormatter.percentValue(audiobook.progress)
        if abs(audiobook.playbackRate - 1.0) > 0.001 {
            let remaining = TimeFormatter.durationSummary(seconds: audiobook.adjustedRemainingDuration)
            let rate = PlayerQuickActionDisplay.playbackRateSymbolTitle(for: audiobook.playbackRate)
            return "\(pct)% · \(remaining) left at \(rate)"
        }
        let remaining = TimeFormatter.durationSummary(seconds: audiobook.remainingDuration)
        return "\(pct)% · \(remaining) remaining"
    }

    private var smartSummaryEnabled: Bool {
        plusEntitlement.isPlus
            && useLocalAIFeatures
            && useSmartSummary
            && AppleIntelligenceCapability.isSmartNamingAvailable
    }

    private var progressSectionTitle: String {
        if shortenSummary, let headline = viewModel.recapProgressHeadline, !headline.isEmpty {
            return headline
        }
        return "Your Progress"
    }
}
