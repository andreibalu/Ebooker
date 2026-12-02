//
//  LibriVoxBookRow.swift
//  Pageless
//

import SwiftUI

/// Library status shown as a subtle trailing glyph on LibriVox rows and cards.
/// Priority order: finished > downloaded > inLibrary.
enum LibriVoxLibraryStatus: Int, Comparable, Equatable, Sendable {
    case inLibrary = 1
    case downloaded = 2
    case finished = 3

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    var symbolName: String {
        switch self {
        case .finished: "checkmark.circle.fill"
        case .downloaded: "arrow.down.circle.fill"
        case .inLibrary: "books.vertical.fill"
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .finished: "Finished"
        case .downloaded: "Downloaded"
        case .inLibrary: "In Library"
        }
    }

    var tintColor: Color {
        switch self {
        case .finished: .green
        case .downloaded: .amber
        case .inLibrary: .secondary
        }
    }

    /// Filters in memory (`#Predicate` cannot read private backing fields) to active library
    /// rows carrying a `catalogId`, keeping the highest priority status across duplicates.
    static func statusByCatalogID(from audiobooks: [Audiobook]) -> [String: LibriVoxLibraryStatus] {
        var result: [String: LibriVoxLibraryStatus] = [:]
        for book in audiobooks {
            guard book.isInActiveLibrary,
                  let catalogID = book.catalogId,
                  !catalogID.isEmpty else {
                continue
            }
            let status: LibriVoxLibraryStatus
            if book.isFinished {
                status = .finished
            } else if book.isDownloaded {
                status = .downloaded
            } else {
                status = .inLibrary
            }
            if let existing = result[catalogID] {
                if status > existing { result[catalogID] = status }
            } else {
                result[catalogID] = status
            }
        }
        return result
    }
}

struct LibriVoxStatusBadge: View {
    let status: LibriVoxLibraryStatus
    var size: CGFloat = 15

    var body: some View {
        Image(systemName: status.symbolName)
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(status.tintColor)
            .accessibilityLabel(status.accessibilityLabel)
            .accessibilityIdentifier("librivox.row.status")
    }
}

/// Inline sample play/stop toggle shared by the browse chart rows and the
/// collection list rows. A standalone button so it never triggers row navigation.
struct LibriVoxSampleButton: View {
    let book: LibriVoxBook
    let browseViewModel: BrowseLibriVoxViewModel
    var size: CGFloat = 22

    var body: some View {
        Button {
            if SamplePlayer.shared.isActive(for: book.id) {
                SamplePlayer.shared.stop()
            } else {
                SamplePlayer.shared.beginLoading(bookId: book.id)
                Task {
                    guard let url = await browseViewModel.fetchFirstTrackURL(for: book) else {
                        SamplePlayer.shared.stop()
                        return
                    }
                    guard SamplePlayer.shared.isActive(for: book.id) else { return }
                    SamplePlayer.shared.playSample(bookId: book.id, trackURL: url)
                }
            }
        } label: {
            Group {
                if case .loading(let id) = SamplePlayer.shared.state, id == book.id {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: SamplePlayer.shared.isActive(for: book.id) ? "stop.circle.fill" : "play.circle")
                        .font(.system(size: size))
                        .foregroundStyle(SamplePlayer.shared.isActive(for: book.id) ? .red : .primary)
                }
            }
            .frame(width: size + 8, height: size + 8)
        }
        .buttonStyle(.plain)
        .disabled(!NetworkMonitor.shared.isConnected && !SamplePlayer.shared.isActive(for: book.id))
    }
}

struct LibriVoxBookRow: View {
    let book: LibriVoxBook
    var browseViewModel: BrowseLibriVoxViewModel?
    var libraryStatus: LibriVoxLibraryStatus? = nil

    var body: some View {
        HStack(spacing: 12) {
            coverThumbnail
            info
            Spacer(minLength: 0)
            if let libraryStatus {
                LibriVoxStatusBadge(status: libraryStatus)
            }
            if let browseViewModel {
                LibriVoxSampleButton(book: book, browseViewModel: browseViewModel)
            }
        }
        .padding(.vertical, 6)
    }

    private var coverThumbnail: some View {
        GeneratedCoverView(title: book.title)
            .frame(width: 54, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var info: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(book.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .foregroundStyle(.primary)
            Text(book.authorDisplay)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(book.formattedDuration)
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
    }
}
