//
//  BrowseLibriVoxView.swift
//  Pageless
//
//  "Open Shelf" editorial browse surface: search + small-caps filters up top,
//  a rotating Today's Pick hero, the collections rail, and a numbered classics
//  chart set directly on the cream background with hairline rules — no boxed
//  inset lists. Serif (New York) for titles/headlines, serif italic for authors
//  and status copy, small-caps eyebrows for section labels and metadata.

import SwiftData
import SwiftUI

/// The page's entire type scale — four text sizes, nothing else. Every label on
/// this surface uses one of these so the editorial look never drifts into a
/// dozen near-identical sizes. Shared with the Audiobookshelf shelf (via `ABSType`).
enum FBType {
    static let eyebrow: CGFloat = 10   // small-caps section labels & metadata
    static let body: CGFloat = 12      // serif-italic authors, status copy, blurbs
    static let title: CGFloat = 15     // serif row titles, rank numbers, search text
    static let headline: CGFloat = 19  // hero title, overlay & empty-state headlines
}

/// Small-caps eyebrow label: SF, semibold, tracked, uppercased, tabular digits.
struct FBEyebrow: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: FBType.eyebrow, weight: .semibold))
            .tracking(FBType.eyebrow * 0.12)
            .monospacedDigit()
            .foregroundStyle(color)
    }
}

/// Thin circular spinner — black arc on a 10% track, matching the prototype's
/// custom spinner rather than the stock UIActivityIndicator.
struct FBSpinner: View {
    var size: CGFloat = 22
    @State private var spinning = false

    var body: some View {
        let lineWidth = max(2, size * 0.1)
        Circle()
            .stroke(Color.primary.opacity(0.1), lineWidth: lineWidth)
            .overlay(
                Circle()
                    .trim(from: 0, to: 0.28)
                    .stroke(Color.primary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(spinning ? 360 : 0))
                    .animation(.linear(duration: 0.7).repeatForever(autoreverses: false), value: spinning)
            )
            .frame(width: size, height: size)
            .onAppear { spinning = true }
    }
}

struct BrowseLibriVoxView: View {
    let onOpenPlayer: () -> Void
    let viewModel: BrowseLibriVoxViewModel

    @Environment(\.modelContext) private var modelContext
    @Environment(LibriVoxDownloadManager.self) private var downloadManager
    @Query private var audiobooks: [Audiobook]

    @AppStorage("freeBooksCollectionsHidden") private var collectionsHiddenStored = false
    @AppStorage("librivoxSort") private var storedSortRaw = LibriVoxSort.title.rawValue
    /// Mirrors `collectionsHiddenStored` — @AppStorage writes don't participate in
    /// animation transactions, so the view animates this local state and persists separately.
    @State private var collectionsHidden = false
    @State private var selectedDownloadBook: LibriVoxBook?

    private var isSearching: Bool {
        !viewModel.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.hasActiveFilters
    }

    private var hairlineColor: Color { Color.primary.opacity(0.18) }

    var body: some View {
        @Bindable var vm = viewModel
        ZStack {
            VStack(spacing: 0) {
                searchBar(vm: $vm.searchQuery)
                    .padding(.horizontal, 20)
                    .padding(.top, 16)

                filterRow
                    .padding(.top, 4)

                statusLine

                contentArea
            }
            .background(Color.cream.ignoresSafeArea())

        }
        .animation(.easeInOut(duration: 0.3), value: viewModel.featuredBooks.count)
        .navigationDestination(item: $selectedDownloadBook) { book in
            LibriVoxBookDetailView(
                book: book,
                onOpenPlayer: onOpenPlayer,
                browseViewModel: viewModel
            )
        }
        .onAppear {
            collectionsHidden = collectionsHiddenStored
            viewModel.storedSort = LibriVoxSort.fromStoredRawValue(storedSortRaw)
            viewModel.triggerSyncIfNeeded(modelContext: modelContext)
        }
        .onChange(of: storedSortRaw) { _, newValue in
            viewModel.storedSort = LibriVoxSort.fromStoredRawValue(newValue)
        }
        .task(id: LibriVoxWishlist.shared.ids) {
            await viewModel.loadWishlistBooks(
                ids: LibriVoxWishlist.shared.ids,
                modelContext: modelContext
            )
        }
        .onChange(of: viewModel.syncState) { _, newState in
            if newState == .done, !LibriVoxWishlist.shared.isEmpty {
                Task {
                    await viewModel.loadWishlistBooks(
                        ids: LibriVoxWishlist.shared.ids,
                        modelContext: modelContext
                    )
                }
            }
        }
        // Background/foreground pause-and-resume is handled by the view model itself (it
        // must work while another tab is showing); here only reconnects resume a pass.
        .onChange(of: NetworkMonitor.shared.isConnected) { _, connected in
            if connected { viewModel.networkBecameAvailable() }
            // Uncached saved books are unavailable offline and fetched once back online.
            Task {
                await viewModel.loadWishlistBooks(
                    ids: LibriVoxWishlist.shared.ids,
                    modelContext: modelContext
                )
            }
        }
    }

