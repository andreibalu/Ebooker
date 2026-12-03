//
//  LibrarySearchView.swift
//  Pageless
//

import SwiftData
import SwiftUI

/// The library's search sheet: one stack and one search field, with a Books | Moments scope under
/// it. The query carries across scopes. Every way this sheet opens the player goes through
/// `onOpenPlayer`, which the presenter defers until the sheet has closed.
struct LibrarySearchView: View {
    let onOpenPlayer: () -> Void

    @Environment(\.dismiss) private var dismiss
    @AppStorage(LibrarySettingsKey.searchScope) private var scopeRaw = LibrarySearchScope.books.rawValue
    @State private var query = ""
    /// One moment to show alone in the Moments scope: a link or Spotlight tap to a moment whose
    /// book the Library hides (archived). Typing or switching scope drops it. The stored scope
    /// preference is left alone.
    @State private var focusedMomentID: UUID?
    @FocusState private var searchFocused: Bool

    init(focusMomentID: UUID? = nil, onOpenPlayer: @escaping () -> Void) {
        self.onOpenPlayer = onOpenPlayer
        _focusedMomentID = State(initialValue: focusMomentID)
    }

    private var scope: LibrarySearchScope {
        if focusedMomentID != nil { return .moments }
        return LibrarySearchScope(rawValue: scopeRaw) ?? .books
    }

    private var scopeSelection: Binding<String> {
        Binding(
            get: { scope.rawValue },
            set: { newValue in
                focusedMomentID = nil
                scopeRaw = newValue
            }
        )
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Search in", selection: scopeSelection) {
                    Text("Books").tag(LibrarySearchScope.books.rawValue)
                        .accessibilityIdentifier("librarySearch.scope.books")
                    Text("Moments").tag(LibrarySearchScope.moments.rawValue)
                        .accessibilityIdentifier("librarySearch.scope.moments")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                // A two-segment control: past xxxLarge the labels truncate rather than help.
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

                switch scope {
                case .books:
                    BookSearchResults(query: query, onOpenPlayer: onOpenPlayer)
                case .moments:
                    MomentSearchResults(query: query, onOpenPlayer: onOpenPlayer,
                                        focusMomentID: focusedMomentID) { focusedMomentID = nil }
                }
            }
            .background(Color.cream.ignoresSafeArea())
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: scope == .books ? "Search books" : "Search saved moments"
            )
            .searchFocused($searchFocused)
            // A focused moment is the content: the keyboard would cover it.
            .task { searchFocused = focusedMomentID == nil }
            .onChange(of: query) { _, newValue in
                if !newValue.isEmpty { focusedMomentID = nil }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("momentSearch.done")
                }
            }
            .navigationDestination(for: LibraryBookRoute.self) { route in
                AudiobookDetailView(audiobook: route.book, openPlayer: onOpenPlayer)
            }
        }
    }
}

/// Pushes a book's detail screen by value, so the screen stays when the book leaves the list or
/// grid that pushed it (a filter, a search result).
struct LibraryBookRoute: Hashable {
    let book: Audiobook
}

/// Books matching the query among the books the Library tab shows.
private struct BookSearchResults: View {
    let query: String
    let onOpenPlayer: () -> Void

    @Query private var audiobooks: [Audiobook]
    @Environment(LibriVoxDownloadManager.self) private var downloadManager
    @State private var network = NetworkMonitor.shared

    private var visibleBooks: [Audiobook] {
        LibraryBookVisibility.visibleBooks(in: audiobooks) { book in
            book.catalogId.flatMap(downloadManager.entry(for:))
        }
    }

