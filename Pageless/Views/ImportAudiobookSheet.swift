//
//  ImportAudiobookSheet.swift
//  Pageless
//

import PhotosUI
import SwiftData
import SwiftUI

/// Reviews a prepared import before it is copied in: title, author, cover, and the track list,
/// which the listener can reorder and trim. Save copies off the main actor with progress; the
/// sheet stays up until the copy commits. Cancel and a swipe-down both end the flow through the view
/// model (`ContentView` wires them), which stops and rolls back anything still running.
struct ImportAudiobookSheet: View {
    let pending: PendingImportSelection
    /// The view model's phase, passed in so progress redraws as the copy advances.
    let phase: ImportPhase
    /// A message the root alert can't show under this sheet, such as a refused Open In.
    @Binding var notice: ImportNotice?
    /// Starts the view model's cancel right away. Waiting for the dismissal animation to end would let
    /// a copy that finishes in that window commit a book the listener cancelled.
    let onCancel: () -> Void
    let onImport: (_ tracks: [TrackImportPreview], _ title: String, _ author: String, _ coverArtData: Data?) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var allBooks: [Audiobook]
    @State private var title: String
    @State private var author: String
    @State private var tracks: [TrackImportPreview]
    @State private var editMode: EditMode = .inactive
    @State private var pickedCoverData: Data?
    @State private var selectedCoverItem: PhotosPickerItem?
    @State private var pendingCropImage: UIImage?
    @State private var isShowingCrop = false
    @State private var saveTask: Task<Void, Never>?
    @State private var didRequestCancel = false
    @State private var wasInterrupted = false
    @State private var errorMessage = ""
    @State private var isShowingError = false

    init(
        pending: PendingImportSelection,
        phase: ImportPhase,
        notice: Binding<ImportNotice?>,
        onCancel: @escaping () -> Void,
        onImport: @escaping (_ tracks: [TrackImportPreview], _ title: String, _ author: String, _ coverArtData: Data?) async throws -> Void
    ) {
        self.pending = pending
        self.phase = phase
        _notice = notice
        self.onCancel = onCancel
        self.onImport = onImport
        _title = State(initialValue: pending.suggestedTitle)
        _author = State(initialValue: pending.suggestedAuthor)
        _tracks = State(initialValue: pending.tracks)
    }

