//
//  SettingsDownloadedAudioView.swift
//  Pageless
//
//  Settings → Downloaded audio: which books make up the total on this iPhone. Swipe left on a
//  book to remove it (`BookRemovalPlan`, `.storage`); "Other files" pushes the Other files page.
//

import SwiftData
import SwiftUI

struct SettingsDownloadedAudioView: View {
    var onDismissSheet: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var player: AudioPlayerManager

    @State private var breakdown: DownloadedAudioBreakdown?
    /// The records couldn't be read. Without them every book's bytes would read as Other files, so
    /// no list is shown.
    @State private var loadFailed = false
    /// Grows a little with the text, so the cover never shrinks to a speck beside a large title.
    @ScaledMetric(relativeTo: .subheadline) private var scaledCoverSide: CGFloat = 42
    /// Value snapshots, never live models: a CloudKit delete while this page is open must not
    /// leave a row reading a deleted `Audiobook` (docs/ios/system-surfaces.md).
    @State private var books: [UUID: BookSnapshot] = [:]
    /// Decoded thumbnails kept across reloads by book id, so a foreground rescan neither reads
    /// nor decodes a cover it already has. The page is rebuilt on each push, so a replaced cover
    /// shows on the next visit.
    @State private var thumbnails: [UUID: UIImage] = [:]
    /// Bumped on returning to the foreground; `.task(id:)` cancels a scan still running.
    @State private var reloadToken = 0
    /// The one row whose trash button is showing.
    @State private var openRowID: String?
    @State private var pendingRemoval: PendingRemoval?
    /// Why the last removal didn't finish, shown the way the Other files page shows its failures.
    @State private var failure: String?

    private struct PendingRemoval: Identifiable {
        let bookID: UUID
        let plan: BookRemovalPlan
        var id: UUID { bookID }
    }

    private struct BookSnapshot {
        let title: String
        let author: String
        let sourceTitle: String
        let cover: UIImage?
    }

    var body: some View {
        VStack(spacing: 0) {
            SettingsSheetHeader(
                title: "Downloaded audio",
                titleStyle: .subview,
                backLabel: "Settings",
                onBack: { dismiss() },
                onDone: onDismissSheet
            )
            .padding(.top, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if loadFailed {
                        loadFailure
                            .transition(.opacity)
                    } else if let breakdown {
                        content(breakdown)
                            .transition(.opacity)
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.top, 48)
                            .accessibilityLabel("Counting")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 32)
            }
        }
        .background(Color.cream.ignoresSafeArea())
        .navigationBarBackButtonHidden(true)
        .toolbar(.hidden, for: .navigationBar)
        .settingsInteractiveBackGesture()
        .task(id: reloadToken) { await load() }
        .confirmationDialog(
            pendingRemoval?.plan.title ?? "",
            isPresented: Binding(
                get: { pendingRemoval != nil },
                set: { if !$0 { pendingRemoval = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingRemoval
        ) { removal in
            ForEach(Array(removal.plan.choices.enumerated()), id: \.element.id) { index, choice in
                Button(choice.title, role: .destructive) {
                    perform(choice.action, bookID: removal.bookID)
                }
                .accessibilityIdentifier(index == 0 ? "removal.confirm" : "removal.confirm.\(index)")
            }
            Button("Cancel", role: .cancel) { openRowID = nil }
        } message: { removal in
            Text(removal.plan.message)
        }
        .alert(
            "Couldn't Finish",
            isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(failure ?? "")
        }
        .onChange(of: scenePhase) { _, phase in
            // A background download may have moved on while the app was away.
            if phase == .active { reloadToken += 1 }
        }
    }

    // MARK: - Content

    @ViewBuilder
    private func content(_ breakdown: DownloadedAudioBreakdown) -> some View {
        summary(breakdown)
            .padding(.bottom, 22)

        if !breakdown.rows.isEmpty {
            SettingsCard {
                VStack(spacing: 0) {
                    ForEach(Array(breakdown.rows.enumerated()), id: \.element.id) { index, row in
                        VStack(spacing: 0) {
                            if index > 0 {
                                // Inset to the text column, like a system list.
                                SettingsHairline()
                                    .padding(.leading, DownloadedAudioRow<EmptyView>.textInset(coverSide: coverSide))
                            }
                            rowView(row)
                        }
                        // A removed row folds away while the rows below close the gap.
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                    }
                }
                // One opaque layer, so the card's shadow outlines the card, not each row's fill.
                .background { Rectangle().fill(Color.cardWhite) }
                .clipShape(RoundedRectangle(cornerRadius: SettingsDesign.cardCornerRadius, style: .continuous))
                .compositingGroup()
            }

            Text("Swipe left on a book to remove it from this iPhone.")
                .font(.caption2)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.top, 10)
        }
    }

    private var coverSide: CGFloat { min(scaledCoverSide, 64) }

    /// Shown instead of the list when the library can't be read.
    private var loadFailure: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(SettingsDesign.secondaryLabel)
                    .accessibilityHidden(true)
                Text("Couldn't read your library, so the books on this iPhone aren't listed. Try again.")
                    .font(.footnote)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(SettingsDesign.chipFill, in: RoundedRectangle(cornerRadius: SettingsDesign.innerCardCornerRadius, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("downloadedAudio.loadFailure")
            Button {
                reloadToken += 1
            } label: {
                Text("Try Again")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 22)
                    .padding(.vertical, 12)
                    .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(SettingsPressButtonStyle())
            .accessibilityIdentifier("downloadedAudio.retry")
        }
        .padding(.top, 6)
    }

    private func summary(_ breakdown: DownloadedAudioBreakdown) -> some View {
        let bookCount = breakdown.rows.filter { $0.owner != .other }.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(DownloadedAudioStorage.displayString(bytes: breakdown.totalBytes))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.6)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(.primary)
            Text(summaryCaption(bookCount: bookCount, isEmpty: breakdown.rows.isEmpty))
                .font(.footnote)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .padding(.top, 6)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Total. \(summaryCaption(bookCount: bookCount, isEmpty: breakdown.rows.isEmpty))")
        .accessibilityValue(DownloadedAudioStorage.displayString(bytes: breakdown.totalBytes))
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("downloadedAudio.total")
    }

