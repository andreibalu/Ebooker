//
//  ABSBookDetailView.swift
//  Pageless
//
//  One book on the user's Audiobookshelf server. "Play" adds it as a streaming book (no files
//  written, token-less URLs stored) and starts playback.
//

import SwiftData
import SwiftUI

struct ABSBookDetailView: View {
    let onOpenPlayer: () -> Void
    var account: ABSAccount

    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var viewModel: ABSBookDetailViewModel
    @State private var isDescriptionExpanded = false

    init(item: ABSLibraryItem, progress: ABSMediaProgress?, groupSeriesName: String? = nil, onOpenPlayer: @escaping () -> Void, account: ABSAccount? = nil) {
        self.onOpenPlayer = onOpenPlayer
        self.account = account ?? .shared
        _viewModel = State(initialValue: ABSBookDetailViewModel(item: item, progress: progress, groupSeriesName: groupSeriesName))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                ABSCoverView(
                    itemID: viewModel.summary.id,
                    title: viewModel.metadata.displayTitle,
                    hasCover: viewModel.media.hasCover,
                    cornerRadius: 12,
                    client: account.client
                )
                .frame(maxWidth: 230)
                .shadow(color: .black.opacity(0.12), radius: 18, y: 10)
                .padding(.top, 20)
                .padding(.bottom, 26)

                titleBlock
                    .padding(.bottom, 22)

                actions
                    .padding(.bottom, 26)

                if let description = cleanedDescription {
                    descriptionBlock(description)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 120)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .background(Color.cream.ignoresSafeArea())
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await viewModel.load(account: account, modelContext: modelContext)
            if viewModel.libraryBook != nil {
                await ABSBookmarkSync.shared.reconcile(itemID: viewModel.summary.id)
            }
        }
        .onAppear { viewModel.refreshLibraryBook(modelContext: modelContext) }
        .accessibilityIdentifier("abs.detail")
    }

    // MARK: - Title

    private var titleBlock: some View {
        let metadata = viewModel.metadata
        return VStack(spacing: 8) {
            eyebrow
                .multilineTextAlignment(.center)
            Text(metadata.displayTitle)
                .font(ABSType.display())
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("abs.detail.title")
            if let subtitle = metadata.subtitle?.trimmingCharacters(in: .whitespaces), !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(.subheadline, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let authors = metadata.authors, !authors.isEmpty {
                ForEach(authors) { author in
                    NavigationLink {
                        ABSBookGroupView(libraryID: viewModel.summary.libraryId, kind: "authors", title: author.name,
                                         person: author.id, onOpenPlayer: onOpenPlayer, account: account)
                    } label: {
                        Text(author.name).font(.system(.body, design: .serif)).underline()
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("abs.detail.author")
                }
            } else {
                Text(metadata.displayAuthor).font(.system(.body, design: .serif)).foregroundStyle(.primary)
            }
            let narrators = metadata.narrators ?? metadata.displayNarrator.map { [$0] } ?? []
            ForEach(narrators, id: \.self) { narrator in
                NavigationLink {
                    ABSBookGroupView(libraryID: viewModel.summary.libraryId, kind: "narrators", title: narrator,
                                     person: narrator, onOpenPlayer: onOpenPlayer, account: account)
                } label: {
                    Text("Read by \(narrator)").font(.footnote).underline()
                }
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("abs.detail.narrator")
            }
            let seriesEntries = metadata.series?.entries ?? []
            ForEach(Array(seriesEntries.enumerated()), id: \.offset) { _, entry in
                let label = seriesLabel(for: entry)
                if let seriesID = entry.id, !seriesID.isEmpty, !viewModel.isOffline {
                    // A view destination, like the author and narrator links: this screen is itself pushed by a
                    // view-destination link, and a value push from here lands underneath it.
                    NavigationLink {
                        ABSBookGroupView(libraryID: viewModel.summary.libraryId, kind: "series", title: entry.name,
                                         groupID: seriesID, onOpenPlayer: onOpenPlayer, account: account)
                    } label: {
                        Text(label).font(.footnote).underline()
                    }
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("abs.detail.series")
                } else {
                    Text(label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("abs.detail.series")
                }
            }
            statusLine
                .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
    }

    private func seriesLabel(for entry: ABSSeriesEntry) -> String {
        if let seq = entry.sequence?.trimmingCharacters(in: .whitespacesAndNewlines), !seq.isEmpty {
            return "Book \(seq) · \(entry.name)"
        }
        return entry.name
    }

    /// Duration stays lowercase ("11 hr 32 min") so it never reads as "11H" or "40S"; the word
    /// part is uppercased to match the eyebrow voice.
    private var eyebrowText: String {
        Self.eyebrowText(durationSeconds: viewModel.durationSeconds, chapterCount: viewModel.media.chapterCount)
    }

    /// One line of metadata, but lowercase duration letters get tighter tracking than the
    /// small-caps word part — wide-tracked lowercase reads as spaced-out, not as an eyebrow.
    private var eyebrow: some View {
        let duration = viewModel.durationSeconds > 0 ? Self.durationText(viewModel.durationSeconds) : ""
        let rest = String(eyebrowText.dropFirst(duration.count))
        return Text("\(Text(duration).tracking(0.4))\(Text(rest).tracking(1.2))")
            .font(ABSType.eyebrow())
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(2)
            .accessibilityLabel(eyebrowText.lowercased())
    }

    static func eyebrowText(durationSeconds: Double, chapterCount: Int) -> String {
        var parts: [String] = []
        if durationSeconds > 0 { parts.append(durationText(durationSeconds)) }
        if chapterCount > 0 {
            parts.append((chapterCount == 1 ? "1 chapter" : "\(chapterCount) chapters").uppercased())
        }
        return parts.isEmpty ? "AUDIOBOOKSHELF" : parts.joined(separator: " · ")
    }

    /// "11 hr 32 min", "2 hr", "45 min", "under 1 min".
    static func durationText(_ seconds: Double) -> String {
        guard seconds >= 60 else { return "under 1 min" }
        let totalMinutes = Int(TimeFormatter.sanitizedSeconds(seconds) / 60)
        let hours = totalMinutes / 60
        let minutes = totalMinutes % 60
        switch (hours, minutes) {
        case (0, _): return "\(minutes) min"
        case (_, 0): return "\(hours) hr"
        default: return "\(hours) hr \(minutes) min"
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        let inLibrary = viewModel.libraryBook != nil
        if inLibrary || viewModel.listenedText != nil {
            HStack(spacing: 8) {
                if inLibrary {
                    Label("In your Library", systemImage: "checkmark")
                        .labelStyle(.titleAndIcon)
                        .accessibilityIdentifier("abs.detail.inLibrary")
                }
                if let listened = viewModel.listenedText {
                    if inLibrary { Text("·") }
                    Text(listened)
                        .monospacedDigit()
                        .accessibilityIdentifier("abs.detail.listened")
                }
            }
            .font(.footnote.weight(.medium))
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("abs.detail.status")
        }
    }

    // MARK: - Actions

    private var actions: some View {
        VStack(spacing: 12) {
            Button {
                Task { await play() }
            } label: {
                HStack(spacing: 10) {
                    if viewModel.actionState == .working {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "play.fill").accessibilityHidden(true)
                    }
                    Text(viewModel.primaryActionTitle)
                }
            }
            .buttonStyle(ABSPrimaryButtonStyle())
            .disabled(viewModel.actionState == .working || (viewModel.isOffline && viewModel.libraryBook?.isDownloaded != true))
            .accessibilityIdentifier("abs.detail.play")

            if let book = viewModel.libraryBook {
                // A view destination for the same reason as the series link.
                NavigationLink {
                    AudiobookDetailView(audiobook: book, openPlayer: onOpenPlayer)
                } label: {
                    Label("View in Library", systemImage: "books.vertical")
                }
                .buttonStyle(ABSSecondaryButtonStyle())
                .accessibilityIdentifier("abs.detail.viewInLibrary")
            } else {
                Button {
                    Task {
                        if let book = await viewModel.addToLibrary(account: account, modelContext: modelContext),
                           let itemID = book.absItemID {
                            await ABSBookmarkSync.shared.reconcile(itemID: itemID)
                        }
                    }
                } label: {
                    Text("Add to Library")
                }
                .buttonStyle(ABSSecondaryButtonStyle())
                .disabled(viewModel.actionState == .working || viewModel.isOffline)
                .accessibilityIdentifier("abs.detail.add")
            }

            if let error = viewModel.actionError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("abs.detail.error")
            }

            if let book = viewModel.libraryBook {
                ABSDownloadControls(book: book, isOffline: viewModel.isOffline, client: account.client)
            } else {
                Button("Download") {
                    Task {
                        if let book = await viewModel.addToLibrary(account: account, modelContext: modelContext) {
                            await ABSDownloadManager.shared.start(book, client: account.client)
                            if let itemID = book.absItemID {
                                await ABSBookmarkSync.shared.reconcile(itemID: itemID)
                            }
                        }
                    }
                }
                .buttonStyle(ABSSecondaryButtonStyle())
                .disabled(viewModel.actionState == .working || viewModel.isOffline)
                .accessibilityIdentifier("abs.download.start")
                Text(viewModel.isOffline
                     ? "Connect to your server to add, download, or stream this book."
                     : "Download this book to use recaps and smart moments.")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier(viewModel.isOffline ? "abs.detail.offline" : "abs.ai.downloadRequired")
            }
        }
        .frame(maxWidth: 400)
    }

    private func play() async {
        let wasInLibrary = viewModel.libraryBook != nil
        guard let book = await viewModel.addToLibrary(account: account, modelContext: modelContext) else { return }
        if !wasInLibrary, let itemID = book.absItemID {
            Task { await ABSBookmarkSync.shared.reconcile(itemID: itemID) }
        }
        onOpenPlayer()
        await player.startPlayback(for: book)
    }

    // MARK: - Description

    private var cleanedDescription: String? {
        guard let raw = viewModel.metadata.description else { return nil }
        let text = BookDescriptionFormatting.plainText(fromHTMLFragment: raw)
        return text.isEmpty ? nil : text
    }

    private func descriptionBlock(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ABSSectionHeader(title: "About this book")
            Text(text)
                .font(.system(.body, design: .serif))
                .lineSpacing(3)
                .lineLimit(isDescriptionExpanded ? nil : 5)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if text.count > 280 {
                Button(isDescriptionExpanded ? "Show less" : "Show more") {
                    withAnimation(reduceMotion ? nil : AppMotion.stateChange) {
                        isDescriptionExpanded.toggle()
                    }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .accessibilityIdentifier("abs.detail.descriptionToggle")
            }
        }
    }
}