    var body: some View {
        NavigationStack {
            Form {
                coverSection

                if wasInterrupted {
                    Section {
                        Label("Import was interrupted. Tap Save to try again.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("importInterrupted")
                    }
                }

                if isBusy {
                    progressSection
                }

                Section("Details") {
                    TextField("Title", text: $title)
                        .textInputAutocapitalization(.words)

                    TextField("Author", text: $author)
                        .textInputAutocapitalization(.words)

                    LabeledContent("Files", value: "\(tracks.count)")
                    LabeledContent("Total length", value: TimeFormatter.durationSummary(seconds: totalDuration))
                }
                .disabled(isBusy)

                if showsCloudMatchHint {
                    Section {
                        Label {
                            Text("Already listened to this before? After adding, open the book and tap the **iCloud** button (top right) to match it with your backup and restore your old progress and moments.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: "icloud.and.arrow.down")
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                tracksSection
            }
            .environment(\.editMode, $editMode)
            .navigationTitle("Import Audiobook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    // Cancel stays live while copying: it runs the view model's cancel at once, which
                    // stops the copy and rolls back. Only the final commit can't be stopped.
                    Button("Cancel") {
                        didRequestCancel = true
                        onCancel()
                        dismiss()
                    }
                    .disabled(phase == .committing)
                    .accessibilityIdentifier("importSheetCancel")
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button(isBusy ? "Importing…" : "Save") {
                        save()
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("importSheetSave")
                }
            }
            .alert("Could Not Import", isPresented: $isShowingError) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
            .fullScreenCover(isPresented: $isShowingCrop) {
                if let image = pendingCropImage {
                    CoverCropView(
                        uiImage: image,
                        onConfirm: { cropped in
                            pickedCoverData = cropped.jpegData(compressionQuality: 0.85)
                            isShowingCrop = false
                            pendingCropImage = nil
                        },
                        onCancel: {
                            isShowingCrop = false
                            pendingCropImage = nil
                        }
                    )
                }
            }
            .onChange(of: selectedCoverItem) { _, item in
                Task { await loadSelectedCover(item) }
            }
        }
        .importNoticeAlert($notice)
        // A swipe would cancel mid-copy without the listener meaning to; Cancel is the way out.
        .interactiveDismissDisabled(isBusy || isSaving)
    }

    // MARK: - Sections

    private var coverSection: some View {
        Section {
            VStack(spacing: 10) {
                PhotosPicker(selection: $selectedCoverItem, matching: .images) {
                    coverImage
                        .frame(width: 160, height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
                        .overlay(alignment: .bottom) {
                            Text("Change Cover")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(.ultraThinMaterial, in: Capsule())
                                .padding(8)
                                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                        }
                }
                .buttonStyle(.plain)
                .disabled(isBusy)
                .accessibilityLabel("Cover")
                .accessibilityHint("Choose a photo for the cover")
                .accessibilityIdentifier("importCoverButton")

                if pickedCoverData != nil {
                    Button("Use Original Cover") {
                        pickedCoverData = nil
                    }
                    .font(.subheadline)
                    .disabled(isBusy)
                    .accessibilityIdentifier("importUseOriginalCover")
                }
            }
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
    }

    @ViewBuilder
    private var coverImage: some View {
        if let data = pickedCoverData ?? pending.coverArtData, let image = UIImage(data: data) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            GeneratedCoverView(title: displayTitle)
        }
    }

    private var progressSection: some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                switch phase {
                case let .copying(fraction, completedTracks, totalTracks):
                    ProgressView(value: min(max(fraction, 0), 1))
                    Text("Importing \(min(completedTracks + 1, totalTracks)) of \(totalTracks)…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                default:
                    ProgressView()
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Finishing…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("importProgress")
        } footer: {
            Text("Keep Unpaged open, or audio playing, until the import finishes.")
        }
    }

    private var tracksSection: some View {
        Section {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { index, track in
                trackRow(track)
                    .accessibilityIdentifier("importTrackRow-\(index)")
            }
            .onMove { source, destination in
                tracks.move(fromOffsets: source, toOffset: destination)
            }
            .onDelete { offsets in
                tracks.remove(atOffsets: offsets)
            }
            .deleteDisabled(isBusy)
            .moveDisabled(isBusy)
        } header: {
            HStack {
                Text("Imported Files")
                Spacer()
                EditButton()
                    .font(.subheadline)
                    .textCase(nil)
                    .disabled(isBusy || tracks.isEmpty)
                    .accessibilityIdentifier("importTracksEdit")
            }
        } footer: {
            if pending.skippedFileCount > 0 {
                Text(pending.skippedFileCount == 1
                     ? "1 file skipped because Unpaged couldn't read it."
                     : "\(pending.skippedFileCount) files skipped because Unpaged couldn't read them.")
                    .accessibilityIdentifier("importSkippedFiles")
            } else if tracks.isEmpty {
                Text("Add at least one file to import.")
            }
        }
    }

    @ViewBuilder
    private func trackRow(_ track: TrackImportPreview) -> some View {
        let names = VStack(alignment: .leading, spacing: 4) {
            Text(track.title)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 3 : 1)
            Text(track.originalFileName)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 2 : 1)
        }
        let duration = Text(TimeFormatter.clockString(seconds: track.duration))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)

        // At accessibility sizes the duration drops under the names so the title keeps the width.
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                names
                duration
            }
        } else {
            HStack {
                names.layoutPriority(1)
                Spacer()
                // A long file name would otherwise squeeze the duration into a vertical column.
                duration
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    // MARK: - State

    private var isBusy: Bool {
        switch phase {
        case .copying, .committing: true
        default: false
        }
    }

    private var isSaving: Bool { saveTask != nil }

    private var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var displayTitle: String { trimmedTitle.isEmpty ? pending.suggestedTitle : trimmedTitle }

    private var canSave: Bool {
        !isBusy && !isSaving && !tracks.isEmpty && !trimmedTitle.isEmpty
    }

    private var totalDuration: Double {
        tracks.reduce(0) { $0 + $1.duration }
    }

    /// Shown only when sync is active and at least one cloud-only own book exists to match against —
    /// this is the fallback path when import couldn't auto-match the files to a backup.
    private var showsCloudMatchHint: Bool {
        IcloudSyncGate.isEnabled()
            && allBooks.contains { $0.isCloudOnlyOrphan }
    }

    // MARK: - Actions

    private func save() {
        guard canSave else { return }
        editMode = .inactive
        wasInterrupted = false
        didRequestCancel = false
        let tracks = tracks
        let title = trimmedTitle
        let author = author.trimmingCharacters(in: .whitespacesAndNewlines)
        // Only picked or embedded art is stored; the generated cover never is.
        let coverArtData = pickedCoverData ?? pending.coverArtData
        saveTask = Task {
            defer { saveTask = nil }
            do {
                // Returns normally after a finished import (the view model clears the sheet) and
                // after the listener's Cancel (dismissal already ran the view model's cancel).
                try await onImport(tracks, title, author, coverArtData)
                if !didRequestCancel { dismiss() }
            } catch LibraryImportError.interrupted {
                // The background-time limit stopped the copy and rolled it back; the sheet stays up.
                wasInterrupted = true
            } catch is CancellationError {
                if !didRequestCancel { wasInterrupted = true }
            } catch {
                errorMessage = error.localizedDescription
                isShowingError = true
            }
        }
    }

    private func loadSelectedCover(_ item: PhotosPickerItem?) async {
        guard let item else { return }
        defer { selectedCoverItem = nil }
        guard let data = try? await item.loadTransferable(type: Data.self),
              let image = UIImage(data: data) else { return }
        pendingCropImage = image
        isShowingCrop = true
    }
}