    private func summaryCaption(bookCount: Int, isEmpty: Bool) -> String {
        if isEmpty {
            return "No audio is stored on this iPhone. Books you import or download appear here."
        }
        switch bookCount {
        case 0: return "On this iPhone"
        case 1: return "On this iPhone · 1 book"
        default: return "On this iPhone · \(bookCount) books"
        }
    }

    @ViewBuilder
    private func rowView(_ row: DownloadedAudioBreakdown.Row) -> some View {
        switch row.owner {
        case .book(let id):
            if let book = books[id] {
                SwipeToDeleteRow(
                    id: id.uuidString,
                    openRowID: $openRowID,
                    actionName: "Remove",
                    deleteIdentifier: "downloadedAudio.delete.\(book.title)",
                    onDelete: { requestRemoval(of: id) }
                ) {
                    DownloadedAudioRow(
                        title: book.title,
                        detail: detail(for: book, isDownloading: row.isDownloading),
                        bytes: row.bytes,
                        identifier: "downloadedAudio.row.\(book.title)",
                        coverSide: coverSide
                    ) {
                        if let cover = book.cover {
                            Image(uiImage: cover).resizable().scaledToFill()
                        } else {
                            GeneratedCoverView(title: book.title)
                        }
                    }
                    .accessibilityAction(named: "Remove") { requestRemoval(of: id) }
                }
            }
        case .other:
            NavigationLink(value: SettingsDestination.otherFiles) {
                DownloadedAudioRow(
                    title: "Other files",
                    detail: "Not part of a book in your library",
                    bytes: row.bytes,
                    identifier: "downloadedAudio.other",
                    coverSide: coverSide,
                    showsChevron: true,
                    traits: .isButton
                ) {
                    ZStack {
                        SettingsDesign.chipFill
                        Image(systemName: "doc")
                            .font(.body.weight(.medium))
                            .foregroundStyle(SettingsDesign.secondaryLabel)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private func detail(for book: BookSnapshot, isDownloading: Bool) -> String {
        var parts: [String] = []
        let author = book.author.trimmingCharacters(in: .whitespacesAndNewlines)
        if !author.isEmpty { parts.append(author) }
        parts.append(book.sourceTitle)
        if isDownloading { parts.append("Downloading") }
        return parts.joined(separator: " · ")
    }

    // MARK: - Removing

    /// Builds the plan from the live record at the moment of asking, so its copy matches the
    /// book's state now (a download that just finished, a sync state that moved on).
    private func requestRemoval(of id: UUID) {
        guard let book = liveBook(id) else {
            openRowID = nil
            reloadToken += 1
            return
        }
        pendingRemoval = PendingRemoval(
            bookID: id,
            plan: BookRemovalPlan.make(for: book, context: .storage, modelContext: modelContext)
        )
    }

    private func perform(_ action: BookRemovalPlan.Action, bookID: UUID) {
        pendingRemoval = nil
        openRowID = nil
        guard let book = liveBook(bookID) else { reloadToken += 1; return }
        // Audiobookshelf reports a file error through `storageError` rather than throwing, so a
        // message that appears during this removal is this removal's.
        let storageErrorBefore = ABSDownloadManager.shared.storageError
        Task {
            do {
                try await BookRemovalExecutor.perform(action, book: book, player: player, modelContext: modelContext)
                let storageError = ABSDownloadManager.shared.storageError
                if let storageError, storageError != storageErrorBefore { failure = storageError }
            } catch {
                // The row stays: the rescan below finds its bytes still there.
                failure = error.localizedDescription
            }
            reloadToken += 1
        }
    }

    private func liveBook(_ id: UUID) -> Audiobook? {
        let descriptor = FetchDescriptor<Audiobook>(predicate: #Predicate { $0.id == id })
        guard let book = try? modelContext.fetch(descriptor).first, !book.isDeleted else { return nil }
        return book
    }

    // MARK: - Loading

    /// One scan off the main actor, then one fetch to name the folders. Books are looked up by
    /// id so a row whose book vanished between the two folds into nothing rather than a blank.
    private func load() async {
        let usage = await DownloadedAudioStorage.scan()
        guard !Task.isCancelled else { return }
        let all: [Audiobook]
        do { all = try modelContext.fetch(FetchDescriptor<Audiobook>()) } catch {
            withAnimation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion)) {
                breakdown = nil
                loadFailed = true
            }
            return
        }
        let refs = all.map {
            DownloadedAudioBreakdown.BookRef(id: $0.id, folderName: $0.folderName, isInActiveLibrary: $0.isInActiveLibrary)
        }
        let result = DownloadedAudioBreakdown.attribute(usage, books: refs)
        // Snapshot only the books that own a row. Cover bytes are read here, on the main actor,
        // and decoded off it, like Spotlight's thumbnails.
        let owners = Set(result.rows.compactMap { row -> UUID? in
            if case .book(let id) = row.owner { return id } else { return nil }
        })
        var lookup: [UUID: BookSnapshot] = [:]
        var toDecode: [UUID: Data] = [:]
        for book in all where owners.contains(book.id) && lookup[book.id] == nil {
            lookup[book.id] = BookSnapshot(
                title: book.title,
                author: book.author,
                sourceTitle: LibrarySourceFilter.source(of: book).title,
                cover: nil
            )
            // `coverArtData` is external storage: reading it loads the file, so only on a miss.
            if thumbnails[book.id] == nil, let data = book.coverArtData { toDecode[book.id] = data }
        }
        let decoded = await Self.decodeThumbnails(toDecode)
        guard !Task.isCancelled else { return }
        var kept: [UUID: UIImage] = [:]
        for id in lookup.keys {
            if let image = thumbnails[id] ?? decoded[id] { kept[id] = image }
        }
        thumbnails = kept
        for (id, image) in kept {
            guard let snapshot = lookup[id] else { continue }
            lookup[id] = BookSnapshot(
                title: snapshot.title,
                author: snapshot.author,
                sourceTitle: snapshot.sourceTitle,
                cover: image
            )
        }
        books = lookup
        withAnimation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion)) {
            loadFailed = false
            breakdown = result
        }
    }
}

extension SettingsDownloadedAudioView {
    /// Full-size cover decodes cost tens of milliseconds each; keep them off the main actor.
    @concurrent
    private static func decodeThumbnails(_ covers: [UUID: Data]) async -> [UUID: UIImage] {
        var result: [UUID: UIImage] = [:]
        for (key, data) in covers {
            if let image = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 192, height: 192)) {
                result[key] = image
            }
        }
        return result
    }
}

