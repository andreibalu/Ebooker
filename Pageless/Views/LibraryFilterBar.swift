//
//  LibraryFilterBar.swift
//  Pageless
//

import SwiftUI

/// The Library page's chip row: Clear while anything narrows the grid, then Status (with Hide
/// Finished), Availability, Source (only when the visible books come from more than one), List, Sort.
/// It scrolls sideways to the screen edges, and caps Dynamic Type like the tab picker above it.
struct LibraryFilterBar: View {
    @Binding var filter: LibraryFilter
    let sources: Set<LibrarySourceFilter>
    /// Up Next first, then the lists visible books carry (`LibraryLists.existingNames`).
    let lists: [String]
    @Binding var sortRaw: String
    @Binding var sortReversed: Bool

    private var showsSource: Bool { sources.count > 1 }

    private var sortOption: LibrarySortOption {
        LibrarySortOption(rawValue: sortRaw) ?? .recent
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                // Leads the row so it is on screen whatever chip narrowed the grid.
                if filter.isActive {
                    Button {
                        filter = LibraryFilter()
                    } label: {
                        Label("Clear", systemImage: "xmark")
                            .labelStyle(.titleAndIcon)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(Color.amber)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 32)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear filters")
                    .accessibilityIdentifier("libraryFilters.clearAll")
                }
                statusChip
                availabilityChip
                if showsSource { sourceChip }
                listChip
                sortChip
            }
            .padding(.vertical, 10)
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollClipDisabled()
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: - Chips

    private var statusChip: some View {
        Menu {
            Picker("Status", selection: $filter.status) {
                ForEach(LibraryStatusFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
            Divider()
            Toggle("Hide Finished", systemImage: "eye.slash", isOn: $filter.hideFinished)
                // Any other status already says which books to show.
                .disabled(filter.status != .all)
        } label: {
            let title: String = filter.status != .all
                ? filter.status.title
                : (filter.hideFinished ? "Hide Finished" : "Status")
            chipLabel(title, isActive: filter.status != .all || filter.hideFinished)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Status")
        .accessibilityValue(filter.status != .all ? filter.status.title : (filter.hideFinished ? "Hide Finished" : "All"))
        .accessibilityIdentifier("libraryFilters.status")
    }

    private var availabilityChip: some View {
        Menu {
            Picker("Availability", selection: $filter.availability) {
                ForEach(LibraryAvailabilityFilter.allCases) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            chipLabel(filter.availability == .all ? "Availability" : filter.availability.title,
                      isActive: filter.availability != .all)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Availability")
        .accessibilityValue(filter.availability.title)
        .accessibilityIdentifier("libraryFilters.availability")
    }

    private var sourceChip: some View {
        Menu {
            Picker("Source", selection: $filter.source) {
                Text(LibrarySourceFilter.all.title).tag(LibrarySourceFilter.all)
                ForEach(LibrarySourceFilter.allCases.filter { $0 != .all && sources.contains($0) }) { option in
                    Text(option.title).tag(option)
                }
            }
        } label: {
            chipLabel(filter.source == .all ? "Source" : filter.source.title, isActive: filter.source != .all)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Source")
        .accessibilityValue(filter.source.title)
        .accessibilityIdentifier("libraryFilters.source")
    }

    private var listChip: some View {
        Menu {
            Picker("List", selection: $filter.listName) {
                Text("All").tag(String?.none)
                ForEach(lists, id: \.self) { name in
                    Text(name).tag(String?.some(name))
                }
            }
        } label: {
            chipLabel(filter.listName ?? "List", isActive: filter.listName != nil)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("List")
        .accessibilityValue(filter.listName ?? "All")
        .accessibilityIdentifier("libraryFilters.list")
    }

    private var sortChip: some View {
        Menu {
            Picker("Sort by", selection: $sortRaw) {
                ForEach(LibrarySortOption.allCases) { option in
                    Text(option.title).tag(option.rawValue)
                }
            }
            Toggle("Reverse Order", systemImage: "arrow.up.arrow.down", isOn: $sortReversed)
        } label: {
            chipLabel(sortOption.title, isActive: false,
                      leadingSystemImage: sortReversed ? "arrow.up" : "arrow.down")
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("Sort")
        .accessibilityValue(sortReversed ? "\(sortOption.title), reversed" : sortOption.title)
        .accessibilityIdentifier("libraryFilters.sort")
    }

    private func chipLabel(_ title: String, isActive: Bool, leadingSystemImage: String? = nil) -> some View {
        HStack(spacing: 5) {
            if let leadingSystemImage {
                Image(systemName: leadingSystemImage)
                    .font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.footnote.weight(.medium))
                .lineLimit(1)
                .fixedSize()
            Image(systemName: "chevron.down")
                .font(.system(size: 8, weight: .bold))
                .accessibilityHidden(true)
        }
        .foregroundStyle(isActive ? Color.cream : Color.primary)
        .padding(.horizontal, 12)
        .frame(minHeight: 32)
        .background {
            Capsule().fill(isActive ? Color.primary : Color.cardWhite)
        }
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(isActive ? 0 : 0.12), lineWidth: 1)
        }
        .contentShape(Capsule())
    }
}
