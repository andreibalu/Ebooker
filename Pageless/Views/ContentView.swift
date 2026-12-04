//
//  ContentView.swift
//  Pageless
//

import SwiftData
import SwiftUI
import UniformTypeIdentifiers

enum LibraryTab {
    case favorites
    case allBooks
    case freeBooks

    var title: String {
        switch self {
        case .favorites: "Favorites"
        case .allBooks: "Library"
        case .freeBooks: "Shelves"
        }
    }

    static func order(startOnFreeBooks: Bool) -> [LibraryTab] {
        startOnFreeBooks ? [.favorites, .freeBooks, .allBooks] : [.favorites, .allBooks, .freeBooks]
    }
}

@MainActor
enum LibraryBookVisibility {
    static func includes(
        bookID: UUID,
        isDownloaded: Bool,
        isFreeBook: Bool,
        isArchived: Bool,
        isFavorite: Bool,
        isAudiobookshelfBook: Bool = false,
        tab: LibraryTab,
        downloadEntry: LibriVoxDownloadManager.Entry?
    ) -> Bool {
        // Audiobookshelf books stream from the user's server, so like free books they are visible
        // without local files — they are never cloud-only orphans.
        let normallyVisible = (isDownloaded || isFreeBook || isAudiobookshelfBook) && !isArchived
        if tab == .favorites {
            return normallyVisible && isFavorite
        }
        guard tab == .allBooks else { return false }
        if normallyVisible { return true }
        guard isFreeBook, isArchived, let downloadEntry,
              case .existing(let targetID) = downloadEntry.target
        else { return false }
        return targetID == bookID
    }

    /// The one visibility rule for a book row: the Library grid, its header count and book search
    /// all read it, so search never finds a book the Library tab hides.
    static func includes(
        _ book: Audiobook,
        tab: LibraryTab,
        downloadEntry: LibriVoxDownloadManager.Entry?
    ) -> Bool {
        includes(
            bookID: book.id,
            isDownloaded: book.isDownloaded,
            isFreeBook: book.isFreeBook,
            isArchived: book.isArchived,
            isFavorite: book.isFavorite,
            isAudiobookshelfBook: book.isAudiobookshelfBook,
            tab: tab,
            downloadEntry: downloadEntry
        )
    }

    /// The books the Library tab shows, in their stored order.
    static func visibleBooks(
        in books: [Audiobook],
        tab: LibraryTab = .allBooks,
        downloadEntry: (Audiobook) -> LibriVoxDownloadManager.Entry?
    ) -> [Audiobook] {
        books.filter { includes($0, tab: tab, downloadEntry: downloadEntry($0)) }
    }
}

/// What the Library tab derives from the books and the download manager, computed once per body
/// pass (the body re-runs on every playback tick) and handed to the header, filter bar and grid.
private struct LibraryOverview {
    /// The books the Library tab shows before its filters.
    let visibleBooks: [Audiobook]
    let sources: Set<LibrarySourceFilter>
    let listNames: [String]

    init(books: [Audiobook], downloadEntry: (Audiobook) -> LibriVoxDownloadManager.Entry?) {
        visibleBooks = LibraryBookVisibility.visibleBooks(in: books, downloadEntry: downloadEntry)
        sources = LibraryFilter.sources(in: visibleBooks)
        listNames = LibraryLists.existingNames(in: visibleBooks)
    }

    /// The Source chip shows only while books come from more than one source.
    var showsSource: Bool { sources.count > 1 }

    /// Changes whenever a selected Source or List could have lost its last book or changed spelling.
    var resetKey: [String] {
        sources.map(\.rawValue).sorted() + ["|"] + listNames
    }
}