/// Cover, title, one line of detail and the size, the way iPhone Storage lists apps. The Other
/// files page adds a status line ("In use") and a chevron on rows that navigate.
struct DownloadedAudioRow<Cover: View>: View {
    let title: String
    let detail: String
    let bytes: Int64
    let identifier: String
    let coverSide: CGFloat
    /// A short state under the detail, also read out after the size.
    var status: String? = nil
    var showsChevron = false
    var traits: AccessibilityTraits = []
    @ViewBuilder var cover: Cover

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static var horizontalPadding: CGFloat { 14 }
    private static var spacing: CGFloat { 14 }

    /// Where the text column starts, so separators line up with it at every text size.
    static func textInset(coverSide: CGFloat) -> CGFloat {
        horizontalPadding + coverSide + spacing
    }

    var body: some View {
        let stacked = dynamicTypeSize.isAccessibilitySize
        HStack(alignment: stacked ? .top : .center, spacing: Self.spacing) {
            cover
                .frame(width: coverSide, height: coverSide)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(SettingsDesign.separator, lineWidth: SettingsDesign.hairline)
                }
                .accessibilityHidden(true)

            if stacked {
                VStack(alignment: .leading, spacing: 4) {
                    labels
                    // Stacked in a narrow column at 320 pt: let the figure shrink, not overflow.
                    sizeText
                        .minimumScaleFactor(0.75)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                labels
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(1)
                size
            }
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(SettingsDesign.tertiaryLabel)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityValue(
            [DownloadedAudioStorage.displayString(bytes: bytes), status].compactMap { $0 }.joined(separator: ", ")
        )
        .accessibilityAddTraits(traits)
        .accessibilityIdentifier(identifier)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 5 : 2)
            Text(detail)
                .font(.caption)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
            if let status {
                Text(status)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? 4 : 2)
            }
        }
    }

    private var size: some View {
        sizeText.fixedSize()
    }

    private var sizeText: some View {
        Text(DownloadedAudioStorage.displayString(bytes: bytes))
            .font(.subheadline)
            .monospacedDigit()
            .foregroundStyle(SettingsDesign.secondaryLabel)
            .lineLimit(1)
    }
}
