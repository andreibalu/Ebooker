//
//  SettingsDownloadedAudioView.swift
//  Pageless
//
//  Settings → Downloaded audio: which books make up the total on this iPhone. Read-only;
//  removing a download stays on the book itself (press and hold it in the Library).
//

import SwiftData
import SwiftUI

struct SettingsDownloadedAudioView: View {
    var onDismissSheet: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var breakdown: DownloadedAudioBreakdown?
    /// Grows a little with the text, so the cover never shrinks to a speck beside a large title.
    @ScaledMetric(relativeTo: .subheadline) private var scaledCoverSide: CGFloat = 42
    /// Value snapshots, never live models: a CloudKit delete while this page is open must not
    /// leave a row reading a deleted `Audiobook` (docs/ios/system-surfaces.md).
    @State private var books: [UUID: BookSnapshot] = [:]
    /// Decoded thumbnails kept across reloads, keyed by book id and cover byte count, so a
    /// foreground rescan decodes nothing that hasn't changed.
    @State private var thumbnails: [ThumbnailKey: UIImage] = [:]
    /// Bumped on returning to the foreground; `.task(id:)` cancels a scan still running.
    @State private var reloadToken = 0

    nonisolated private struct ThumbnailKey: Hashable, Sendable {
        let id: UUID
        let byteCount: Int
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
                    if let breakdown {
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
                        if index > 0 {
                            // Inset to the text column, like a system list.
                            SettingsHairline()
                                .padding(.leading, DownloadedAudioRow<EmptyView>.textInset(coverSide: coverSide))
                        }
                        rowView(row)
                    }
                }
            }

            Text("Sizes are what each book's audio takes up on this iPhone. To free space, press and hold a book in your Library.")
                .font(.caption2)
                .foregroundStyle(SettingsDesign.secondaryLabel)
                .lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 4)
                .padding(.top, 10)
        }
    }

    private var coverSide: CGFloat { min(scaledCoverSide, 64) }

    private func summary(_ breakdown: DownloadedAudioBreakdown) -> some View {
        let bookCount = breakdown.rows.filter { $0.owner != .other }.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(DownloadedAudioStorage.displayString(bytes: breakdown.totalBytes))
                .font(.largeTitle.weight(.bold))
                .tracking(-0.6)
                .monospacedDigit()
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
            }
        case .other:
            DownloadedAudioRow(
                title: "Other files",
                detail: "Not part of a book in your library",
                bytes: row.bytes,
                identifier: "downloadedAudio.other",
                coverSide: coverSide
            ) {
                ZStack {
                    SettingsDesign.chipFill
                    Image(systemName: "doc")
                        .font(.body.weight(.medium))
                        .foregroundStyle(SettingsDesign.secondaryLabel)
                }
            }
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

    // MARK: - Loading

    /// One scan off the main actor, then one fetch to name the folders. Books are looked up by
    /// id so a row whose book vanished between the two folds into nothing rather than a blank.
    private func load() async {
        let usage = await DownloadedAudioStorage.scan()
        guard !Task.isCancelled else { return }
        let all = (try? modelContext.fetch(FetchDescriptor<Audiobook>())) ?? []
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
        var coverKeys: [UUID: ThumbnailKey] = [:]
        var toDecode: [ThumbnailKey: Data] = [:]
        for book in all where owners.contains(book.id) && lookup[book.id] == nil {
            lookup[book.id] = BookSnapshot(
                title: book.title,
                author: book.author,
                sourceTitle: LibrarySourceFilter.source(of: book).title,
                cover: nil
            )
            if let data = book.coverArtData {
                let key = ThumbnailKey(id: book.id, byteCount: data.count)
                coverKeys[book.id] = key
                if thumbnails[key] == nil { toDecode[key] = data }
            }
        }
        let decoded = await Self.decodeThumbnails(toDecode)
        guard !Task.isCancelled else { return }
        var kept: [ThumbnailKey: UIImage] = [:]
        for key in coverKeys.values {
            if let image = thumbnails[key] ?? decoded[key] { kept[key] = image }
        }
        thumbnails = kept
        for (id, key) in coverKeys {
            guard let snapshot = lookup[id], let image = kept[key] else { continue }
            lookup[id] = BookSnapshot(
                title: snapshot.title,
                author: snapshot.author,
                sourceTitle: snapshot.sourceTitle,
                cover: image
            )
        }
        books = lookup
        withAnimation(AppMotion.stateChangeAnimation(reduceMotion: reduceMotion)) {
            breakdown = result
        }
    }
}

extension SettingsDownloadedAudioView {
    /// Full-size cover decodes cost tens of milliseconds each; keep them off the main actor.
    @concurrent
    private static func decodeThumbnails(_ covers: [ThumbnailKey: Data]) async -> [ThumbnailKey: UIImage] {
        var result: [ThumbnailKey: UIImage] = [:]
        for (key, data) in covers {
            if let image = UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 192, height: 192)) {
                result[key] = image
            }
        }
        return result
    }
}

/// Cover, title, one line of detail and the size, the way iPhone Storage lists apps.
private struct DownloadedAudioRow<Cover: View>: View {
    let title: String
    let detail: String
    let bytes: Int64
    let identifier: String
    let coverSide: CGFloat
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
        }
        .padding(.horizontal, Self.horizontalPadding)
        .padding(.vertical, 11)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityValue(DownloadedAudioStorage.displayString(bytes: bytes))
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
