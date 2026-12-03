import SwiftData
import SwiftUI

/// Stand-alone moment search: its own stack, field and Done button around `MomentSearchResults`.
/// The library's search sheet (`LibrarySearchView`) hosts the same results under its Moments scope.
struct MomentSearchView: View {
    let onOpenPlayer: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @FocusState private var searchFocused: Bool

    var body: some View {
        NavigationStack {
            MomentSearchResults(query: query, onOpenPlayer: onOpenPlayer)
                .navigationTitle("Search Moments")
                .navigationBarTitleDisplayMode(.inline)
                .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search saved moments")
                .searchFocused($searchFocused)
                .task { searchFocused = true }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done") { dismiss() }.accessibilityIdentifier("momentSearch.done")
                    }
                }
        }
    }
}

/// Moment search results for a query, with no stack or search field of its own.
struct MomentSearchResults: View {
    let query: String
    let onOpenPlayer: () -> Void
    /// Shows only this moment, with a way back to all of them (`onClearFocus`).
    var focusMomentID: UUID? = nil
    var onClearFocus: () -> Void = {}
    @Query(sort: \Moment.createdAt, order: .reverse) private var moments: [Moment]
    @State private var network = NetworkMonitor.shared

    private var results: [Moment] {
        if let focusMomentID {
            return moments.filter { $0.id == focusMomentID && $0.audiobook != nil }
        }
        let words = MomentSearch.words(query)
        if words.isEmpty { return Array(moments.filter { $0.audiobook != nil }.prefix(30)) }
        return moments.compactMap { moment -> (Moment, Int)? in
            MomentSearch.score(moment, words: words).map { (moment, $0) }
        }.sorted {
            $0.1 == $1.1 ? $0.0.createdAt > $1.0.createdAt : $0.1 > $1.1
        }.map { $0.0 }
    }

    /// Ranked results grouped by book in one pass, books in order of their best result.
    private func grouped(_ results: [Moment]) -> [(book: Audiobook, moments: [Moment])] {
        var groups: [(book: Audiobook, moments: [Moment])] = []
        var indexByBook: [UUID: Int] = [:]
        for moment in results {
            guard let book = moment.audiobook else { continue }
            if let index = indexByBook[book.id] {
                groups[index].moments.append(moment)
            } else {
                indexByBook[book.id] = groups.count
                groups.append((book, [moment]))
            }
        }
        return groups
    }

    var body: some View {
        ScrollView {
            let results = self.results
            LazyVStack(alignment: .leading, spacing: 16) {
                if results.isEmpty {
                    ContentUnavailableView(
                        moments.isEmpty ? "No Saved Moments" : "No Matching Moments",
                        systemImage: "magnifyingglass",
                        description: Text(moments.isEmpty
                            ? "Save a moment while listening to find it here across all your books."
                            : "Try another name, quote, character, or book.")
                    )
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier(moments.isEmpty ? "momentSearch.empty" : "momentSearch.noResults")
                } else {
                    if focusMomentID != nil {
                        HStack {
                            Text("Saved Moment").font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                                .layoutPriority(1)
                            Spacer(minLength: 8)
                            Button("Show All", action: onClearFocus)
                                .font(.subheadline)
                                .accessibilityIdentifier("momentSearch.showAll")
                        }
                        // `.contain` keeps Show All its own element; without it the header's id
                        // lands on the button too and `momentSearch.showAll` is unreachable.
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("momentSearch.focused")
                    } else if MomentSearch.words(query).isEmpty {
                        Text("Recent Moments").font(.subheadline.weight(.semibold))
                            .accessibilityIdentifier("momentSearch.recent")
                    }
                    ForEach(grouped(results), id: \.book.id) { book, bookMoments in
                        HStack(spacing: 10) {
                            cover(book).frame(width: 40, height: 48).clipShape(RoundedRectangle(cornerRadius: 5))
                            VStack(alignment: .leading) {
                                Text(MomentSearch.highlighted(book.title, query: query)).font(.headline)
                                if !book.author.isEmpty {
                                    Text(MomentSearch.highlighted(book.author, query: query)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        ForEach(bookMoments) { moment in
                            MomentRow(audiobook: book, moment: moment, openPlayer: onOpenPlayer,
                                      onDelete: {}, searchQuery: query,
                                      unavailableReason: unavailableReason(book, moment: moment))
                        }
                    }
                }
            }.padding(20)
        }
        .background(Color.cream.ignoresSafeArea())
    }

    private func unavailableReason(_ book: Audiobook, moment: Moment) -> String? {
        if book.isArchived { return "Book has been removed from the library" }
        if book.isCloudOnlyOrphan { return "Audio is not on this iPhone" }
        if !book.sortedTracks.indices.contains(moment.trackIndex) { return "Track unavailable" }
        // Synced rows can claim local audio before orphan detection checks this device's files.
        if book.isDownloaded {
            let file = try? LibraryImportService.fileURL(for: book.sortedTracks[moment.trackIndex], in: book)
            if !(file.map { FileManager.default.fileExists(atPath: $0.path) } ?? false) {
                return "Audio is not on this iPhone"
            }
        }
        return BookPlayAvailability.streamingReason(book, trackIndex: moment.trackIndex,
                                                    isConnected: network.isConnected)
    }

    private func cover(_ book: Audiobook) -> some View {
        SearchBookCover(book: book)
    }
}

/// Why a streaming book can't play right now, or nil. Shared by moment and book search rows.
@MainActor
enum BookPlayAvailability {
    static func streamingReason(_ book: Audiobook, trackIndex: Int, isConnected: Bool) -> String? {
        guard book.isStreamingOnly else { return nil }
        if !isConnected { return "Connect to the internet to stream" }
        if book.isAudiobookshelfBook {
            guard let server = ABSAccount.shared.summary?.baseURL else { return "Connect your Audiobookshelf server to play" }
            let tracks = book.sortedTracks
            let stored = tracks.indices.contains(trackIndex) ? tracks[trackIndex].remoteURLString ?? "" : ""
            if !AudiobookshelfClient.isSameOrigin(stored, base: server) { return "Connect to this book's Audiobookshelf server" }
        }
        return nil
    }
}

/// A book's cover for search rows, falling back to the generated cover.
struct SearchBookCover: View {
    let book: Audiobook

    var body: some View {
        if let data = book.coverArtData, let image = UIImage(data: data) {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            GeneratedCoverView(title: book.title)
        }
    }
}