    var body: some View {
        let books = visibleBooks
        let isEmptyQuery = MomentSearch.words(query).isEmpty
        let results = LibrarySearch.results(query: query, in: books)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                if books.isEmpty {
                    ContentUnavailableView(
                        "No Books Yet",
                        systemImage: "books.vertical",
                        description: Text("Import an audiobook or add one from Shelves to find it here.")
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("librarySearch.empty")
                } else if results.isEmpty && !isEmptyQuery {
                    ContentUnavailableView(
                        "No Matching Books",
                        systemImage: "magnifyingglass",
                        description: Text("Try another title, author, series, or list.")
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("librarySearch.noResults")
                } else {
                    if isEmptyQuery && !results.isEmpty {
                        Text("Recent").font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("librarySearch.recent")
                    }
                    ForEach(results) { book in
                        BookSearchRow(
                            book: book,
                            query: query,
                            unavailableReason: BookPlayAvailability.streamingReason(
                                book, trackIndex: book.currentTrackIndex, isConnected: network.isConnected
                            ),
                            onOpenPlayer: onOpenPlayer
                        )
                    }
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
    }
}

private struct BookSearchRow: View {
    let book: Audiobook
    let query: String
    let unavailableReason: String?
    let onOpenPlayer: () -> Void

    @EnvironmentObject private var player: AudioPlayerManager
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// At accessibility sizes the row gives the text the whole width: no cover, Play below. Beside
    /// them the title shrinks to a few letters.
    private var stacksVertically: Bool { dynamicTypeSize.isAccessibilitySize }

    var body: some View {
        let layout = stacksVertically
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        layout {
            NavigationLink(value: LibraryBookRoute(book: book)) {
                HStack(spacing: 12) {
                    if !stacksVertically {
                        SearchBookCover(book: book)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(MomentSearch.highlighted(book.title, query: query))
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(stacksVertically ? nil : 2)
                        if !book.author.isEmpty {
                            Text(MomentSearch.highlighted(book.author, query: query))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(stacksVertically ? nil : 1)
                        }
                        if let series = BookSeriesLabel.text(for: book) {
                            Text(MomentSearch.highlighted(series, query: query))
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(stacksVertically ? nil : 1)
                        }
                        HStack(spacing: 6) {
                            statusPill
                            availabilityGlyph
                        }
                        if let unavailableReason {
                            Text(unavailableReason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("librarySearch.row.\(book.title)")

            Button {
                play()
            } label: {
                Image(systemName: "play.circle.fill")
                    .font(.title2)
                    .foregroundStyle(unavailableReason == nil ? Color.primary : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(unavailableReason != nil)
            .accessibilityLabel("Play \(book.title)")
            .accessibilityHint(unavailableReason ?? "")
            .accessibilityIdentifier("librarySearch.play.\(book.title)")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Mirrors the detail screen's Play: a stream shows the player while it loads, local audio
    /// opens it once playback started.
    private func play() {
        if book.isStreamingOnly { onOpenPlayer() }
        Task {
            #if DEBUG
            // `-e2e-search-play-delay <seconds>` holds playback start, so a test can close the
            // sheet before it finishes, as a slow load does.
            if let delay = E2EFixtures.argument("-e2e-search-play-delay").flatMap(Double.init) {
                try? await Task.sleep(for: .seconds(delay))
            }
            #endif
            await player.startPlayback(for: book)
            if !book.isStreamingOnly { onOpenPlayer() }
        }
    }

    @ViewBuilder
    private var statusPill: some View {
        let text: String = switch book.listeningStatus {
        case .finished: "Finished"
        case .inProgress: "\(TimeFormatter.percentValue(book.progress))%"
        case .notStarted: "Not Started"
        }
        Text(text)
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Color.primary.opacity(book.listeningStatus == .finished ? 0.14 : 0.07), in: Capsule())
    }

    @ViewBuilder
    private var availabilityGlyph: some View {
        if book.isDownloaded {
            Image(systemName: "arrow.down.circle.fill")
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityLabel("Downloaded")
        } else if book.isStreamingOnly {
            Image(systemName: "antenna.radiowaves.left.and.right")
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityLabel("Streaming")
        }
    }
}

/// "Series name · Book 2.5", or nil when the book has no series.
enum BookSeriesLabel {
    static func text(for book: Audiobook) -> String? {
        guard let name = book.seriesName, !name.isEmpty else { return nil }
        guard let sequence = book.seriesSequence, !sequence.isEmpty else { return name }
        return "\(name) · Book \(sequence)"
    }
}
