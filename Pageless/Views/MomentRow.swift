//
//  MomentRow.swift
//  Pageless
//

import SwiftData
import SwiftUI
import UIKit

struct MomentRow: View {
    let audiobook: Audiobook
    let moment: Moment
    let openPlayer: () -> Void
    let onDelete: () -> Void
    var searchQuery: String? = nil
    var unavailableReason: String? = nil

    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var player: AudioPlayerManager
    @State private var isEditing = false
    @State private var editNameInput = ""
    @State private var editNoteInput = ""
    @State private var editCategories: [MomentCategory] = []
    @State private var editQuoteLine: String? = nil
    @State private var editCharacters: [String] = []
    @State private var editMood: MomentMood? = nil
    @State private var dragOffset: CGFloat = 0
    @State private var isDraggingSwipe = false
    @State private var swipeBaseOffset: CGFloat = 0
    @State private var containerWidth: CGFloat = 0
    @State private var isCommittingDelete = false

    /// Width of the exposed delete action (Mail-style).
    private let revealWidth: CGFloat = 82
    private let springOpen = Animation.spring(response: 0.38, dampingFraction: 0.86)
    private let springClose = Animation.spring(response: 0.4, dampingFraction: 0.88)

    private var effectiveWidth: CGFloat {
        max(containerWidth, 320)
    }

