//
//  AudiobookCardView.swift
//  Pageless
//

import SwiftData
import SwiftUI

struct AudiobookCardView: View {
    let audiobook: Audiobook
    let isCurrentlyPlaying: Bool
    let isLoadingPlayback: Bool
    /// The book's LibriVox or Audiobookshelf download. The cover's overlay is drawn by the grid
    /// on the card's link (`LibraryDownloadCoverOverlay`); the card shows the caption.
    let downloadState: LibraryDownloadState?

    @Environment(\.modelContext) private var modelContext
    @State private var folderSizeMB: Int?
    @State private var favoriteSaveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                cover

                // Status badge (top trailing of cover)
                if isLoadingPlayback {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.primary)
                        Text("Connecting")
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(10)
                } else if isCurrentlyPlaying {
                    Label("Playing", systemImage: "waveform")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(10)
                } else if audiobook.isFinished {
                    Label("Finished", systemImage: "checkmark")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(10)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("book.finished.\(audiobook.folderName)")
                } else if let last = audiobook.lastPlayedAt {
                    Text(TimeFormatter.relativeDateString(for: last))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(10)
                }

                // iCloud backup assurance (top leading of cover) — self-hides unless sync is active.
                VStack {
                    HStack {
                        ICloudBackupBadge(style: .overlayIcon)
                            .padding(10)
                        Spacer()
                    }
                    Spacer()
                }

                // Favorite heart button (bottom trailing of cover)
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) {
                                let previous = audiobook.isFavorite
                                audiobook.isFavorite.toggle()
                                do { try modelContext.save() }
                                catch {
                                    audiobook.isFavorite = previous
                                    favoriteSaveError = error.localizedDescription
                                }
                            }
                        } label: {
                            Image(systemName: audiobook.isFavorite ? "heart.fill" : "heart")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(audiobook.isFavorite ? Color.red : Color.white)
                                .padding(9)
                                .background(.ultraThinMaterial, in: Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(audiobook.isFavorite ? "Remove favorite" : "Add favorite")
                        .accessibilityIdentifier("book.favorite.\(audiobook.folderName)")
                        .padding(10)
                    }
                }
            }
            // The badges' Spacers would otherwise take any extra height the grid row offers and
            // push the heart below the cover; the download overlay relies on this height too.
            .frame(height: LibraryCardMetrics.coverHeight)

            VStack(alignment: .leading, spacing: 4) {
                Text(audiobook.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .foregroundStyle(.primary)

                Text(audiobook.displayAuthor)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                HStack(spacing: 4) {
                    Image(systemName: "clock")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                    Text(TimeFormatter.durationSummary(seconds: audiobook.totalDuration))
                        .font(.caption2)
                        .foregroundStyle(.secondary)

                    // A finished download goes straight back to the size: "Downloaded" would
                    // truncate beside the duration for the two seconds the entry lingers.
                    if let downloadState, downloadState.phase != .complete {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        LibraryDownloadCaption(state: downloadState)
                    } else if audiobook.isStreamingOnly {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 2) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                            Text("Stream")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityElement(children: .combine)
                    } else if let mb = folderSizeMB {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("\(mb) MB")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if downloadState?.phase == .failed, let message = downloadState?.failureMessage {
                    Text(message)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            // Half-width grid card: past accessibility1 the title fits two or three letters a line.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)

            // A taller neighbour stretches the card; the capsule stays on its bottom edge.
            Spacer(minLength: 0)

            // Custom slim progress capsule
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 4)
                    Capsule()
                        .fill(Color.primary.opacity(0.55))
                        .frame(width: geo.size.width * audiobook.progress, height: 4)
                }
            }
            .frame(height: 4)
        }
        .padding(LibraryCardMetrics.padding)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            Color.cardWhite,
            in: RoundedRectangle(cornerRadius: LibraryCardMetrics.cardCornerRadius, style: .continuous)
        )
        .shadow(color: .black.opacity(0.07), radius: 12, x: 0, y: 4)
        .alert("Could Not Save Favorite", isPresented: Binding(
            get: { favoriteSaveError != nil },
            set: { if !$0 { favoriteSaveError = nil } }
        )) {
            Button("OK", role: .cancel) { favoriteSaveError = nil }
        } message: {
            Text(favoriteSaveError ?? "")
        }
        // Re-measured when a download lands, not only on appear.
        .task(id: audiobook.isDownloaded && (downloadState == nil || downloadState?.phase == .complete)) {
            folderSizeMB = LibraryImportService.folderSizeMB(for: audiobook)
        }
    }

    private var cover: some View {
        // Use a fixed-size container as the layout anchor, then overlay the image.
        // This prevents scaledToFill from inflating the card height via its ideal size.
        Color.clear
            .frame(
                maxWidth: .infinity,
                minHeight: LibraryCardMetrics.coverHeight,
                maxHeight: LibraryCardMetrics.coverHeight
            )
            .overlay {
                Group {
                    if let coverArtData = audiobook.coverArtData,
                       let image = UIImage(data: coverArtData)
                    {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        GeneratedCoverView(title: audiobook.title)
                    }
                }
                .libraryDownloadCoverTreatment(downloadState)
            }
            .clipShape(RoundedRectangle(cornerRadius: LibraryCardMetrics.coverCornerRadius, style: .continuous))
    }

}