struct ContentView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modelContext) private var modelContext
    @Environment(OnboardingManager.self) private var onboarding
    @Environment(LibriVoxDownloadManager.self) private var downloadManager
    @Environment(UnpagedRouter.self) private var router
    @EnvironmentObject private var player: AudioPlayerManager
    @EnvironmentObject private var plusEntitlementStore: PlusEntitlementStore
    @Query private var audiobooks: [Audiobook]
    @Query(sort: \ReadingSession.date, order: .reverse) private var readingSessions: [ReadingSession]
    @Namespace private var readingStatsNamespace
    private let readingStatsMorphID = "reading-activity-heatmap"

    // Each library tab keeps its own sort preference. "librarySortOption" remains the Library
    // key so existing users keep their saved choice; Favorites gets its own independent key.
    @AppStorage("librarySortOption") private var allBooksSortRaw = LibrarySortOption.recent.rawValue
    @AppStorage("favoritesSortOption") private var favoritesSortRaw = LibrarySortOption.recent.rawValue
    @AppStorage(LibrarySettingsKey.librarySortReversed) private var allBooksSortReversed = false
    @AppStorage(LibrarySettingsKey.favoritesSortReversed) private var favoritesSortReversed = false
    @AppStorage(LibrarySettingsKey.hideFinished) private var hideFinished = false
    // When the user chose Shelves in onboarding, the app always opens there and the tabs reorder
    // to Favorites / Shelves / Library. Keep the existing key for returning users.
    @AppStorage("startOnFreeBooks") private var startOnFreeBooks = false
    @AppStorage(ShelvesSourcePreference.storageKey)
    private var storedShelvesSourceID = ShelvesSourcePreference.defaultSourceID
    @AppStorage("resumeBacktrackSeconds") private var resumeBacktrackSeconds = ResumeBacktrackOption.oneMinute.rawValue
    @AppStorage("skipBackSeconds") private var skipBackSeconds = SkipIntervalOption.thirty.rawValue
    @AppStorage("skipForwardSeconds") private var skipForwardSeconds = SkipIntervalOption.thirty.rawValue
    @AppStorage(HeatmapPalette.storageKey) private var heatmapPaletteRaw = HeatmapPalette.amber.rawValue
    @AppStorage(DailyListeningGoal.storageKey) private var dailyListeningGoalMinutes = 0

    @State private var statsToday: Date = .now
    @State private var viewModel = LibraryViewModel()
    @State private var browseViewModel = BrowseLibriVoxViewModel()
    @State private var absAccount = ABSAccount.shared
    @State private var absDownloads = ABSDownloadManager.shared
    /// Pairs a fresh download's placeholder card with the book card that replaces it.
    @Namespace private var downloadCardNamespace
    @State private var isABSConnectPresented = false
    @State private var selectedTab: LibraryTab = .favorites
    @State private var didApplyInitialTab = false
    @State private var isImporterPresented = false
    @State private var isPlayerVisible = false
    @State private var isClosingPlayer = false
    @State private var playerYOffset: CGFloat = UIScreen.main.bounds.height
    @State private var playerOpacity: Double = 0
    @State private var playerTeardownTask: Task<Void, Never>?
    @State private var playerDismissGeneration: UInt = 0
    @State private var isSettingsPresented = false
    @State private var isPlusHubPresented = false
    @State private var isLibrarySearchPresented = false
    @State private var openPlayerAfterSearch = false
    /// Bumped by the router's reset. A Play from the search sheet that finishes loading after the
    /// sheet closed opens the player only if no reset ran since its sheet was built.
    @State private var searchPlayRequestToken: UInt = 0
    /// Status, Availability, Source and List reset at launch; Hide Finished persists (`hideFinished`).
    @State private var libraryFilterSelection = LibraryFilter()
    @State private var editDetailsBook: Audiobook?
    @State private var listPickerBook: Audiobook?
    @State private var isDownloadScrollPending = false
    @State private var isReadingStatsPresented = false
    /// Changing this rebuilds the navigation stack. The links push without a path, so a
    /// rebuild is the only way to pop every pushed screen.
    @State private var navigationStackID = 0
    @State private var selectedLibraryDownloadBook: LibriVoxBook?
    /// A book pushed by `unpaged://book|moment/<uuid>` or a Spotlight tap.
    @State private var routedBook: RoutedBookDetail?
    /// The moment the search sheet opens on, for a moment whose book the Library hides.
    @State private var searchFocusMomentID: UUID?
    private let gridColumns = [GridItem(.adaptive(minimum: 160, maximum: 260), spacing: 16)]
    private let screenHeight = UIScreen.main.bounds.height

    var body: some View {
        // `libraryEntry` moves only by whole percents, so a byte callback doesn't redraw the grid.
        let overview = LibraryOverview(books: audiobooks) { audiobook in
            audiobook.catalogId.flatMap(downloadManager.libraryEntry(for:))
        }
        ZStack(alignment: .top) {
            VStack(spacing: 0) {
                NavigationStack {
                    VStack(spacing: 0) {
                        libraryHeader(count: overview.visibleBooks.count)
                            .padding(.horizontal, 20)
                            .padding(.top, 12)
                            .padding(.bottom, 16)

                        tabPicker
                            .padding(.horizontal, 20)

                        Divider()
                            .padding(.horizontal, 20)

                        libraryContent(overview)
                    }
                    .background(Color.cream.ignoresSafeArea())
                    .navigationBarHidden(true)
                    .navigationDestination(item: $selectedLibraryDownloadBook) { book in
                        LibriVoxBookDetailView(
                            book: book,
                            onOpenPlayer: openPlayer,
                            browseViewModel: browseViewModel
                        )
                    }
                    // Registered on the stack, not in the paged tab content: destinations inside
                    // the lazy pager are dropped, and view-destination links there pop on reuse.
                    .navigationDestination(for: LibraryBookRoute.self) { route in
                        AudiobookDetailView(audiobook: route.book, openPlayer: openPlayer)
                    }
                    .navigationDestination(item: $routedBook) { route in
                        AudiobookDetailView(audiobook: route.book, openPlayer: openPlayer,
                                            highlightMomentID: route.highlightMomentID)
                    }
                    .navigationDestination(for: ABSGroupRoute.self) { route in
                        ABSBookGroupView(libraryID: route.libraryID, kind: route.kind, title: route.title,
                                         groupID: route.groupID, onOpenPlayer: openPlayer, account: absAccount)
                    }
                    .navigationDestination(isPresented: $isReadingStatsPresented) {
                        ReadingStatsScreen(backLabel: "Library")
                            .navigationTransition(.zoom(sourceID: readingStatsMorphID, in: readingStatsNamespace))
                    }
                }
                .id(navigationStackID)

                VStack(spacing: 0) {
                    if case let .preparing(completed, total) = viewModel.importPhase {
                        ImportPreparingBanner(completed: completed, total: total) {
                            viewModel.cancelPreparation()
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: isPreparingImport)

                if player.currentAudiobook != nil {
                    MiniPlayerBar(
                        openPlayer: openPlayer,
                        onDragChanged: handlePlayerDragChanged,
                        onDragEnded: handlePlayerDragEnded
                    )
                }
            }

            if isPlayerVisible {
                PlayerView(
                    onDismiss: closePlayer,
                    onDragChanged: handlePlayerDismissDragChanged,
                    onDragEnded: handlePlayerDismissDragEnded
                )
                    .environmentObject(player)
                    .environmentObject(plusEntitlementStore)
                    .offset(y: reduceMotion ? 0 : playerYOffset)
                    .opacity(playerOpacity)
                    .ignoresSafeArea()
            }
        }
        .fileImporter(
            isPresented: $isImporterPresented,
            allowedContentTypes: [.audio, .folder],
            allowsMultipleSelection: true
        ) { result in
            viewModel.handleImportSelection(result, modelContext: modelContext)
        }
        // A dismissal the listener makes (Cancel, a swipe) goes through the view model's cancel: it stops any
        // running copy, waits for it, rolls back, and only then releases file access. The binding's setter
        // runs while the sheet still shows its own flow, so a late callback can't cancel the next one.
        .sheet(item: importSheetItem) { pending in
            let sessionID = viewModel.activeSessionID
            ImportAudiobookSheet(
                pending: pending,
                phase: viewModel.importPhase,
                notice: $viewModel.sheetNotice,
                onCancel: { Task { await viewModel.cancelImport(sessionID: sessionID) } }
            ) { tracks, title, author, coverArtData in
                try await viewModel.importAudiobook(
                    pending,
                    tracks: tracks,
                    title: title,
                    author: author,
                    coverArtData: coverArtData,
                    sessionID: sessionID,
                    modelContext: modelContext
                )
            }
        }
        .sheet(item: restoreSheetItem) { candidate in
            RestoreMatchSheet(
                candidate: candidate,
                onRestore: {
                    viewModel.adoptRestoreMatch(modelContext: modelContext)
                },
                notice: $viewModel.sheetNotice,
                onAddAsNew: {
                    viewModel.dismissRestoreMatchAndAddAsNew()
                },
                onCancel: {
                    viewModel.cancelRestoreMatch()
                }
            )
        }
        .sheet(isPresented: $isSettingsPresented) {
            SettingsView(onOpenAudiobookshelf: openAudiobookshelfShelves)
            .environmentObject(plusEntitlementStore)
            .environment(onboarding)
        }
        .sheet(isPresented: $isABSConnectPresented) {
            ABSConnectView(account: absAccount) {
                storedShelvesSourceID = BookSourceRegistry.audiobookshelfID
                selectedTab = .freeBooks
            }
        }
        // The player sits under the sheet, so opening it waits for the sheet to close. Every way
        // the sheet opens the player (a moment, a book's Play, the pushed detail screen) comes here.
        .sheet(isPresented: $isLibrarySearchPresented, onDismiss: {
            searchFocusMomentID = nil
            if openPlayerAfterSearch {
                openPlayerAfterSearch = false
                openPlayer()
            }
        }) {
            // A request keeps the token of the sheet it came from: a task started in this sheet
            // holds this closure, and the router's reset moves the token on.
            let requestToken = searchPlayRequestToken
            LibrarySearchView(focusMomentID: searchFocusMomentID) {
                if isLibrarySearchPresented {
                    openPlayerAfterSearch = true
                    isLibrarySearchPresented = false
                } else if requestToken == searchPlayRequestToken && !isAnotherRootSheetPresented {
                    // Starting playback is asynchronous, so the request can arrive after the
                    // sheet closed. The user asked to play: open now, and leave no flag set for
                    // the next dismissal to act on. After a route reset (the download Live
                    // Activity) or with another sheet up, the request is dropped instead.
                    openPlayer()
                }
            }
            .environmentObject(player)
            .environmentObject(plusEntitlementStore)
            // A moment route while the sheet is up rebuilds it on the new moment.
            .id(searchFocusMomentID)
        }
        .onChange(of: isLibrarySearchPresented) { _, isPresented in
            if isPresented { openPlayerAfterSearch = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .libraryListRenamed)) { note in
            followListRename(from: note.userInfo?["old"] as? String, to: note.userInfo?["new"] as? String)
        }
        .sheet(item: $editDetailsBook) { book in
            EditBookDetailsSheet(audiobook: book)
                .environmentObject(player)
        }
        .sheet(item: $listPickerBook) { book in
            ListPickerSheet(audiobook: book)
        }
        .sheet(isPresented: $isPlusHubPresented) {
            PlusHubView()
            .environmentObject(player)
            .environmentObject(plusEntitlementStore)
            .environment(onboarding)
        }
        .overlay {
            // Welcome onboarding. Gated with an `if` read directly in `body` so the dependency on
            // `onboarding.isComplete` is tracked (a no-op `fullScreenCover` binding may not re-trigger),
            // and so it's present from the first frame on a cold launch (no library flash).
            if !onboarding.isComplete {
                OnboardingFlowView { homeTab in
                    selectedTab = homeTab
                    withAnimation(.easeInOut(duration: 0.4)) {
                        onboarding.complete()
                    }
                }
                .ignoresSafeArea()
                .transition(.opacity)
            }
        }
        .ratingPrompt(
            isOnboardingComplete: onboarding.isComplete,
            isPlayerOpen: isPlayerVisible,
            // A stream still loading, or an Audiobookshelf resume waiting on its server, has not set
            // `isPlaying` yet, but playback is starting.
            isPlaying: player.isPlaying || player.isPreparingPlayback || player.isAwaitingServerResume
        )
        .alert(
            deleteAlertTitle,
            isPresented: deleteConfirmationBinding
        ) {
            if viewModel.deleteCandidate?.isAudiobookshelfBook == true {
                if viewModel.deleteCandidate?.isDownloaded == true {
                    Button("Remove Download", role: .destructive) {
                        unloadDeleteCandidateFromPlayer()
                        if let book = viewModel.deleteCandidate {
                            Task { await ABSDownloadManager.shared.removeDownload(book) }
                            viewModel.deleteCandidate = nil
                        }
                    }
                }
                Button("Remove from Library", role: .destructive) {
                    unloadDeleteCandidateFromPlayer()
                    if let book = viewModel.deleteCandidate {
                        viewModel.deleteAudiobookshelfBook(book, modelContext: modelContext)
                        viewModel.deleteCandidate = nil
                    }
                }
            } else if viewModel.deleteCandidate?.isStreamingOnly == true {
                Button("Remove from Library", role: .destructive) {
                    unloadDeleteCandidateFromPlayer()
                    if let book = viewModel.deleteCandidate {
                        viewModel.deleteFreeBook(book, modelContext: modelContext)
                        viewModel.deleteCandidate = nil
                    }
                }
            } else if viewModel.deleteCandidate?.isFreeBook == true {
                Button("Remove Download", role: .destructive) {
                    unloadDeleteCandidateFromPlayer()
                    if let book = viewModel.deleteCandidate {
                        viewModel.deleteFreeBook(book, modelContext: modelContext)
                        viewModel.deleteCandidate = nil
                    }
                }
            } else if IcloudSyncGate.isEnabled() {
                Button("Remove from this iPhone", role: .destructive) {
                    unloadDeleteCandidateFromPlayer()
                    viewModel.softDeleteAudiobook(modelContext: modelContext)
                }
            } else {
                Button("Remove from App", role: .destructive) {
                    unloadDeleteCandidateFromPlayer()
                    viewModel.deleteAudiobook(alsoDeleteFiles: false, modelContext: modelContext)
                }
                Button("Also Delete Files", role: .destructive) {
                    unloadDeleteCandidateFromPlayer()
                    viewModel.deleteAudiobook(alsoDeleteFiles: true, modelContext: modelContext)
                }
            }
            Button("Cancel", role: .cancel) {
                viewModel.deleteCandidate = nil
            }
        } message: {
            if viewModel.deleteCandidate?.isAudiobookshelfBook == true {
                if viewModel.deleteCandidate?.isDownloaded == true {
                    Text("Remove Download deletes the audio on this iPhone and keeps the book streaming from your server. Remove from Library removes it from Unpaged. Your server keeps the book either way.")
                } else {
                    Text("Removes this book from Unpaged. It stays on your Audiobookshelf server, and you can add it again from Shelves.")
                }
            } else if viewModel.deleteCandidate?.isStreamingOnly == true {
                if IcloudSyncGate.isEnabled() {
                    Text("Removes this book from your library on this iPhone. Your progress and bookmarks stay in your iCloud Library, and you can stream it again anytime.")
                } else {
                    Text("This will remove the book from your library. You can add it again from Shelves.")
                }
            } else if viewModel.deleteCandidate?.isFreeBook == true {
                if IcloudSyncGate.isEnabled() {
                    Text("Removes the download from this iPhone. Your progress and bookmarks stay in your iCloud Library, and you can stream or re-download it anytime.")
                } else {
                    Text("This will remove the downloaded audiobook. You can download it again from Shelves.")
                }
            } else if IcloudSyncGate.isEnabled() {
                Text(softDeleteMessage)
            } else {
                Text("Choose whether to remove this audiobook from Unpaged only, or also delete its imported audio files from local storage.")
            }
        }
        .confirmationDialog(
            "Reset Progress?",
            isPresented: Binding(
                get: { viewModel.resetProgressCandidate != nil },
                set: { if !$0 { viewModel.resetProgressCandidate = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Reset Progress", role: .destructive) {
                if let book = viewModel.resetProgressCandidate {
                    do {
                        try LibraryViewModel.resetProgress(book, player: player, modelContext: modelContext)
                    } catch {
                        viewModel.presentAlert(title: "Could Not Reset Progress", message: error.localizedDescription)
                    }
                }
                viewModel.resetProgressCandidate = nil
            }
            Button("Cancel", role: .cancel) {
                viewModel.resetProgressCandidate = nil
            }
        } message: {
            Text("Starts ‘\(viewModel.resetProgressCandidate?.title ?? "")’ from the beginning. Your saved moments stay intact.")
        }
        .alert(viewModel.alertTitle, isPresented: $viewModel.isShowingAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(viewModel.alertMessage)
        }
        .onAppear {
            storedShelvesSourceID = resolvedShelvesSourceID
            // One-time launch-tab application for relaunched users (first-run routing is handled by
            // the onboarding onFinish closure). Shelves choosers open there on every launch.
            if !didApplyInitialTab {
                didApplyInitialTab = true
                if onboarding.isComplete && startOnFreeBooks {
                    selectedTab = .freeBooks
                }
            }
            player.configure(modelContext: modelContext)
            player.applyPlaybackDefaults(
                resumeBacktrack: resumeBacktrackSeconds,
                skipBack: skipBackSeconds,
                skipForward: skipForwardSeconds
            )
        }
        .onDisappear {
            playerTeardownTask?.cancel()
            playerTeardownTask = nil
            playerDismissGeneration &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            statsToday = .now
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            statsToday = .now
        }
        .onChange(of: resumeBacktrackSeconds) { _, newValue in
            player.applyPlaybackDefaults(
                resumeBacktrack: newValue,
                skipBack: skipBackSeconds,
                skipForward: skipForwardSeconds
            )
        }
        .onChange(of: skipBackSeconds) { _, newValue in
            player.applyPlaybackDefaults(
                resumeBacktrack: resumeBacktrackSeconds,
                skipBack: newValue,
                skipForward: skipForwardSeconds
            )
        }
        .onChange(of: skipForwardSeconds) { _, newValue in
            player.applyPlaybackDefaults(
                resumeBacktrack: resumeBacktrackSeconds,
                skipBack: skipBackSeconds,
                skipForward: newValue
            )
        }
        // A selected Source or List with no visible book left falls back to All. Here rather than
        // on the Library page: that page is lazy and may be unloaded (a list deleted from a Favorites
        // book's detail screen), and a stale choice would leave the Library tab empty.
        .onChange(of: overview.resetKey, initial: true) { _, _ in
            let reset = libraryFilterSelection.resetting(availableSources: overview.sources,
                                                         availableLists: overview.listNames)
            if reset != libraryFilterSelection { libraryFilterSelection = reset }
        }
        .onChange(of: player.playerErrorMessage) { _, newValue in
            guard let newValue else { return }
            viewModel.presentAlert(message: newValue)
            player.playerErrorMessage = nil
        }
        // Open In / share-sheet files. Drained only once onboarding is done; the onboarding change
        // fires after its home-tab assignment, so the Library selection below wins.
        .onChange(of: router.pendingImportHandoff != nil, initial: true) { _, _ in
            drainImportHandoff()
        }
        .onChange(of: onboarding.isComplete) { _, _ in
            drainImportHandoff()
            openPendingContentRoute()
        }
        .onChange(of: router.pendingRoute) { _, route in
            guard route == .downloads || route == .library else { return }
            resetToLibraryRoot()
            isDownloadScrollPending = route == .downloads
            if let route { router.consume(route) }
        }
        // Initial too: a Spotlight tap or link that cold-launched the app is already pending.
        .onChange(of: router.pendingRoute, initial: true) { _, _ in
            openPendingContentRoute()
        }
    }

    // MARK: - Routing

    /// Book and moment links (slice 10, decision 6). Never starts playback. Waits for onboarding,
    /// whose finish picks the home tab and would otherwise cover the book.
    private func openPendingContentRoute() {
        guard onboarding.isComplete, let route = router.pendingRoute,
              let destination = UnpagedRouteDestination.resolve(route, in: modelContext, downloadEntry: { book in
                  book.catalogId.flatMap(downloadManager.entry(for:))
              })
        else { return }
        router.consume(route)
        resetToLibraryRoot()
        switch destination {
        case .bookDetail(let book, let momentID):
            routedBook = RoutedBookDetail(book: book, highlightMomentID: momentID)
        case .momentSearch(let momentID):
            searchFocusMomentID = momentID
            isLibrarySearchPresented = true
        case .library:
            break
        }
    }

    /// Closes the player and every root sheet, pops the stack and shows the Library tab.
    private func resetToLibraryRoot() {
        playerTeardownTask?.cancel()
        playerTeardownTask = nil
        playerDismissGeneration &+= 1
        isPlayerVisible = false
        isSettingsPresented = false
        isPlusHubPresented = false
        isLibrarySearchPresented = false
        openPlayerAfterSearch = false
        searchPlayRequestToken &+= 1
        editDetailsBook = nil
        listPickerBook = nil
        // The download Live Activity opens this link, often while the book's detail screen
        // that started the download is still pushed on top of the library.
        selectedLibraryDownloadBook = nil
        routedBook = nil
        searchFocusMomentID = nil
        // The stats screen is a boolean destination: leave it set and the rebuilt stack pushes it again.
        isReadingStatsPresented = false
        navigationStackID &+= 1
        selectedTab = .allBooks
    }

    /// The review sheet's binding. A dismissal the listener makes ends the flow this binding was built
    /// for: the id is read when the body builds it, so the view model ignores it once that flow has ended.
    private var importSheetItem: Binding<PendingImportSelection?> {
        let sessionID = viewModel.activeSessionID
        return Binding(
            get: { viewModel.pendingImport },
            set: { newValue in
                if newValue == nil {
                    viewModel.importSheetDismissed(sessionID: sessionID)
                } else {
                    viewModel.pendingImport = newValue
                }
            }
        )
    }

    /// The restore-match sheet's binding; same session rule as `importSheetItem`.
    private var restoreSheetItem: Binding<RestoreMatchCandidate?> {
        let sessionID = viewModel.activeSessionID
        return Binding(
            get: { viewModel.restoreMatch },
            set: { newValue in
                if newValue == nil {
                    viewModel.restoreSheetDismissed(sessionID: sessionID)
                } else {
                    viewModel.restoreMatch = newValue
                }
            }
        )
    }

    /// Hands files opened from another app to the import pipeline (decision 3 of slice 08).
    /// With an import already running the view model refuses the handoff and says why, so the
    /// screen is left as it is.
    private func drainImportHandoff() {
        guard onboarding.isComplete, router.pendingImportHandoff != nil else { return }
        if !viewModel.isImportFlowActive {
            resetToLibraryRoot()
            isABSConnectPresented = false
            isImporterPresented = false
        }
        guard let handoff = router.takeImportHandoff() else { return }
        viewModel.receiveHandoff(handoff, modelContext: modelContext)
    }

    // MARK: - Header

    // The circle and icon buttons take about 250pt, so Display Zoom (320pt wide) leaves the title
    // almost no room. Below 64pt for it the header drops the title rather than wrapping it a letter
    // per line and stretching the header down the screen; the Library tab still names the screen.
    private func libraryHeader(count: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            libraryHeaderRow(showsTitle: true, count: count)
            libraryHeaderRow(showsTitle: false, count: count)
        }
        // The icon buttons are fixed 36pt frames, so the row past xxxLarge only crowds the title.
        // They draw their own card and use the plain style, so Button Shapes adds no outer ring.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    private func libraryHeaderRow(showsTitle: Bool, count: Int) -> some View {
        HStack(alignment: .center, spacing: 14) {
            ZStack {
                Circle()
                    .fill(Color.primary)
                    .frame(width: 48, height: 48)
                Text("\(count)")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(Color.cream)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .padding(.horizontal, 4)
            }

            if showsTitle {
                // Shrinks to fit; its priority over the Spacer keeps large text from squeezing it.
                Text("My Library")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(minWidth: 64, idealWidth: 64, alignment: .leading)
                    .layoutPriority(1)
            }

            Spacer()

            HStack(spacing: 6) {
                Button {
                    isLibrarySearchPresented = true
                } label: {
                    toolbarIconButton(systemName: "magnifyingglass")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search library")
                .accessibilityIdentifier("librarySearchButton")

                // Unpaged Plus hub — always shown. It is the purchase entry point, reachable without
                // iCloud sign-in (Apple 3.1.1).
                Button {
                    isPlusHubPresented = true
                } label: {
                    toolbarIconButton(systemName: "sparkles")
                        .foregroundStyle(Color.amber)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Unpaged Plus")
                .accessibilityIdentifier("plusButton")

                Button {
                    isSettingsPresented = true
                } label: {
                    toolbarIconButton(systemName: "slider.horizontal.3")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settingsButton")

                Button {
                    #if DEBUG
                    if E2EFixtures.enabled,
                       !Set(ProcessInfo.processInfo.arguments).isDisjoint(with: ["-e2e-import", "-e2e-import-folder"]) {
                        do {
                            viewModel.handleImportSelection(.success([try E2EFixtures.importSource()]),
                                                            modelContext: modelContext)
                        } catch {
                            viewModel.handleImportSelection(.failure(error), modelContext: modelContext)
                        }
                    } else {
                        isImporterPresented = true
                    }
                    #else
                    isImporterPresented = true
                    #endif
                } label: {
                    toolbarIconButton(systemName: "plus")
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isImportFlowActive)
                .accessibilityLabel("Import audiobook")
                .accessibilityIdentifier("importButton")
            }
        }
    }

    private func toolbarIconButton(systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.system(size: 15, weight: .medium))
            .frame(width: 36, height: 36)
            .background(Color.cardWhite, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: .black.opacity(0.06), radius: 4, y: 2)
    }

    // MARK: - Tab Picker

    /// Tab order is fixed for own-book users (Favorites / Library / Shelves). Users who chose
    /// Shelves in onboarding get it promoted to the center (Favorites / Shelves / Library).
    private var tabOrder: [LibraryTab] {
        LibraryTab.order(startOnFreeBooks: startOnFreeBooks)
    }

    private var registeredBookSources: [BookSource] {
        // Read through the observed account so the menu and tab page update on connect/disconnect.
        BookSourceRegistry.sources(isAudiobookshelfConfigured: absAccount.isConnected)
    }

    /// Settings → Audiobookshelf → "Open in Shelves": close Settings and show the server's shelf.
    private func openAudiobookshelfShelves() {
        isSettingsPresented = false
        isPlusHubPresented = false
        if absAccount.isConnected {
            storedShelvesSourceID = BookSourceRegistry.audiobookshelfID
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            selectedTab = .freeBooks
        }
    }

    private var resolvedShelvesSourceID: String {
        ShelvesSourcePreference.resolvedSourceID(storedShelvesSourceID, from: registeredBookSources)
    }

    private var tabPicker: some View {
        HStack(spacing: 0) {
            ForEach(tabOrder, id: \.self) { tab in
                tabPickerButton(for: tab)
            }
        }
        .padding(.bottom, 1)
        // Three equal columns: accessibility sizes would hyphenate each label over several lines.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private func tabPickerButton(for tab: LibraryTab) -> some View {
        switch tab {
        case .favorites:
            sortableTabButton(title: "Favorites", tab: .favorites, sortRaw: $favoritesSortRaw,
                              reversed: $favoritesSortReversed)
        case .allBooks:
            sortableTabButton(title: tab.title, tab: .allBooks, sortRaw: $allBooksSortRaw,
                              reversed: $allBooksSortReversed)
        case .freeBooks:
            sourceTabButton(title: tab.title, tab: .freeBooks)
        }
    }

    /// The Shelves tab mirrors `sortableTabButton`: tapping it while inactive switches to it,
    /// tapping it *while already active* drops a menu down from the title — here choosing which
    /// catalog the tab shows. Buttons rather than a `Picker` so an unconfigured source can be
    /// disabled and say so.
    @ViewBuilder
    private func sourceTabButton(title: String, tab: LibraryTab) -> some View {
        let isSelected = selectedTab == tab
        // With a single registered source the menu would be a one-item no-op, so the chevron and
        // the menu only appear once there is something to switch between.
        let offersChoice = isSelected && registeredBookSources.count > 1
        Group {
            if offersChoice {
                Menu {
                    Section("Catalog source") {
                        ForEach(registeredBookSources, id: \.id) { source in
                            Button {
                                if source.isConfigured {
                                    storedShelvesSourceID = source.id
                                } else if source.id == BookSourceRegistry.audiobookshelfID {
                                    // Unconfigured server source: choosing it starts setup.
                                    isABSConnectPresented = true
                                }
                            } label: {
                                if source.id == resolvedShelvesSourceID {
                                    Label(source.name, systemImage: "checkmark")
                                } else if source.isConfigured {
                                    Text(source.name)
                                } else {
                                    Text("\(source.name)")
                                    Text("Connect your server")
                                }
                            }
                            .accessibilityIdentifier("shelvesSource.\(source.id)")
                        }
                    }
                } label: {
                    tabColumn(title: title, isSelected: true, showsChevron: true)
                }
            } else {
                Button {
                    guard !isSelected else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    tabColumn(title: title, isSelected: isSelected, showsChevron: false)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier("shelvesTab")
    }

    /// A tab that owns its own sort preference. Tapping it while it's *not* the active tab simply
    /// switches to it; tapping it *while already active* opens its sort menu (a chevron appears beside
    /// the title to hint this). Each sortable tab keeps an independent `sortRaw`.
    @ViewBuilder
    private func sortableTabButton(
        title: String,
        tab: LibraryTab,
        sortRaw: Binding<String>,
        reversed: Binding<Bool>
    ) -> some View {
        let isSelected = selectedTab == tab
        Group {
            if isSelected {
                Menu {
                    sortMenuContent(sortRaw: sortRaw, reversed: reversed)
                } label: {
                    tabColumn(title: title, isSelected: true, showsChevron: true)
                }
            } else {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = tab
                    }
                } label: {
                    tabColumn(title: title, isSelected: false, showsChevron: false)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityIdentifier(tab == .favorites ? "favoritesTab" : "libraryTab")
    }

    /// The sort options and Reverse Order, shared by the tab-title menu and the filter bar's Sort chip.
    @ViewBuilder
    private func sortMenuContent(sortRaw: Binding<String>, reversed: Binding<Bool>) -> some View {
        Picker("Sort by", selection: sortRaw) {
            ForEach(LibrarySortOption.allCases) { option in
                Text(option.title).tag(option.rawValue)
            }
        }
        Toggle("Reverse Order", systemImage: "arrow.up.arrow.down", isOn: reversed)
    }

    private func tabColumn(title: String, isSelected: Bool, showsChevron: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if showsChevron {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 12)

            Rectangle()
                .fill(isSelected ? Color.primary : Color.clear)
                .frame(height: 2)
                .cornerRadius(1)
        }
        .contentShape(Rectangle())
    }

    // MARK: - Library Content

    @ViewBuilder
    private func libraryContent(_ overview: LibraryOverview) -> some View {
        TabView(selection: $selectedTab) {
            ForEach(tabOrder, id: \.self) { tab in
                tabPage(for: tab, overview)
                    .tag(tab)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
    }

    @ViewBuilder
    private func tabPage(for tab: LibraryTab, _ overview: LibraryOverview) -> some View {
        switch tab {
        case .favorites:
            booksGrid(for: .favorites, overview)
        case .allBooks:
            booksGrid(for: .allBooks, overview)
        case .freeBooks:
            // `resolvedShelvesSourceID` always names a configured source (falling back to
            // LibriVox), so the tab is never blank. A second source branches here on that id.
            if resolvedShelvesSourceID == BookSourceRegistry.audiobookshelfID {
                ABSBrowseView(onOpenPlayer: openPlayer, account: absAccount)
            } else {
                BrowseLibriVoxView(onOpenPlayer: openPlayer, viewModel: browseViewModel)
            }
        }
    }

    @ViewBuilder
    private func booksGrid(for tab: LibraryTab, _ overview: LibraryOverview) -> some View {
        if tab == .allBooks {
            VStack(spacing: 0) {
                LibraryFilterBar(
                    filter: libraryFilterBinding(showingSource: overview.showsSource),
                    sources: overview.sources,
                    lists: overview.listNames,
                    sortRaw: $allBooksSortRaw,
                    sortReversed: $allBooksSortReversed
                )
                booksScroll(for: tab, overview)
            }
        } else {
            booksScroll(for: tab, overview)
        }
    }

    @ViewBuilder
    private func booksScroll(for tab: LibraryTab, _ overview: LibraryOverview) -> some View {
        let filter = effectiveLibraryFilter(showingSource: overview.showsSource)
        let books = displayedBooks(for: tab, overview, filter: filter)
        let placeholders = tab == .allBooks ? downloadPlaceholders(visibleBooks: overview.visibleBooks) : []
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 16) {
                    if tab == .allBooks {
                        // `unpaged://library/downloads` lands here when placeholders lead the grid
                        // or no downloading card is shown. It keeps the gap the pinned downloads
                        // section's anchor left above the grid.
                        Color.clear
                            .frame(height: 0)
                            .id("library-downloads")
                    }
                    if tab == .favorites { readingActivityHeader }

                    if books.isEmpty && placeholders.isEmpty {
                        if tab == .allBooks, filter.isActive, !overview.visibleBooks.isEmpty {
                            noMatchingBooksState
                                .padding(.top, 24)
                        } else {
                            emptyState(for: tab)
                                .padding(.top, 24)
                        }
                    } else {
                        LazyVGrid(columns: gridColumns, spacing: 16) {
                            // Downloads that have no book yet lead the grid, outside filters and sort.
                            ForEach(placeholders) { placeholder in
                                placeholderGridItem(placeholder)
                            }
                            ForEach(books) { audiobook in
                                audiobookGridItem(audiobook, tab: tab)
                            }
                        }
                        .animation(
                            AppMotion.stateChangeAnimation(reduceMotion: reduceMotion),
                            value: placeholders.map(\.id)
                        )
                        if books.isEmpty, tab == .allBooks, filter.isActive, !overview.visibleBooks.isEmpty {
                            noMatchingBooksState
                                .padding(.top, 8)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 20)
            }
            // A task rather than onChange: the grid may be rebuilt by the same route that set the flag.
            .task(id: isDownloadScrollPending) {
                guard tab == .allBooks, isDownloadScrollPending else { return }
                await Task.yield()
                if placeholders.isEmpty,
                   let downloading = books.first(where: { libraryDownloadState(for: $0) != nil }) {
                    proxy.scrollTo(downloading.id, anchor: .top)
                } else {
                    proxy.scrollTo("library-downloads", anchor: .top)
                }
                isDownloadScrollPending = false
            }
        }
    }

    // MARK: - Download cards

    /// A fresh LibriVox download, shown as a card before its book exists.
    private struct DownloadPlaceholder: Identifiable {
        let id: String
        let title: String
        let author: String
        let durationSeconds: Double?
        let state: LibraryDownloadState
    }

    /// Fresh downloads with no visible book yet. A finished entry lingers a moment after its book
    /// appears, so any catalog id a visible book already carries is left out.
    private func downloadPlaceholders(visibleBooks: [Audiobook]) -> [DownloadPlaceholder] {
        let fresh = downloadManager.libraryEntries.values.filter { $0.target == .fresh }
        guard !fresh.isEmpty else { return [] }
        let visibleCatalogIDs = Set(visibleBooks.compactMap(\.catalogId))
        return fresh
            .filter { !visibleCatalogIDs.contains($0.catalogID) }
            .sorted {
                $0.metadata.title.localizedStandardCompare($1.metadata.title) == .orderedAscending
            }
            .map { entry in
                let catalog = browseViewModel.catalogBook(id: entry.catalogID, modelContext: modelContext)
                return DownloadPlaceholder(
                    id: entry.catalogID,
                    title: entry.metadata.title,
                    author: catalog?.authorDisplay ?? "",
                    durationSeconds: catalog.map { Double($0.totalTimeSecs) },
                    state: LibraryDownloadState(libriVox: entry)
                )
            }
    }

    /// The book's LibriVox or Audiobookshelf download. iCloud audio downloads never show here:
    /// those books are hidden from the Library tab until their audio is back.
    private func libraryDownloadState(for book: Audiobook) -> LibraryDownloadState? {
        if let catalogID = book.catalogId, let entry = downloadManager.libraryEntry(for: catalogID) {
            return LibraryDownloadState(libriVox: entry)
        }
        guard book.isAudiobookshelfBook else { return nil }
        return LibraryDownloadState.audiobookshelf(bookID: book.id, manager: absDownloads)
    }

    private func downloadActions(for state: LibraryDownloadState) -> LibraryDownloadActions {
        switch state.source {
        case .librivox(let catalogID):
            LibraryDownloadActions(
                cancel: { Task { await downloadManager.cancel(catalogID: catalogID) } },
                retry: { downloadManager.retry(catalogID: catalogID) },
                remove: { downloadManager.dismiss(catalogID: catalogID) }
            )
        case .audiobookshelf(let bookID):
            LibraryDownloadActions(
                cancel: { Task { await absDownloads.cancel(bookID) } },
                retry: { Task { await absDownloads.retry(bookID) } },
                remove: { Task { await absDownloads.cancel(bookID) } }
            )
        }
    }

    /// The cover overlay, laid over the card's cover from outside the link's label.
    private func downloadOverlay(
        _ state: LibraryDownloadState?,
        title: String,
        key: String
    ) -> some View {
        LibraryDownloadCoverOverlay(
            state: state,
            title: title,
            actions: state.map(downloadActions(for:)) ?? LibraryDownloadActions(
                cancel: {}, retry: {}, remove: {}
            ),
            accessibilityKey: key
        )
        .frame(height: LibraryCardMetrics.coverHeight)
        .padding([.horizontal, .top], LibraryCardMetrics.padding)
    }

    @ViewBuilder
    private func downloadMenuItems(_ state: LibraryDownloadState?) -> some View {
        if let state {
            let actions = downloadActions(for: state)
            if state.canCancel {
                Button("Cancel Download", systemImage: "stop.circle", role: .destructive) {
                    actions.cancel()
                }
            } else if state.phase == .failed {
                Button("Retry Download", systemImage: "arrow.clockwise") { actions.retry() }
                Button("Remove Failed Download", systemImage: "xmark.circle", role: .destructive) {
                    actions.remove()
                }
            }
        }
    }

    private func placeholderGridItem(_ placeholder: DownloadPlaceholder) -> some View {
        let actions = downloadActions(for: placeholder.state)
        return Button {
            selectedLibraryDownloadBook = browseViewModel.catalogBook(
                id: placeholder.id,
                modelContext: modelContext
            )
        } label: {
            LibraryDownloadPlaceholderCard(
                title: placeholder.title,
                author: placeholder.author,
                durationSeconds: placeholder.durationSeconds,
                state: placeholder.state
            )
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityValue(placeholder.state.accessibilityValue)
        .accessibilityHint("Opens book details")
        .accessibilityIdentifier("library.download.placeholder.\(placeholder.id)")
        .modifier(DownloadCardActions(state: placeholder.state, actions: actions))
        .overlay(alignment: .top) {
            downloadOverlay(placeholder.state, title: placeholder.title, key: placeholder.id)
        }
        .contextMenu { downloadMenuItems(placeholder.state) }
        .matchedGeometryEffect(id: "download.\(placeholder.id)", in: downloadCardNamespace)
        .transition(AppMotion.stateTransition(reduceMotion: reduceMotion, anchor: .center))
    }

    @ViewBuilder
    private var readingActivityHeader: some View {
        let stats = ReadingStats.compute(
            sessions: readingSessions,
            booksFinished: audiobooks.filter { $0.isFinished }.count,
            today: statsToday
        )
        let palette = HeatmapPalette.fromStorage(heatmapPaletteRaw)
        if stats.hasAnyActivity {
            // A Button combines the card's text into one accessibility element, as the
            // NavigationLink it replaced did; library.e2e.ts reads the range from it.
            Button {
                isReadingStatsPresented = true
            } label: {
                ReadingActivityCard(
                    stats: stats,
                    palette: palette,
                    dailyGoalMinutes: dailyListeningGoalMinutes,
                    morphNamespace: readingStatsNamespace,
                    morphID: readingStatsMorphID
                )
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("readingActivity")
        }
    }

    private func audiobookGridItem(_ audiobook: Audiobook, tab: LibraryTab) -> some View {
        let downloadState = libraryDownloadState(for: audiobook)
        // By value, so the detail screen stays when the book leaves the filter (played, finished).
        return NavigationLink(value: LibraryBookRoute(book: audiobook)) {
            AudiobookCardView(
                audiobook: audiobook,
                isCurrentlyPlaying: player.currentAudiobook?.id == audiobook.id,
                isLoadingPlayback: player.isLoadingPlayback(for: audiobook),
                downloadState: downloadState
            )
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("book.card.\(audiobook.folderName)")
        .accessibilityValue(downloadState?.accessibilityValue ?? "")
        .modifier(DownloadCardActions(state: downloadState, actions: downloadState.map(downloadActions(for:))))
        // Outside the link's label, so the ring's tap never opens the book.
        .overlay(alignment: .top) {
            downloadOverlay(downloadState, title: audiobook.title, key: audiobook.folderName)
        }
        .modifier(PlaceholderMatch(
            id: audiobook.catalogId.map { "download.\($0)" },
            namespace: downloadCardNamespace,
            isEnabled: tab == .allBooks
        ))
        .contextMenu {
            downloadMenuItems(downloadState)

            Button("Resume", systemImage: "play.fill") {
                if audiobook.isStreamingOnly {
                    openPlayer()
                }
                Task {
                    await player.startPlayback(for: audiobook)
                    if !audiobook.isStreamingOnly {
                        openPlayer()
                    }
                }
            }

            Button(audiobook.isFavorite ? "Unfavorite" : "Favorite", systemImage: audiobook.isFavorite ? "heart.slash" : "heart") {
                let previous = audiobook.isFavorite
                audiobook.isFavorite.toggle()
                do { try modelContext.save() }
                catch {
                    audiobook.isFavorite = previous
                    viewModel.presentAlert(title: "Could Not Save Favorite", message: error.localizedDescription)
                }
            }

            if !audiobook.isFreeBook {
                Button("Edit Details", systemImage: "pencil") {
                    editDetailsBook = audiobook
                }
            }

            if LibraryLists.contains(LibraryLists.upNext, in: audiobook) {
                Button("Remove from Up Next", systemImage: "text.badge.minus") {
                    toggleUpNext(audiobook)
                }
            } else {
                Button("Add to Up Next", systemImage: "text.badge.plus") {
                    toggleUpNext(audiobook)
                }
            }

            Button("Lists…", systemImage: "list.bullet") {
                listPickerBook = audiobook
            }

            if audiobook.listeningStatus != .finished {
                Button("Mark as Finished", systemImage: "checkmark.circle") {
                    do {
                        try LibraryViewModel.markFinished(audiobook, player: player, modelContext: modelContext)
                    } catch {
                        viewModel.presentAlert(title: "Could Not Mark Finished", message: error.localizedDescription)
                    }
                }
            }

            if audiobook.listeningStatus != .notStarted {
                Button("Reset Progress", systemImage: "arrow.counterclockwise") {
                    viewModel.resetProgressCandidate = audiobook
                }
            }

            Button(role: .destructive) {
                viewModel.deleteCandidate = audiobook
            } label: {
                Label(audiobook.isAudiobookshelfBook ? "Remove from Library" : audiobook.isStreamingOnly ? "Remove from Library" : audiobook.isFreeBook ? "Remove Download" : "Delete", systemImage: "trash")
            }
        }
    }

    // MARK: - Player Presentation

    private var isPreparingImport: Bool {
        if case .preparing = viewModel.importPhase { return true }
        return false
    }

    /// A sheet other than the search sheet is up, so a late open-player request would slide the
    /// player up beneath it.
    private var isAnotherRootSheetPresented: Bool {
        isSettingsPresented || isPlusHubPresented || isABSConnectPresented || isImporterPresented
            || editDetailsBook != nil || listPickerBook != nil
            || viewModel.pendingImport != nil || viewModel.restoreMatch != nil
    }

    private func openPlayer() {
        playerTeardownTask?.cancel()
        playerTeardownTask = nil
        playerDismissGeneration &+= 1
        isClosingPlayer = false

        if reduceMotion {
            playerYOffset = 0
            if !isPlayerVisible {
                playerOpacity = 0
                isPlayerVisible = true
            }
            withAnimation(.easeOut(duration: 0.2)) {
                playerOpacity = 1
            }
        } else {
            playerOpacity = 1
            if !isPlayerVisible {
                playerYOffset = screenHeight
                isPlayerVisible = true
            }
            withAnimation(.spring(response: 0.4, dampingFraction: 0.85)) {
                playerYOffset = 0
            }
        }
    }

    private func closePlayer() {
        guard !isClosingPlayer else { return }
        beginPlayerDismiss(response: 0.4, delay: .milliseconds(450))
    }

    private func beginPlayerDismiss(response: Double, delay: Duration) {
        playerTeardownTask?.cancel()
        playerTeardownTask = nil
        playerDismissGeneration &+= 1
        let generation = playerDismissGeneration
        isClosingPlayer = true

        if reduceMotion {
            playerYOffset = 0
            withAnimation(.easeOut(duration: 0.2)) {
                playerOpacity = 0
            }
        } else {
            withAnimation(.spring(response: response, dampingFraction: 0.85)) {
                playerYOffset = screenHeight
            }
        }

        playerTeardownTask = Task { @MainActor in
            try? await Task.sleep(for: reduceMotion ? .milliseconds(200) : delay)
            guard !Task.isCancelled, generation == playerDismissGeneration else { return }
            isPlayerVisible = false
            isClosingPlayer = false
            playerTeardownTask = nil
        }
    }

    private func handlePlayerDragChanged(_ dragUp: CGFloat) {
        guard !isClosingPlayer else { return }
        guard !reduceMotion else { return }
        if !isPlayerVisible && dragUp > 0 {
            playerYOffset = screenHeight
            isPlayerVisible = true
            playerOpacity = 1
        }
        if isPlayerVisible {
            playerYOffset = max(0, screenHeight - dragUp)
        }
    }

    private func handlePlayerDragEnded(_ dragUp: CGFloat, velocity: CGFloat) {
        guard !isClosingPlayer else { return }
        if dragUp > screenHeight * 0.3 || velocity > 600 {
            if reduceMotion {
                openPlayer()
            } else {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    playerYOffset = 0
                }
            }
        } else if reduceMotion {
            if isPlayerVisible {
                beginPlayerDismiss(response: 0.35, delay: .milliseconds(400))
            }
        } else {
            beginPlayerDismiss(response: 0.35, delay: .milliseconds(400))
        }
    }

    private func handlePlayerDismissDragChanged(_ dragDown: CGFloat) {
        guard isPlayerVisible, !isClosingPlayer else { return }
        guard !reduceMotion else { return }
        playerYOffset = max(0, dragDown)
    }

    private func handlePlayerDismissDragEnded(_ dragDown: CGFloat, velocity: CGFloat) {
        guard isPlayerVisible, !isClosingPlayer else { return }
        let shouldDismiss = dragDown > screenHeight * 0.18 || velocity > 900

        if shouldDismiss {
            closePlayer()
        } else if reduceMotion {
            openPlayer()
        } else {
            withAnimation(.spring(response: 0.36, dampingFraction: 0.86)) {
                playerYOffset = 0
            }
        }
    }

    // MARK: - Computed

    /// The bar edits the session selection and the persisted Hide Finished through one binding.
    private func libraryFilterBinding(showingSource: Bool) -> Binding<LibraryFilter> {
        Binding(
            get: { effectiveLibraryFilter(showingSource: showingSource) },
            set: { newValue in
                libraryFilterSelection = newValue
                if hideFinished != newValue.hideFinished { hideFinished = newValue.hideFinished }
            }
        )
    }

    /// The selection with the persisted Hide Finished. A hidden Source chip counts as All.
    private func effectiveLibraryFilter(showingSource: Bool) -> LibraryFilter {
        var filter = libraryFilterSelection
        filter.hideFinished = hideFinished
        if !showingSource { filter.source = .all }
        return filter
    }

    /// A list rename moves a List filter set on the old name to the new one.
    private func followListRename(from old: String?, to new: String?) {
        guard let old, let new, let selected = libraryFilterSelection.listName,
              MomentSearch.fold(selected) == MomentSearch.fold(old) else { return }
        libraryFilterSelection.listName = new
    }

    private func displayedBooks(for tab: LibraryTab, _ overview: LibraryOverview, filter: LibraryFilter) -> [Audiobook] {
        // Owned books synced from iCloud may exist without their audio on this device.
        // Hide those from the main grid — they only surface in Cloud Library for manual restore.
        // Free books stay visible: they keep remote URLs after sync and remain streamable.
        // Archived free books stay hidden unless this Library page is actively restoring that
        // exact row; Cloud Library remains their normal home.
        if tab == .favorites {
            let favorites = LibraryBookVisibility.visibleBooks(in: audiobooks, tab: .favorites) { audiobook in
                audiobook.catalogId.flatMap(downloadManager.libraryEntry(for:))
            }
            return viewModel.sorted(favorites, by: favoritesSortRaw, reversed: favoritesSortReversed)
        }
        var base = overview.visibleBooks
        if filter.isActive { base = base.filter(filter.matches) }
        return viewModel.sorted(base, by: allBooksSortRaw, reversed: allBooksSortReversed)
    }

    private func toggleUpNext(_ audiobook: Audiobook) {
        let previous = audiobook.listNames
        LibraryLists.toggle(LibraryLists.upNext, in: audiobook)
        do { try modelContext.save() }
        catch {
            audiobook.listNames = previous
            viewModel.presentAlert(title: "Could Not Update Up Next", message: error.localizedDescription)
        }
    }

    /// Deleting the loaded book must also unload it from the player first.
    private func unloadDeleteCandidateFromPlayer() {
        if let book = viewModel.deleteCandidate { player.unloadIfCurrent(book) }
    }

    /// Own book, sync on: whether its audio stays in iCloud decides how it comes back.
    private var softDeleteMessage: String {
        // Files not yet copied in exist only here, so removing them now leaves iCloud short.
        if let book = viewModel.deleteCandidate, CloudAudioStore.shared.isCopyingIn(book) {
            return "Removes the audio from this iPhone. Unpaged is still copying it to iCloud, so iCloud won’t have the whole book. To keep it in iCloud, wait until the copy finishes."
        }
        let state = viewModel.deleteCandidate.map { CloudAudioStore.shared.state(for: $0) } ?? .none
        switch state {
        case .stored:
            return "Removes the audio from this iPhone. The book and its audio stay in iCloud, so you can download it again from iCloud Library."
        case .uploading, .failed:
            return "Removes the audio from this iPhone. The book stays in your iCloud Library, and its audio keeps uploading to iCloud."
        case .quotaExceeded:
            return "Removes the audio from this iPhone. The book stays in your iCloud Library. Its audio finishes uploading once your iCloud storage has room."
        case .none, .partial:
            return "Removes the audio from this iPhone. The book stays in your iCloud Library, and you can restore it anytime."
        }
    }

    private var deleteAlertTitle: String {
        if viewModel.deleteCandidate?.isAudiobookshelfBook == true {
            return "Remove Audiobookshelf Book?"
        } else if viewModel.deleteCandidate?.isStreamingOnly == true {
            return "Remove from Library?"
        } else if viewModel.deleteCandidate?.isFreeBook == true {
            return "Remove Download?"
        } else if IcloudSyncGate.isEnabled() {
            return "Remove from this iPhone?"
        } else {
            return "Remove Audiobook?"
        }
    }

    private var deleteConfirmationBinding: Binding<Bool> {
        Binding(
            get: { viewModel.deleteCandidate != nil },
            set: { newValue in
                if !newValue { viewModel.deleteCandidate = nil }
            }
        )
    }

    // MARK: - Empty States

    private var noMatchingBooksState: some View {
        ContentUnavailableView {
            Label("No Matching Books", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("No books in your library match these filters.")
        } actions: {
            Button("Clear Filters") {
                clearLibraryFilters()
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("libraryFilters.clear")
        }
        // At the largest accessibility sizes the heading and text fill the screen and push the one
        // way out (Clear Filters) below the fold, so the state caps Dynamic Type like other chrome.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        // `.contain` keeps the Clear Filters button's own identifier.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("libraryFilters.empty")
    }

    private func clearLibraryFilters() {
        libraryFilterSelection = LibraryFilter()
        hideFinished = false
    }

    @ViewBuilder
    private func emptyState(for tab: LibraryTab) -> some View {
        if tab == .favorites {
            ContentUnavailableView {
                Label("No Favorites Yet", systemImage: "heart")
            } description: {
                Text("Tap the heart on any book to save it here.")
            }
        } else {
            ContentUnavailableView {
                Label("Your Library Is Empty", systemImage: "books.vertical")
            } description: {
                Text("Import an audiobook from Files, or browse thousands of free public-domain classics.")
            } actions: {
                Button("Import Audiobook") {
                    isImporterPresented = true
                }
                .disabled(viewModel.isImportFlowActive)
                .buttonStyle(.borderedProminent)
                .foregroundStyle(Color(UIColor.systemBackground))

                Button("Browse Shelves") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTab = .freeBooks
                    }
                }
                .buttonStyle(.bordered)
            }
        }
    }
}

/// A routed book detail: by value, so the screen stays if the book leaves the grid behind it.
private struct RoutedBookDetail: Hashable {
    let book: Audiobook
    let highlightMomentID: UUID?
}

/// VoiceOver's actions for a card's download: the same as the ring and the context menu.
private struct DownloadCardActions: ViewModifier {
    let state: LibraryDownloadState?
    let actions: LibraryDownloadActions?

    func body(content: Content) -> some View {
        content.accessibilityActions {
            if let state, let actions {
                if state.canCancel {
                    Button("Cancel Download") { actions.cancel() }
                }
                if state.phase == .failed {
                    Button("Retry Download") { actions.retry() }
                    Button("Remove Failed Download") { actions.remove() }
                }
            }
        }
    }
}

/// Gives a free book's Library card the id its download placeholder used, so the placeholder
/// turns into the card without a jump. Only on the Library page: Favorites shares the namespace
/// and would show the same book twice.
private struct PlaceholderMatch: ViewModifier {
    let id: String?
    let namespace: Namespace.ID
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled, let id {
            content.matchedGeometryEffect(id: id, in: namespace)
        } else {
            content
        }
    }
}