    // MARK: - Building blocks

    private var hairline: some View {
        Rectangle()
            .fill(hairlineColor)
            .frame(height: 0.5)
    }

    /// SF section title at the app's classic header size (semibold subheadline)
    /// followed by a hairline rule stretching to the right edge.
    private func sectionHeader(_ label: String) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)
            hairline
        }
        .padding(.horizontal, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: - Search bar

    private func searchBar(vm: Binding<String>) -> some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)

            TextField(
                "",
                text: vm,
                prompt: Text("Search titles & authors…")
                    .font(.system(size: FBType.title, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
            )
            .font(.system(size: FBType.title, design: .serif))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .onChange(of: viewModel.searchQuery) { _, new in
                viewModel.onQueryChanged(new, modelContext: modelContext)
            }

            if !viewModel.searchQuery.isEmpty {
                Button {
                    viewModel.searchQuery = ""
                    viewModel.searchResults = []
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(Color.cardWhite, in: Capsule())
        .overlay(Capsule().strokeBorder(hairlineColor, lineWidth: 0.5))
        .shadow(color: .black.opacity(0.04), radius: 1.5, y: 1)
    }

    // MARK: - Filter row

    /// Scrolls to the screen edge like the collections rail: Button Shapes pills, Bold Text or a long
    /// selected genre can outgrow the width, and the next menu then peeks in instead of truncating.
    /// When any filter is active, a Clear pill stays pinned at the leading edge outside the scroll.
    private var filterRow: some View {
        HStack(spacing: 12) {
            if viewModel.hasActiveFilters {
                clearFiltersPill
                    .padding(.leading, 20)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                filterMenus
                    .padding(.leading, viewModel.hasActiveFilters ? 0 : 20)
                    .padding(.trailing, 20)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var clearFiltersPill: some View {
        Button {
            viewModel.clearFilters(modelContext: modelContext)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                Text("CLEAR")
                    .font(.system(size: FBType.eyebrow, weight: .semibold))
                    .tracking(FBType.eyebrow * 0.12)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.08), in: Capsule())
            .overlay(Capsule().strokeBorder(hairlineColor, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Clear filters")
        .accessibilityIdentifier("librivox.filters.clear")
    }

    private var filterMenus: some View {
        HStack(spacing: 22) {
            Menu {
                Button("All Languages") {
                    viewModel.selectedLanguage = nil
                    viewModel.triggerSearch(modelContext: modelContext)
                }
                Divider()
                ForEach(viewModel.languageOptions, id: \.self) { lang in
                    Button {
                        viewModel.selectedLanguage = viewModel.selectedLanguage == lang ? nil : lang
                        viewModel.triggerSearch(modelContext: modelContext)
                    } label: {
                        if viewModel.selectedLanguage == lang {
                            Label(lang, systemImage: "checkmark")
                        } else {
                            Text(lang)
                        }
                    }
                }
            } label: {
                filterLabel(viewModel.selectedLanguage ?? "Language", isSelected: viewModel.selectedLanguage != nil)
            }

            Menu {
                Button("All Genres") {
                    viewModel.selectedGenre = nil
                    viewModel.triggerSearch(modelContext: modelContext)
                }
                Divider()
                ForEach(viewModel.genreOptions, id: \.self) { genre in
                    Button {
                        viewModel.selectedGenre = viewModel.selectedGenre == genre ? nil : genre
                        viewModel.triggerSearch(modelContext: modelContext)
                    } label: {
                        if viewModel.selectedGenre == genre {
                            Label(genre, systemImage: "checkmark")
                        } else {
                            Text(genre)
                        }
                    }
                }
            } label: {
                filterLabel(viewModel.selectedGenre ?? "Genre", isSelected: viewModel.selectedGenre != nil)
            }

            Menu {
                Button("Any Length") {
                    viewModel.selectedDuration = nil
                    viewModel.triggerSearch(modelContext: modelContext)
                }
                Divider()
                ForEach(DurationFilter.allCases) { dur in
                    Button {
                        viewModel.selectedDuration = viewModel.selectedDuration == dur ? nil : dur
                        viewModel.triggerSearch(modelContext: modelContext)
                    } label: {
                        if viewModel.selectedDuration == dur {
                            Label(dur.rawValue, systemImage: "checkmark")
                        } else {
                            Text(dur.rawValue)
                        }
                    }
                }
            } label: {
                filterLabel(viewModel.selectedDuration?.rawValue ?? "Length", isSelected: viewModel.selectedDuration != nil)
            }
        }
    }

    private func filterLabel(_ text: String, isSelected: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text.uppercased())
                .font(.system(size: FBType.eyebrow, weight: .semibold))
                .tracking(FBType.eyebrow * 0.12)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
        }
        .foregroundStyle(Color.primary)
        .padding(.top, 6)
        .padding(.bottom, 5)
        .overlay(alignment: .bottom) {
            if isSelected {
                Rectangle()
                    .fill(Color.amber)
                    .frame(height: 2)
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Status line (syncing / offline / error)

    @ViewBuilder
    private var statusLine: some View {
        if viewModel.isSearchingLibriVox {
            HStack(spacing: 8) {
                FBSpinner(size: 12)
                Text("Searching LibriVox…")
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

        } else if let message = viewModel.backgroundUpdateMessage {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.amber)
                Text(message)
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

        // Results from an incomplete catalog say so (and outrank the sync banner, which
        // would otherwise hide that the list is partial).
        } else if isSearching, viewModel.isShowingPartialResults {
            HStack(spacing: 8) {
                Image(systemName: viewModel.searchSource == .savedFallback ? "wifi.slash" : "tray.full")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.amber)
                Text(partialResultsMessage)
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

        // Offline preparation continues behind usable remote search and curated content.
        } else if viewModel.isLoadingFullCatalog, case .syncing(let fetched) = viewModel.syncState {
            HStack(spacing: 8) {
                FBSpinner(size: 12)
                Text(viewModel.isFirstFullSync
                     ? "Preparing offline search… \(fetched.formatted()) saved"
                     : "Checking for new books…")
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

        } else if viewModel.searchSource == .savedFallback {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.amber)
                Text("Offline — showing saved matches.")
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

        // Offline but catalog is cached — search still works
        } else if viewModel.isOfflineWithCachedData {
            HStack(spacing: 8) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.amber)
                Text("Offline — showing saved books.")
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                Spacer()
                retryButton
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)

        // Online error (not an offline / no-data situation). Suppressed when the full-screen
        // failed state is already showing it, to avoid doubling up.
        } else if case .failed(let message, false) = viewModel.syncState, !viewModel.loadFailedWithNoData {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 13))
                    .foregroundStyle(Color.amber)
                Text(message)
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .layoutPriority(1)
                Spacer()
                retryButton
                    .fixedSize()
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
        }
    }

    private var partialResultsMessage: String {
        let saved = LibriVoxCatalogSync.syncedBookCount
        let scope = saved > 0
            ? "from \(saved.formatted()) books saved so far"
            : "from books saved so far"
        if viewModel.searchSource == .savedFallback {
            return "Offline — partial results \(scope)."
        }
        return viewModel.isLoadingFullCatalog
            ? "Partial results \(scope) — the full catalog is still downloading."
            : "Partial results \(scope)."
    }

    private var retryButton: some View {
        Button {
            viewModel.forceRefresh(modelContext: modelContext)
        } label: {
            Text("RETRY")
                .font(.system(size: FBType.eyebrow, weight: .semibold))
                .tracking(FBType.eyebrow * 0.12)
                .foregroundStyle(.primary)
                .overlay(alignment: .bottom) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.25))
                        .frame(height: 1)
                        .offset(y: 2)
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Content area

    @ViewBuilder
    private var contentArea: some View {
        if viewModel.isOfflineWithNoData {
            noInternetState
        } else if viewModel.loadFailedWithNoData {
            loadFailedState
        } else if isSearching && viewModel.isSearchingLibriVox {
            Spacer()
        } else if !isSearching {
            if !viewModel.featuredBooks.isEmpty {
                browseContent
            } else {
                emptySearch
            }
        } else if viewModel.searchResults.isEmpty {
            noResults
        } else {
            resultsList
        }
    }

    @ViewBuilder
    private var downloadRows: some View {
        if !downloadManager.entries.isEmpty {
            LibriVoxDownloadSection { catalogID in
                selectedDownloadBook = viewModel.catalogBook(
                    id: catalogID,
                    modelContext: modelContext
                )
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
        }
    }

    // MARK: - Browse content (hero, collections, chart)

    /// Plain ScrollView rather than List: List can't animate row-height changes (the
    /// collapse snapped) and enforces a minimum row height that left a dead gap under
    /// the collapsed rail. In a VStack the conditional rail collapses smoothly.
    private var browseContent: some View {
        let statuses = LibriVoxLibraryStatus.statusByCatalogID(from: audiobooks)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                downloadRows

                if let pick = viewModel.todaysPick {
                    heroCard(pick)
                        .padding(.horizontal, 20)
                        .padding(.top, downloadManager.entries.isEmpty ? 16 : 12)
                }

                if !LibriVoxWishlist.shared.isEmpty {
                    savedForLaterSection(statuses: statuses)
                        .padding(.top, 22)
                }

                collectionsHeaderButton
                    .padding(.top, 22)

                if !collectionsHidden {
                    collectionsRail
                        .transition(.opacity)
                }

                sectionHeader("Popular Classics")
                    .padding(.top, collectionsHidden ? 16 : 20)

                VStack(spacing: 0) {
                    let chart = viewModel.chartBooks
                    ForEach(Array(chart.enumerated()), id: \.element.id) { index, book in
                        chartRow(book, index: index, isLast: index == chart.count - 1,
                                 status: statuses[book.id])
                    }
                }
                .padding(.top, 2)

                colophon
            }
            .animation(.easeInOut(duration: 0.32), value: collectionsHidden)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    // MARK: - Today's Pick hero

    private func heroCard(_ book: LibriVoxBook) -> some View {
        NavigationLink {
            LibriVoxBookDetailView(book: book, onOpenPlayer: onOpenPlayer, browseViewModel: viewModel)
        } label: {
            HStack(spacing: 16) {
                GeneratedCoverView(title: book.title)
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .rotationEffect(.degrees(-2.5))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 6)

                VStack(alignment: .leading, spacing: 5) {
                    FBEyebrow(text: "Today's Pick · \(book.formattedDuration)", color: .amber)

                    Text(book.title)
                        .font(.system(size: FBType.headline, weight: .medium, design: .serif))
                        .lineLimit(2)
                        .foregroundStyle(.primary)

                    Text("by \(book.authorDisplay)")
                        .font(.system(size: FBType.body, design: .serif))
                        .italic()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    let blurb = BookDescriptionFormatting.plainText(fromHTMLFragment: book.bookDescription)
                    if !blurb.isEmpty {
                        Text(blurb)
                            .font(.system(size: FBType.body))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .padding(.top, 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: .black.opacity(0.07), radius: 7, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Saved for Later rail

    private func savedForLaterSection(statuses: [String: LibriVoxLibraryStatus]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeader("Saved for Later")

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(LibriVoxWishlist.shared.ids, id: \.self) { id in
                        if let book = viewModel.wishlistBooksByID[id] {
                            NavigationLink {
                                LibriVoxBookDetailView(
                                    book: book,
                                    onOpenPlayer: onOpenPlayer,
                                    browseViewModel: viewModel
                                )
                            } label: {
                                savedBookCard(book, status: statuses[book.id])
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("librivox.savedForLater.card")
                        } else if viewModel.unavailableWishlistIDs.contains(id) {
                            unavailableSavedCard(id: id)
                                .accessibilityIdentifier("librivox.savedForLater.card")
                        } else {
                            loadingSavedCard
                                .accessibilityIdentifier("librivox.savedForLater.card")
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 6)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("librivox.savedForLater")
    }

    private func savedBookCard(_ book: LibriVoxBook, status: LibriVoxLibraryStatus?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                GeneratedCoverView(title: book.title)
                    .frame(width: 44, height: 44)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                Spacer(minLength: 0)
                if let status {
                    LibriVoxStatusBadge(status: status, size: 15)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(book.title)
                    .font(.system(size: FBType.title, weight: .medium, design: .serif))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(book.authorDisplay)
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            FBEyebrow(
                text: book.totalTimeSecs > 0 ? book.formattedDuration : "Unknown length",
                color: Color(.tertiaryLabel)
            )
            .lineLimit(1)
        }
        .frame(width: 148, alignment: .topLeading)
        .frame(minHeight: 126, alignment: .topLeading)
        .padding(14)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    /// Holds a saved book's place until it is resolved or known to be unavailable.
    private var loadingSavedCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            placeholderShape(width: 44, height: 44)
            placeholderShape(width: 120, height: 12)
            placeholderShape(width: 80, height: 10)
            Spacer(minLength: 0)
            placeholderShape(width: 52, height: 8)
        }
        .frame(width: 148, alignment: .topLeading)
        .frame(minHeight: 126, alignment: .topLeading)
        .padding(14)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading saved book")
    }

    private func placeholderShape(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: min(7, height / 2), style: .continuous)
            .fill(Color.primary.opacity(0.08))
            .frame(width: width, height: height)
    }

    private func unavailableSavedCard(id: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(height: 24)

            VStack(alignment: .leading, spacing: 2) {
                Text("Unavailable")
                    .font(.system(size: FBType.title, weight: .medium, design: .serif))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text("Couldn’t load this book.")
                    .font(.system(size: FBType.body, design: .serif))
                    .italic()
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 0)

            Button {
                LibriVoxWishlist.shared.remove(id)
            } label: {
                Text("REMOVE")
                    .font(.system(size: FBType.eyebrow, weight: .semibold))
                    .tracking(FBType.eyebrow * 0.12)
                    .foregroundStyle(.primary)
                    .overlay(alignment: .bottom) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.25))
                            .frame(height: 1)
                            .offset(y: 2)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove unavailable saved book")
        }
        .frame(width: 148, alignment: .topLeading)
        .frame(minHeight: 126, alignment: .topLeading)
        .padding(14)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: - Collections shelf

    private var collectionsHeaderButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.32)) {
                collectionsHidden.toggle()
            }
            collectionsHiddenStored = collectionsHidden
        } label: {
            HStack(spacing: 10) {
                Text("Collections")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(collectionsHidden ? -90 : 0))
                hairline
            }
            .padding(.horizontal, 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var collectionsRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(LibriVoxCollection.all) { collection in
                    NavigationLink {
                        LibriVoxCollectionView(
                            collection: collection,
                            onOpenPlayer: onOpenPlayer,
                            browseViewModel: viewModel
                        )
                    } label: {
                        collectionCard(collection)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 6)
        }
    }

    private func collectionCard(_ collection: LibriVoxCollection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: collection.iconSystemName)
                .font(.title3)
                .foregroundStyle(Color.amber)
                .frame(height: 24)
            Text(collection.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Text("\(collection.bookIDs.count) books")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        // Fixed width, growing height: large text wraps the title to a second line instead of
        // truncating it; past xxxLarge even two lines hold only a few letters.
        .frame(width: 132, alignment: .topLeading)
        .frame(minHeight: 68, alignment: .topLeading)
        .padding(14)
        .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 4, y: 2)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: - Numbered chart row

    private func chartRow(_ book: LibriVoxBook, index: Int, isLast: Bool,
                          status: LibriVoxLibraryStatus?) -> some View {
        HStack(spacing: 13) {
            NavigationLink {
                LibriVoxBookDetailView(book: book, onOpenPlayer: onOpenPlayer, browseViewModel: viewModel)
            } label: {
                HStack(spacing: 13) {
                    Text(String(format: "%02d", index + 1))
                        .font(.system(size: FBType.title, weight: .medium, design: .serif))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                        .frame(width: 24)

                    GeneratedCoverView(title: book.title)
                        .frame(width: 48, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(book.title)
                            .font(.system(size: FBType.title, weight: .medium, design: .serif))
                            .lineLimit(2)
                            .foregroundStyle(.primary)
                        Text(book.authorDisplay)
                            .font(.system(size: FBType.body, design: .serif))
                            .italic()
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        FBEyebrow(text: chartMeta(book), color: Color(.tertiaryLabel))
                            .padding(.top, 1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let status {
                LibriVoxStatusBadge(status: status)
            }

            LibriVoxSampleButton(book: book, browseViewModel: viewModel, size: 24)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .overlay(alignment: .bottom) {
            if !isLast { hairline }
        }
    }

    private func chartMeta(_ book: LibriVoxBook) -> String {
        guard book.totalTimeSecs > 0 else { return "Unknown length" }
        return "\(book.formattedDuration) · \(book.estimatedDownloadSizeMB) MB"
    }

    // MARK: - Search & filter results

    private var resultsList: some View {
        let statuses = LibriVoxLibraryStatus.statusByCatalogID(from: audiobooks)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                downloadRows

                resultsHeader
                    .padding(.top, downloadManager.entries.isEmpty ? 16 : 12)

                LazyVStack(spacing: 0) {
                    ForEach(Array(viewModel.searchResults.enumerated()), id: \.element.id) { index, book in
                        chartRow(book, index: index, isLast: index == viewModel.searchResults.count - 1,
                                 status: statuses[book.id])
                    }
                }
                .padding(.top, 2)

                colophon
            }
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var foundLabel: String {
        let n = viewModel.searchResults.count
        return "Found · \(n) Recording\(n == 1 ? "" : "s")"
    }

    private var resultsHeader: some View {
        HStack(spacing: 10) {
            Text(foundLabel)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .layoutPriority(1)
            hairline
            sortMenu
                .fixedSize()
        }
        .padding(.horizontal, 20)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private var sortMenu: some View {
        Menu {
            ForEach(viewModel.availableSorts) { option in
                Button {
                    if let toPersist = viewModel.selectSort(option, modelContext: modelContext) {
                        storedSortRaw = toPersist.rawValue
                    }
                } label: {
                    if viewModel.effectiveSort == option {
                        Label(option.displayName, systemImage: "checkmark")
                    } else {
                        Text(option.displayName)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 9, weight: .semibold))
                Text(viewModel.effectiveSort.displayName.uppercased())
                    .font(.system(size: FBType.eyebrow, weight: .semibold))
                    .tracking(FBType.eyebrow * 0.12)
                    .lineLimit(1)
            }
            .foregroundStyle(Color.primary)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Sort results, \(viewModel.effectiveSort.displayName)")
        .accessibilityIdentifier("librivox.sort")
    }

    private var noResults: some View {
        VStack(spacing: 0) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 30))
                .foregroundStyle(.tertiary)
            Text(viewModel.searchFailureMessage == nil ? "Nothing on this shelf." : "Couldn’t search LibriVox.")
                .font(.system(size: FBType.headline, weight: .medium, design: .serif))
                .padding(.top, 14)
            Text(viewModel.searchFailureMessage ?? "Try a different title or author, or clear a filter.")
                .font(.system(size: FBType.body, design: .serif))
                .italic()
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
        }
        .padding(.horizontal, 44)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Empty / error states

    private var noInternetState: some View {
        ContentUnavailableView {
            Label("No Internet Connection", systemImage: "wifi.slash")
        } description: {
            Text("Shelves needs a connection the first time to load audiobooks from LibriVox. Connect to Wi‑Fi or cellular and tap Retry.")
        } actions: {
            Button("Retry") {
                viewModel.forceRefresh(modelContext: modelContext)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var loadFailedState: some View {
        ContentUnavailableView {
            Label("Couldn’t Load Shelves", systemImage: "exclamationmark.icloud")
        } description: {
            Text(viewModel.failureMessage ?? "Something went wrong reaching LibriVox. Please try again in a moment.")
        } actions: {
            Button("Try Again") {
                viewModel.forceRefresh(modelContext: modelContext)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var emptySearch: some View {
        ContentUnavailableView {
            Label("Search LibriVox", systemImage: "magnifyingglass")
        } description: {
            Text("Search by title or author, or use the filters above to browse by language, genre, or length.")
        }
    }

    // MARK: - Colophon

    private var colophon: some View {
        VStack(spacing: 12) {
            Rectangle()
                .fill(Color.primary.opacity(0.25))
                .frame(width: 28, height: 0.5)

            Text("Every book here is read by [LibriVox](https://librivox.org) volunteers and free in the public domain — yours to keep, forever.")
                .font(.system(size: FBType.body, design: .serif))
                .italic()
                .foregroundStyle(.secondary)
                .tint(.primary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 36)
        .padding(.top, 28)
        .padding(.bottom, 14)
    }
}