    @ViewBuilder
    var body: some View {
        if let searchQuery {
            Button {
                Task {
                    await player.playTrack(at: moment.trackIndex, in: audiobook, time: moment.time)
                    openPlayer()
                }
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: "flag.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        highlighted(moment.label, query: searchQuery).font(.subheadline)
                        Text("\(TimeFormatter.clockString(seconds: moment.time)) · \(trackTitle)")
                            .font(.caption).foregroundStyle(.secondary)
                        if let note = moment.notes, !note.isEmpty {
                            highlighted(note, query: searchQuery).font(.caption).lineLimit(2)
                        }
                        if let quote = moment.quoteLine, !quote.isEmpty {
                            highlighted(quote, query: searchQuery).font(.caption).lineLimit(2)
                        }
                        if !moment.characters.isEmpty {
                            highlighted(moment.characters.joined(separator: ", "), query: searchQuery).font(.caption)
                        }
                        let metadata = (moment.categories.map(\.displayName) + [moment.mood?.displayName].compactMap { $0 })
                        if !metadata.isEmpty {
                            highlighted(metadata.joined(separator: " · "), query: searchQuery).font(.caption)
                        }
                        if let snippet = MomentSearch.transcriptSnippet(for: moment, query: searchQuery) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Image(systemName: "waveform")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .accessibilityHidden(true)
                                highlighted(snippet, query: searchQuery)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Transcript: \(snippet)")
                            .accessibilityIdentifier("momentSearch.snippet.\(moment.label)")
                        }
                        if let unavailableReason {
                            Text(unavailableReason).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "play.circle").font(.title3).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)
                .padding(.horizontal, 16).padding(.vertical, 14)
                .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16))
            }
            .buttonStyle(.plain)
            .disabled(unavailableReason != nil)
            .accessibilityIdentifier("momentSearch.row.\(moment.label)")
        } else {
            editableBody
        }
    }

    private var trackTitle: String {
        let tracks = audiobook.sortedTracks
        guard tracks.indices.contains(moment.trackIndex) else { return "Track unavailable" }
        return tracks[moment.trackIndex].displayTitle
    }

    /// Cheap on purpose: the sheet's body re-runs on every keystroke. It captures the draft strings
    /// and identifiers; the cover and chapter are resolved only when the user shares.
    private var editShareCard: MomentQuoteCardImage {
        MomentQuoteCardImage(
            moment: moment,
            container: modelContext.container,
            draft: MomentQuoteCardDraft(label: editNameInput, note: editNoteInput, quoteLine: editQuoteLine),
            bookTitle: audiobook.title
        )
    }

    private var formattedQuoteLine: String? {
        MomentQuoteText.decorated(moment.quoteLine)
    }

    private var metadataChipLabels: [String] {
        moment.categories.map(\.displayName) + moment.characters
    }

    private var hasMetadataStrip: Bool {
        moment.mood != nil || !metadataChipLabels.isEmpty || moment.aiGeneratedName
    }

    /// One line, never truncated mid-chip: `ViewThatFits` tries all the chips (up to three), then one
    /// fewer, down to none, and the chips that don't fit fold into the "+N" count. The mood pill
    /// is in every variant, so it keeps priority. The last variant (no chips) can shrink: a long mood
    /// pill truncates before "+N" or the sparkles do, so the strip never outgrows a narrow row.
    private var metadataStrip: some View {
        let allChips = metadataChipLabels
        let maxVisible = min(3, allChips.count)
        return ViewThatFits(in: .horizontal) {
            ForEach(Array(stride(from: maxVisible, through: 0, by: -1)), id: \.self) { visibleCount in
                metadataStripRow(
                    visibleChips: Array(allChips.prefix(visibleCount)),
                    overflowCount: allChips.count - visibleCount,
                    compressible: visibleCount == 0
                )
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(metadataAccessibilityLabel)
        .accessibilityIdentifier("moment.meta.\(moment.label)")
    }

    private var metadataAccessibilityLabel: String {
        var parts = [moment.mood?.displayName].compactMap { $0 } + metadataChipLabels
        if moment.aiGeneratedName { parts.append("AI generated") }
        return parts.joined(separator: ", ")
    }

    private func metadataStripRow(visibleChips: [String], overflowCount: Int, compressible: Bool) -> some View {
        HStack(spacing: 4) {
            if let mood = moment.mood {
                Text(mood.displayName)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.amber.opacity(0.18), in: Capsule())
            }

            // Offsets, not the text: a category and a character can share a name.
            ForEach(Array(visibleChips.enumerated()), id: \.offset) { _, chip in
                Text(chip)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }

            if overflowCount > 0 {
                Text("+\(overflowCount)")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .layoutPriority(1)
            }

            if moment.aiGeneratedName {
                Image(systemName: "sparkles")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .layoutPriority(1)
            }
        }
        // Natural width, so ViewThatFits can tell when a variant doesn't fit. The last variant
        // keeps the HStack flexible instead, so its mood pill can truncate.
        .fixedSize(horizontal: !compressible, vertical: false)
    }

    private func highlighted(_ value: String, query: String) -> Text {
        Text(MomentSearch.highlighted(value, query: query))
    }

    private var editableBody: some View {
        ZStack(alignment: .trailing) {
            deleteActionBackground

            rowForeground
                .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(alignment: .leading) {
                    if moment.isPinned {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.primary.opacity(0.45))
                            .frame(width: 3)
                    }
                }
                .offset(x: dragOffset)
                .gesture(swipeGesture)
                .onTapGesture {
                    guard !isCommittingDelete else { return }
                    if isRevealed {
                        withAnimation(springClose) {
                            dragOffset = 0
                        }
                    } else {
                        editNameInput = moment.label
                        editNoteInput = moment.notes ?? ""
                        editCategories = moment.categories
                        editQuoteLine = moment.quoteLine
                        editCharacters = moment.characters
                        editMood = moment.mood
                        isEditing = true
                    }
                }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.04), radius: 6, y: 2)
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { updateWidth(geo.size.width) }
                    .onChange(of: geo.size.width) { _, w in updateWidth(w) }
            }
        }
        .contextMenu {
            ShareLink(
                item: MomentQuoteCardImage(moment: moment, container: modelContext.container, bookTitle: audiobook.title),
                preview: SharePreview(moment.label)
            ) {
                Label("Share Moment", systemImage: "square.and.arrow.up")
            }
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .sheet(isPresented: $isEditing) {
            MomentEditSheet(
                title: "Edit Moment",
                isAiGenerated: moment.aiGeneratedName,
                nameInput: $editNameInput,
                noteInput: $editNoteInput,
                categories: $editCategories,
                quoteLine: $editQuoteLine,
                characters: $editCharacters,
                mood: $editMood,
                transcript: moment.transcript,
                shareCard: editShareCard,
                onSave: {
                    let trimmedName = editNameInput.trimmingCharacters(in: .whitespaces)
                    if !trimmedName.isEmpty {
                        moment.label = trimmedName
                    }
                    let trimmedNote = editNoteInput.trimmingCharacters(in: .whitespaces)
                    moment.notes = trimmedNote.isEmpty ? nil : trimmedNote
                    moment.categories = editCategories
                    let trimmedQuote = editQuoteLine?.trimmingCharacters(in: .whitespacesAndNewlines)
                    moment.quoteLine = (trimmedQuote?.isEmpty ?? true) ? nil : trimmedQuote
                    moment.characters = editCharacters
                    moment.mood = editMood
                    try? modelContext.save()
                    ABSBookmarkSync.shared.momentDidChange(moment)
                    isEditing = false
                },
                onCancel: { isEditing = false }
            )
        }
    }

    private var isRevealed: Bool {
        dragOffset <= -revealWidth * 0.5
    }

    private var deleteActionBackground: some View {
        Button {
            guard !isCommittingDelete else { return }
            animateOutAndDelete(haptic: .medium)
        } label: {
            Text("Delete")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: revealWidth)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.red.opacity(0.92))
        )
        .accessibilityLabel("Delete moment")
    }

    private var rowForeground: some View {
        HStack(alignment: .center, spacing: 14) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                moment.isPinned.toggle()
                try? modelContext.save()
            } label: {
                Image(systemName: moment.isPinned ? "pin.fill" : "flag.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(moment.isPinned ? Color.primary : Color.secondary)
                    .frame(width: 24, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(moment.isPinned ? "Unpin moment" : "Pin moment")
            .accessibilityHint(
                moment.isPinned
                    ? "Removes this moment from the top of the list"
                    : "Keeps this moment at the top of the list"
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(moment.label)
                    .foregroundStyle(.primary)
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                    .layoutPriority(1)

                Text(TimeFormatter.clockString(seconds: moment.time))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let quote = formattedQuoteLine {
                    Text(quote)
                        .font(.system(.caption, design: .serif).italic())
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.top, 1)
                        .accessibilityIdentifier("moment.quote.\(moment.label)")
                }

                if let note = moment.notes, !note.isEmpty {
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .padding(.top, 1)
                }

                if hasMetadataStrip {
                    metadataStrip
                        .padding(.top, 2)
                }
            }
            // Fill the row between the pin and play buttons, so the strip's ViewThatFits sees the
            // real width instead of the widest text's.
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if audiobook.isStreamingOnly {
                    openPlayer()
                }
                Task {
                    await player.playTrack(at: moment.trackIndex, in: audiobook, time: moment.time)
                    if !audiobook.isStreamingOnly {
                        openPlayer()
                    }
                }
            } label: {
                Image(systemName: "play.circle")
                    .foregroundStyle(.secondary)
                    .font(.title3)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Play from this moment")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private func updateWidth(_ w: CGFloat) {
        guard w > 1 else { return }
        if abs(containerWidth - w) > 0.5 {
            containerWidth = w
        }
    }

    private func animateOutAndDelete(haptic: UIImpactFeedbackGenerator.FeedbackStyle) {
        guard !isCommittingDelete else { return }
        isCommittingDelete = true
        UIImpactFeedbackGenerator(style: haptic).impactOccurred()
        let width = effectiveWidth
        withAnimation(
            .spring(response: 0.34, dampingFraction: 0.9),
            completionCriteria: .removed
        ) {
            dragOffset = -width - 24
        } completion: {
            onDelete()
        }
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 16, coordinateSpace: .local)
            .onChanged { value in
                guard !isCommittingDelete else { return }
                let dx = value.translation.width
                let dy = value.translation.height

                if !isDraggingSwipe {
                    let horizontalIntent = abs(dx) + 8 >= abs(dy) || dx < -12
                    guard horizontalIntent || dragOffset < 0 else { return }
                    isDraggingSwipe = true
                    swipeBaseOffset = dragOffset
                }

                let w = effectiveWidth
                let next = swipeBaseOffset + dx
                // Allow a little rubber-band past full width; cap right at 0.
                let minX = -w * 1.02
                dragOffset = min(0, max(next, minX))
            }
            .onEnded { value in
                guard !isCommittingDelete else { return }
                isDraggingSwipe = false
                let w = effectiveWidth
                let current = swipeBaseOffset + value.translation.width
                let predicted = swipeBaseOffset + value.predictedEndTranslation.width

                // Full swipe should require a deliberate commit, not a tiny flick.
                let deleteDistance = max(w * 0.72, revealWidth + 120)
                let shouldFullDelete =
                    current <= -deleteDistance
                    || (current <= -w * 0.58 && predicted <= -w * 0.9)

                if shouldFullDelete {
                    animateOutAndDelete(haptic: .rigid)
                    return
                }

                // Partial swipe → snap open to show Delete, or close.
                if current <= -revealWidth * 0.55 || predicted <= -revealWidth * 0.85 {
                    withAnimation(springOpen) {
                        dragOffset = -revealWidth
                    }
                } else {
                    withAnimation(springClose) {
                        dragOffset = 0
                    }
                }
            }
    }
}
