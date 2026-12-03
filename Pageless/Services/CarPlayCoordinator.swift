//
//  CarPlayCoordinator.swift
//  Pageless
//

import CarPlay
import Combine
import OSLog
import SwiftData
import UIKit

private let carPlayLog = Logger(subsystem: "andreibaludev.Pageless", category: "CarPlay")

/// CarPlay UI: library tabs (Favorites / Library / Shelves), playback via `CPNowPlayingTemplate`, moments via `SaveMomentAction`.
@MainActor
final class CarPlayCoordinator: NSObject {
    enum LegacyCatalogAction: Equatable {
        case playDownloaded
        case playStreaming
        case restoreArchivedStreaming
        case insertStreaming

        var requiresNetwork: Bool {
            self != .playDownloaded
        }
    }

    private weak var interfaceController: CPInterfaceController?
    private let modelContainer: ModelContainer
    private let audioPlayer: AudioPlayerManager

    private let libraryViewModel = LibraryViewModel()
    private let freeBookDownloader: FreeBookDownloadService
    private let voiceSearch = CarPlayVoiceSearch()
    private let thumbnailCache = NSCache<NSString, UIImage>()

    private var freeBookCatalog: [FreeBookCatalogEntry] = []
    private weak var favoritesTemplate: CPListTemplate?
    private weak var allBooksTemplate: CPListTemplate?
    private weak var freeBooksTemplate: CPListTemplate?
    private var voiceTemplate: CPVoiceControlTemplate?

    private var momentButtonConfirmed = false
    private var chaptersSubscription: AnyCancellable?
    private var progressButtonConfirmed = false

    private lazy var nowPlayingTemplate: CPNowPlayingTemplate = {
        let template = CPNowPlayingTemplate.shared
        template.updateNowPlayingButtons(makeNowPlayingButtons())
        template.upNextTitle = "Chapters"
        template.add(self)
        return template
    }()

    init(modelContainer: ModelContainer, audioPlayer: AudioPlayerManager, freeBookDownloader: FreeBookDownloadService) {
        self.modelContainer = modelContainer
        self.audioPlayer = audioPlayer
        self.freeBookDownloader = freeBookDownloader
        super.init()
    }

    func connect(interfaceController: CPInterfaceController) {
        carPlayLog.info("coordinator connect")
        self.interfaceController = interfaceController
        audioPlayer.configure(modelContext: modelContainer.mainContext)
        Task { @MainActor [weak self] in
            guard let self else { return }
            _ = await self.freeBookDownloader.restoreBackgroundSession(
                modelContext: self.modelContainer.mainContext
            )
            self.refreshLibraryTemplates()
        }
        applyPlaybackDefaultsFromStorage()
        // The Now Playing "Chapters" button follows the playing book's chapter list.
        chaptersSubscription = audioPlayer.$chapters
            .receive(on: RunLoop.main)
            .sink { [weak self] chapters in
                self?.nowPlayingTemplate.isUpNextButtonEnabled = chapters.count > 1
            }
        let root = makeRootTemplate()
        interfaceController.setRootTemplate(root, animated: true) { [weak self] success, error in
            if let error {
                carPlayLog.error("setRootTemplate failed: \(String(describing: error), privacy: .public)")
            } else {
                carPlayLog.info("setRootTemplate success=\(success, privacy: .public)")
            }
            self?.refreshLibraryTemplates()
            self?.loadFreeBookCatalog()
        }
    }

    func disconnect() {
        interfaceController = nil
        chaptersSubscription = nil
    }

    // MARK: - Chapters

    private func presentChapterList() {
        guard let interfaceController else { return }
        let chapters = audioPlayer.chapters
        let currentIndex = audioPlayer.currentChapterIndex
        let rate = audioPlayer.playbackRate
        let items: [CPListItem] = chapters.map { chapter in
            // Speed-adjusted, like the phone's chapter list: what the chapter takes at this speed.
            let item = CPListItem(
                text: chapter.title,
                detailText: TimeFormatter.clockString(seconds: TimeFormatter.speedAdjustedSeconds(chapter.duration, rate: rate))
            )
            item.isPlaying = chapter.index == currentIndex
            item.handler = { [weak self] _, completion in
                Task { @MainActor in
                    guard let self else { completion(); return }
                    self.audioPlayer.playChapter(chapter)
                    completion()
                    self.interfaceController?.popTemplate(animated: true) { _, _ in }
                }
            }
            return item
        }
        let template = CPListTemplate(
            title: "Chapters",
            sections: [CPListSection(items: items, header: nil, sectionIndexTitle: nil)]
        )
        interfaceController.pushTemplate(template, animated: true) { _, _ in }
    }

    // MARK: - Templates

    private func makeRootTemplate() -> CPTemplate {
        let favorites = CPListTemplate(
            title: LibraryTab.favorites.title,
            sections: [CPListSection(items: [], header: nil, sectionIndexTitle: nil)]
        )
        favorites.tabImage = UIImage(systemName: "heart.fill")
        favoritesTemplate = favorites

        let allBooks = CPListTemplate(
            title: LibraryTab.allBooks.title,
            sections: [CPListSection(items: [], header: nil, sectionIndexTitle: nil)]
        )
        allBooks.tabImage = UIImage(systemName: "square.stack.fill")
        allBooksTemplate = allBooks

        let freeBooks = CPListTemplate(
            title: LibraryTab.freeBooks.title,
            sections: [CPListSection(items: [], header: nil, sectionIndexTitle: nil)]
        )
        freeBooks.tabImage = UIImage(systemName: "books.vertical.fill")
        freeBooksTemplate = freeBooks

        let startOnFreeBooks = UserDefaults.standard.bool(forKey: "startOnFreeBooks")
        let orderedTemplates = LibraryTab.order(startOnFreeBooks: startOnFreeBooks).map { tab -> CPListTemplate in
            switch tab {
            case .favorites: favorites
            case .allBooks: allBooks
            case .freeBooks: freeBooks
            }
        }

        let tabBar = CPTabBarTemplate(templates: orderedTemplates)
        tabBar.delegate = self
        return tabBar
    }

    private func makeNowPlayingButtons() -> [CPNowPlayingButton] {
        let rateButton = CPNowPlayingPlaybackRateButton { [weak self] _ in
            self?.cyclePlaybackRateForCarPlay()
        }

        let momentIconName = momentButtonConfirmed ? "checkmark.circle.fill" : "bookmark.fill"
        let momentImage = UIImage(systemName: momentIconName)?.withRenderingMode(.alwaysTemplate) ?? UIImage()
        let momentButton = CPNowPlayingImageButton(image: momentImage) { [weak self] _ in
            self?.handleMomentButton()
        }

        let progressIconName = progressButtonConfirmed ? "checkmark.circle.fill" : "flag.fill"
        let progressImage = UIImage(systemName: progressIconName)?.withRenderingMode(.alwaysTemplate) ?? UIImage()
        let progressButton = CPNowPlayingImageButton(image: progressImage) { [weak self] _ in
            self?.handleProgressButton()
        }

        return [rateButton, momentButton, progressButton]
    }

    private func handleMomentButton() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            saveCarPlayMoment()
            flashButtonConfirmation(moment: true)
        }
    }

    private func handleProgressButton() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard let self else { return }
            audioPlayer.setProgressMarker()
            flashButtonConfirmation(moment: false)
        }
    }

    private func flashButtonConfirmation(moment: Bool) {
        if moment { momentButtonConfirmed = true } else { progressButtonConfirmed = true }
        nowPlayingTemplate.updateNowPlayingButtons(makeNowPlayingButtons())
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            if moment { momentButtonConfirmed = false } else { progressButtonConfirmed = false }
            nowPlayingTemplate.updateNowPlayingButtons(makeNowPlayingButtons())
        }
    }

    private func cyclePlaybackRateForCarPlay() {
        let rates = AudioPlayerManager.supportedPlaybackRates
        let next: Double
        if let currentIndex = rates.firstIndex(of: audioPlayer.playbackRate) {
            next = rates[(currentIndex + 1) % rates.count]
        } else {
            next = rates.first(where: { $0 > audioPlayer.playbackRate }) ?? rates.first ?? 1
        }
        audioPlayer.setPlaybackRate(next)
        nowPlayingTemplate.updateNowPlayingButtons(makeNowPlayingButtons())
    }

    private func saveCarPlayMoment() {
        guard audioPlayer.currentAudiobook != nil else { return }
        SaveMomentAction.saveCurrentMoment(
            player: audioPlayer,
            modelContext: modelContainer.mainContext
        )
    }

    private func applyPlaybackDefaultsFromStorage() {
        let defaults = UserDefaults.standard
        let resume: Double
        if defaults.object(forKey: "resumeBacktrackSeconds") != nil {
            resume = defaults.double(forKey: "resumeBacktrackSeconds")
        } else {
            resume = ResumeBacktrackOption.oneMinute.rawValue
        }
        let skipBack: Double
        if defaults.object(forKey: "skipBackSeconds") != nil {
            skipBack = defaults.double(forKey: "skipBackSeconds")
        } else {
            skipBack = SkipIntervalOption.thirty.rawValue
        }
        let skipForward: Double
        if defaults.object(forKey: "skipForwardSeconds") != nil {
            skipForward = defaults.double(forKey: "skipForwardSeconds")
        } else {
            skipForward = SkipIntervalOption.thirty.rawValue
        }
        audioPlayer.applyPlaybackDefaults(
            resumeBacktrack: resume,
            skipBack: skipBack,
            skipForward: skipForward
        )
    }

    private func refreshLibraryTemplates() {
        guard let favorites = favoritesTemplate,
              let allBooks = allBooksTemplate
        else {
            carPlayLog.error("refreshLibraryTemplates aborted: root template not as expected")
            return
        }

        let sortRaw = UserDefaults.standard.string(forKey: "librarySortOption") ?? LibrarySortOption.recent.rawValue
        let context = ModelContext(modelContainer)
        let descriptor = FetchDescriptor<Audiobook>()
        guard let all = try? context.fetch(descriptor) else {
            carPlayLog.error("refreshLibraryTemplates aborted: fetch failed")
            return
        }

        // Mirror the iPhone grid: only books playable on this device — never cloud-only own
        // orphans or archived (user-removed) free books that live solely in the iCloud Library.
        let library = LibraryBookVisibility.visibleBooks(in: all, tab: .allBooks) { _ in nil }
        let favoriteBooks = libraryViewModel.sorted(
            LibraryBookVisibility.visibleBooks(in: all, tab: .favorites) { _ in nil },
            by: sortRaw
        )
        let sortedAll = libraryViewModel.sorted(library, by: sortRaw)

        carPlayLog.info("refresh: favorites=\(favoriteBooks.count, privacy: .public) all=\(sortedAll.count, privacy: .public)")

        favorites.updateSections([CPListSection(items: listItems(for: favoriteBooks), header: nil, sectionIndexTitle: nil)])
        allBooks.updateSections([CPListSection(items: listItems(for: sortedAll), header: nil, sectionIndexTitle: nil)])
    }

    private func listItems(for books: [Audiobook]) -> [CPListItem] {
        books.map { book in
            let detail = libraryDetailText(for: book)
            let cacheKey = thumbnailCacheKey(bookID: book.id, title: book.title, coverData: book.coverArtData)
            let cachedImage = thumbnailCache.object(forKey: cacheKey)
            let item = CPListItem(text: book.title, detailText: detail, image: cachedImage)
            if cachedImage == nil {
                scheduleThumbnail(for: item, cacheKey: cacheKey, title: book.title, coverData: book.coverArtData)
            }
            let bookID = book.id
            item.handler = { [weak self] _, completion in
                guard let self else { completion(); return }
                Task { @MainActor in
                    await self.playAudiobookFromList(id: bookID)
                    completion()
                }
            }
            return item
        }
    }

    private func libraryDetailText(for book: Audiobook) -> String {
        if book.hasProgressPosition, let idx = book.progressTrackIndex, let time = book.progressTime {
            let tracks = book.sortedTracks
            let trackLabel = tracks.indices.contains(idx) ? tracks[idx].title : "Track"
            return "\(trackLabel) · \(TimeFormatter.clockString(seconds: time))"
        }
        return book.displayAuthor
    }

    private func thumbnailCacheKey(bookID: UUID, title: String, coverData: Data?) -> NSString {
        "\(bookID.uuidString)-\(title)-\(coverData?.count ?? 0)" as NSString
    }

    private func scheduleThumbnail(for item: CPListItem, cacheKey: NSString, title: String, coverData: Data?) {
        let side: CGFloat = 96
        Task(priority: .utility) { @MainActor [weak self, weak item] in
            guard let self, let item else { return }
            if let existing = self.thumbnailCache.object(forKey: cacheKey) {
                item.setImage(existing)
                return
            }

            let rendered: UIImage?
            if let coverData {
                rendered = await Task.detached(priority: .utility) {
                    UIImage(data: coverData)?.preparingThumbnail(of: CGSize(width: side, height: side))
                }.value ?? GeneratedCoverView.renderImage(title: title, side: side)
            } else {
                await Task.yield()
                rendered = GeneratedCoverView.renderImage(title: title, side: side)
            }

            guard let rendered else { return }
            self.thumbnailCache.setObject(rendered, forKey: cacheKey)
            item.setImage(rendered)
        }
    }

    private func playAudiobookFromList(id: UUID) async {
        guard let book = fetchAudiobook(id: id) else { return }
        await audioPlayer.startPlaybackFromSavedProgress(for: book, autoplay: true)
        presentNowPlayingIfNeeded()
    }

    private func fetchAudiobook(id: UUID) -> Audiobook? {
        let context = ModelContext(modelContainer)
        let bookID = id
        var descriptor = FetchDescriptor<Audiobook>(
            predicate: #Predicate<Audiobook> { $0.id == bookID }
        )
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    private func presentNowPlayingIfNeeded() {
        guard let interfaceController else { return }
        nowPlayingTemplate.updateNowPlayingButtons(makeNowPlayingButtons())
        if interfaceController.topTemplate === nowPlayingTemplate { return }
        interfaceController.pushTemplate(nowPlayingTemplate, animated: true) { _, _ in }
    }

    // MARK: - Shelves Tab

    private func loadFreeBookCatalog() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let entries = await FreeBookCatalogService.allEntries()
            self.freeBookCatalog = entries
            self.refreshFreeBooksTemplate()
        }
    }

    private func refreshFreeBooksTemplate() {
        guard let template = freeBooksTemplate else { return }

        let voiceItem = CPListItem(
            text: "Search by voice",
            detailText: "Tap and say a title or author",
            image: UIImage(systemName: "mic.fill")
        )
        voiceItem.handler = { [weak self] _, completion in
            self?.startVoiceSearch()
            completion()
        }
        let voiceSection = CPListSection(items: [voiceItem], header: "Search", sectionIndexTitle: nil)

        let downloadedIds = downloadedFreeBookCatalogIds()
        let recommended = freeBookCatalog.filter { !downloadedIds.contains($0.id) }
        let recommendedItems = recommended.map { entry -> CPListItem in
            makeCatalogListItem(for: entry)
        }
        let recommendedSection: CPListSection
        if recommendedItems.isEmpty {
            let placeholder = CPListItem(
                text: freeBookCatalog.isEmpty ? "Loading recommendations…" : "All recommendations downloaded",
                detailText: nil
            )
            recommendedSection = CPListSection(items: [placeholder], header: "Recommended", sectionIndexTitle: nil)
        } else {
            recommendedSection = CPListSection(items: recommendedItems, header: "Recommended", sectionIndexTitle: nil)
        }

        template.updateSections([voiceSection, recommendedSection])
    }

    private func makeCatalogListItem(for entry: FreeBookCatalogEntry) -> CPListItem {
        let durationText = TimeFormatter.durationSummary(seconds: entry.totalDurationSeconds)
        let detail: String
        let isDownloading = freeBookDownloader.activeDownloads.contains(entry.id)
        if isDownloading, let progress = freeBookDownloader.downloadProgress[entry.id] {
            detail = "Downloading · \(TimeFormatter.percentValue(progress))%"
        } else {
            detail = "\(entry.author) · \(durationText)"
        }
        let item = CPListItem(text: entry.title, detailText: detail, image: UIImage(systemName: "book.closed.fill"))
        let entryId = entry.id
        item.handler = { [weak self] _, completion in
            self?.handleCatalogTap(entryId: entryId)
            completion()
        }
        return item
    }

    private func handleCatalogTap(entryId: String) {
        guard let entry = freeBookCatalog.first(where: { $0.id == entryId }) else { return }
        let match: FreeBookIdentityService.Match?
        do {
            match = try fetchAudiobookMatch(catalogId: entryId)
        } catch {
            carPlayLog.error("catalog identity lookup failed: \(String(describing: error), privacy: .public)")
            presentInfoAlert(title: "Couldn't open book", message: error.localizedDescription)
            return
        }

        let action = Self.legacyCatalogAction(for: match)
        if action.requiresNetwork && !NetworkMonitor.shared.isConnected {
            presentInfoAlert(
                title: "You're offline",
                message: "Free books stream over the internet. Connect and try again."
            )
            return
        }

        switch action {
        case .playDownloaded, .playStreaming:
            guard let audiobook = match?.audiobook else { return }
            Task { @MainActor in
                await audioPlayer.startPlaybackFromSavedProgress(for: audiobook, autoplay: true)
                presentNowPlayingIfNeeded()
            }
        case .restoreArchivedStreaming:
            do {
                guard let match else { return }
                let audiobook = try Self.activateArchivedLegacyCatalogMatch(
                    match,
                    modelContext: modelContainer.mainContext
                )
                Task { @MainActor in
                    await audioPlayer.startPlaybackFromSavedProgress(for: audiobook, autoplay: true)
                    presentNowPlayingIfNeeded()
                }
            } catch {
                carPlayLog.error("catalog restore failed: \(String(describing: error), privacy: .public)")
                presentInfoAlert(title: "Couldn't open book", message: error.localizedDescription)
            }
        case .insertStreaming:
            Task { @MainActor in
                do {
                    let audiobook = try addCatalogEntryAsStreamingAudiobook(entry)
                    await audioPlayer.startPlayback(for: audiobook, autoplay: true)
                    presentNowPlayingIfNeeded()
                } catch {
                    carPlayLog.error("catalog insertion failed: \(String(describing: error), privacy: .public)")
                    presentInfoAlert(title: "Couldn't open book", message: error.localizedDescription)
                }
            }
        }
    }

    static func legacyCatalogAction(for match: FreeBookIdentityService.Match?) -> LegacyCatalogAction {
        guard let match else { return .insertStreaming }
        switch match.classification {
        case .downloadedActive: return .playDownloaded
        case .streamingActive: return .playStreaming
        case .archived: return .restoreArchivedStreaming
        }
    }

    static func activateArchivedLegacyCatalogMatch(
        _ match: FreeBookIdentityService.Match,
        modelContext: ModelContext
    ) throws -> Audiobook {
        guard match.classification == .archived else { return match.audiobook }
        match.audiobook.isArchived = false
        try modelContext.save()
        return match.audiobook
    }

    /// Inserts an Audiobook with `isDownloaded == false` whose tracks point at the
    /// catalog entry's remote URLs, so playback streams instead of waiting on a download.
    private func addCatalogEntryAsStreamingAudiobook(_ entry: FreeBookCatalogEntry) throws -> Audiobook {
        let context = modelContainer.mainContext
        if let match = try FreeBookIdentityService.match(
            catalogId: entry.id,
            modelContext: context
        ) {
            if match.classification == .archived {
                match.audiobook.isArchived = false
                try context.save()
            }
            return match.audiobook
        }

        let audiobook = Audiobook(
            title: entry.title,
            author: entry.author,
            folderName: UUID().uuidString,
            coverArtData: nil,
            totalDuration: entry.totalDurationSeconds,
            isFreeBook: true,
            catalogId: entry.id,
            isDownloaded: false
        )
        AudioDefaults.apply(to: audiobook)
        context.insert(audiobook)

        for trackEntry in entry.tracks {
            let safeTitle = trackEntry.title.isEmpty ? "Track \(trackEntry.orderIndex + 1)" : trackEntry.title
            let audioTrack = AudioTrack(
                title: safeTitle,
                originalFileName: trackEntry.fileName,
                storedFileName: "",
                orderIndex: trackEntry.orderIndex,
                duration: trackEntry.durationSeconds
            )
            audioTrack.remoteURLString = trackEntry.downloadURL
            audioTrack.audiobook = audiobook
            context.insert(audioTrack)
            audiobook.tracks.append(audioTrack)
        }

        try context.save()
        return audiobook
    }

    private func downloadedFreeBookCatalogIds() -> Set<String> {
        let context = ModelContext(modelContainer)
        let descriptor = FetchDescriptor<Audiobook>()
        guard let books = try? context.fetch(descriptor) else { return [] }
        return Set(books.compactMap(\.catalogId))
    }

    // MARK: - Voice Search

    private func startVoiceSearch() {
        guard let interfaceController else { return }

        // System permission prompts can't appear on the CarPlay display — they only
        // surface on the iPhone. If permissions weren't granted while the phone was
        // active, refuse mid-drive and tell the driver to enable it on their phone.
        switch VoiceSearchPermissions.status {
        case .granted:
            break
        case .notDetermined:
            presentInfoAlert(
                title: "Set up voice search on your iPhone",
                message: "Open Unpaged on your iPhone and allow Microphone and Speech Recognition. After that, voice search will work here."
            )
            return
        case .denied:
            presentInfoAlert(
                title: "Voice search needs permission",
                message: "Enable Microphone and Speech Recognition for Unpaged in iPhone Settings, then try again."
            )
            return
        }

        let listening = CPVoiceControlState(
            identifier: "listening",
            titleVariants: ["Listening… say a title or author"],
            image: nil,
            repeats: true
        )
        let thinking = CPVoiceControlState(
            identifier: "thinking",
            titleVariants: ["Searching…"],
            image: nil,
            repeats: true
        )
        let template = CPVoiceControlTemplate(voiceControlStates: [listening, thinking])
        voiceTemplate = template

        // CPVoiceControlTemplate is a modal template — pushing it raises an NSException.
        interfaceController.presentTemplate(template, animated: true) { [weak self] _, _ in
            template.activateVoiceControlState(withIdentifier: "listening")
            self?.runVoiceRecognition()
        }
    }

    private func runVoiceRecognition() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let query = try await self.voiceSearch.recognize()
                self.voiceTemplate?.activateVoiceControlState(withIdentifier: "thinking")
                try? await Task.sleep(for: .milliseconds(300))
                self.presentVoiceResults(query: query)
            } catch {
                carPlayLog.error("voice search failed: \(String(describing: error), privacy: .public)")
                self.popVoiceTemplate()
                self.presentInfoAlert(
                    title: "Couldn't search",
                    message: (error as? CarPlayVoiceSearch.VoiceError)?.errorDescription ?? error.localizedDescription
                )
            }
        }
    }

    private func popVoiceTemplate() {
        guard let interfaceController, let template = voiceTemplate else { return }
        if interfaceController.presentedTemplate === template {
            interfaceController.dismissTemplate(animated: true) { _, _ in }
        }
        voiceTemplate = nil
    }

    private func presentVoiceResults(query: String) {
        guard let interfaceController else { return }
        let results = searchAllSources(matching: query)

        let items: [CPListItem]
        if results.isEmpty {
            let empty = CPListItem(text: "No matches for “\(query)”", detailText: "Try another title or author")
            items = [empty]
        } else {
            items = results.map { result in
                let item: CPListItem
                switch result.source {
                case .library(let bookID):
                    let cacheKey = thumbnailCacheKey(bookID: bookID, title: result.title, coverData: result.coverData)
                    let cached = thumbnailCache.object(forKey: cacheKey)
                    item = CPListItem(
                        text: result.title,
                        detailText: result.subtitle,
                        image: cached ?? UIImage(systemName: "book.fill")
                    )
                    if cached == nil {
                        scheduleThumbnail(for: item, cacheKey: cacheKey, title: result.title, coverData: result.coverData)
                    }
                case .audiobookshelf, .catalog, .librivox:
                    item = CPListItem(
                        text: result.title,
                        detailText: result.subtitle,
                        image: UIImage(systemName: "book.fill")
                    )
                }
                let captured = result
                item.handler = { [weak self] _, completion in
                    self?.handleSearchResultTap(result: captured)
                    completion()
                }
                return item
            }
        }

        let section = CPListSection(items: items, header: "Results for “\(query)”", sectionIndexTitle: nil)
        let resultsTemplate = CPListTemplate(title: "Search", sections: [section])

        // Dismiss the modally-presented voice template before pushing the results
        // template onto the navigation stack, so the back arrow returns to the previous tab.
        if interfaceController.presentedTemplate === voiceTemplate {
            interfaceController.dismissTemplate(animated: false) { [weak interfaceController] _, _ in
                interfaceController?.pushTemplate(resultsTemplate, animated: true) { _, _ in }
            }
        } else {
            interfaceController.pushTemplate(resultsTemplate, animated: true) { _, _ in }
        }
        voiceTemplate = nil
    }

    private func searchAllSources(matching query: String) -> [CarPlaySearch.Result] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let context = ModelContext(modelContainer)
        let allBooks = (try? context.fetch(FetchDescriptor<Audiobook>())) ?? []
        let visibleBooks = LibraryBookVisibility.visibleBooks(in: allBooks, tab: .allBooks) { _ in nil }
        let libraryMatches = LibrarySearch.results(query: trimmed, in: visibleBooks).map { book in
            CarPlaySearch.LibraryMatch(
                id: book.id,
                title: book.title,
                subtitle: libraryDetailText(for: book),
                coverData: book.coverArtData
            )
        }
        let libraryABSItemIDs = Set(visibleBooks.compactMap(\.absItemID))
        let libraryCatalogIDs = Set(visibleBooks.compactMap(\.catalogId))

        let absCandidates: [CarPlaySearch.ABSCandidate]
        if let summary = ABSAccount.shared.summary {
            absCandidates = CarPlayABSCache.cachedBookItems(
                baseURL: summary.baseURL,
                username: summary.username
            ).map { item in
                let metadata = item.media.metadata
                let seriesNames = (metadata.series?.entries.map(\.name) ?? [])
                    + (metadata.seriesName.map { [$0] } ?? [])
                return CarPlaySearch.ABSCandidate(
                    id: item.id,
                    title: metadata.displayTitle,
                    author: metadata.authorName ?? "",
                    subtitle: metadata.subtitle,
                    narrator: metadata.narratorName,
                    seriesNames: seriesNames,
                    durationSeconds: item.media.duration ?? 0
                )
            }
        } else {
            absCandidates = []
        }

        let catalogCandidates = freeBookCatalog.map { entry in
            CarPlaySearch.CatalogCandidate(
                id: entry.id,
                title: entry.title,
                author: entry.author,
                durationSeconds: entry.totalDurationSeconds
            )
        }

        let words = MomentSearch.words(trimmed)
        let firstWord = words.first ?? trimmed
        let predicate = #Predicate<LibriVoxBook> { book in
            book.title.localizedStandardContains(firstWord) ||
            book.authorDisplay.localizedStandardContains(firstWord)
        }
        var descriptor = FetchDescriptor(predicate: predicate)
        descriptor.fetchLimit = 50
        let librivoxCandidates = ((try? context.fetch(descriptor)) ?? []).map { book in
            CarPlaySearch.LibriVoxCandidate(
                id: book.id,
                title: book.title,
                author: book.authorDisplay,
                durationSeconds: Double(book.totalTimeSecs)
            )
        }

        return CarPlaySearch.rank(
            query: trimmed,
            libraryMatches: libraryMatches,
            libraryABSItemIDs: libraryABSItemIDs,
            libraryCatalogIDs: libraryCatalogIDs,
            audiobookshelf: absCandidates,
            catalog: catalogCandidates,
            librivox: librivoxCandidates
        )
    }

    private func handleSearchResultTap(result: CarPlaySearch.Result) {
        switch result.source {
        case .library(let id):
            Task { @MainActor in
                await playAudiobookFromList(id: id)
            }
        case .audiobookshelf(let itemID):
            startAudiobookshelfStreaming(itemID: itemID)
        case .catalog(let catalogId):
            handleCatalogTap(entryId: catalogId)
        case .librivox(let id):
            startLibriVoxStreaming(catalogID: id)
        }
    }

    private func startAudiobookshelfStreaming(itemID: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let context = self.modelContainer.mainContext
            do {
                if let existing = try AudiobookshelfLibraryService.existingBook(
                    itemID: itemID,
                    modelContext: context
                ) {
                    if existing.isArchived {
                        existing.isArchived = false
                        try context.save()
                    }
                    if !existing.isDownloaded && !NetworkMonitor.shared.isConnected {
                        self.presentInfoAlert(
                            title: "You're offline",
                            message: "Connect to the internet to stream from Audiobookshelf."
                        )
                        return
                    }
                    await self.audioPlayer.startPlaybackFromSavedProgress(for: existing, autoplay: true)
                    self.presentNowPlayingIfNeeded()
                    return
                }

                guard NetworkMonitor.shared.isConnected else {
                    self.presentInfoAlert(
                        title: "You're offline",
                        message: "Connect to the internet to stream from Audiobookshelf."
                    )
                    return
                }

                let client = ABSAccount.shared.client
                let item = try await client.item(id: itemID)
                let tracks = item.media.playableTracks
                var trackURLs: [URL] = []
                trackURLs.reserveCapacity(tracks.count)
                for track in tracks {
                    trackURLs.append(try await client.storedStreamURL(for: track))
                }
                let progress = try? await client.mediaProgress(itemID: itemID)
                let audiobook = try AudiobookshelfLibraryService.addToLibrary(
                    item: item,
                    trackURLs: trackURLs,
                    progress: progress,
                    coverArtData: nil,
                    modelContext: context
                )
                await self.audioPlayer.startPlaybackFromSavedProgress(for: audiobook, autoplay: true)
                self.presentNowPlayingIfNeeded()
            } catch {
                carPlayLog.error("abs stream failed")
                self.presentInfoAlert(
                    title: "Couldn't open book",
                    message: ABSBookDetailViewModel.message(for: error)
                )
            }
        }
    }

    private func startLibriVoxStreaming(catalogID: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let context = self.modelContainer.mainContext
            let id = catalogID
            var descriptor = FetchDescriptor<LibriVoxBook>(
                predicate: #Predicate<LibriVoxBook> { $0.id == id }
            )
            descriptor.fetchLimit = 1
            guard let book = (try? context.fetch(descriptor))?.first else {
                self.presentInfoAlert(title: "Couldn't open book", message: "This book is no longer available from LibriVox.")
                return
            }

            // Reuse existing library entry if we already added this book.
            // `catalogId` is computed (wraps `_catalogId`), so #Predicate can't use it.
            do {
                if let match = try self.fetchAudiobookMatch(catalogId: book.id) {
                    let existing = match.audiobook
                    // If it was removed (archived) but kept in iCloud, bring it back to the library.
                    if existing.isArchived {
                        existing.isArchived = false
                        try context.save()
                    }
                    await self.audioPlayer.startPlaybackFromSavedProgress(for: existing, autoplay: true)
                    self.presentNowPlayingIfNeeded()
                    return
                }

                let cached: [CachedLibriVoxTrack]
                if let existing = book.cachedTracks {
                    cached = existing
                } else {
                    let apiTracks = try await LibriVoxAPIClient.fetchTracks(projectID: book.id)
                    cached = apiTracks.enumerated().map { i, t in
                        CachedLibriVoxTrack(
                            title: t.title,
                            listenURL: t.listenURL,
                            durationSeconds: t.durationSeconds,
                            orderIndex: i
                        )
                    }
                    book.cachedTracks = cached
                    try? context.save()
                }
                guard !cached.isEmpty else {
                    self.presentInfoAlert(title: "Couldn't open book", message: "This book has no available tracks.")
                    return
                }
                let audiobook = try await StreamingLibraryService.addToLibrary(
                    book: book, tracks: cached, modelContext: context
                )
                await self.audioPlayer.startPlayback(for: audiobook, autoplay: true)
                self.presentNowPlayingIfNeeded()
            } catch {
                carPlayLog.error("librivox stream failed")
                self.presentInfoAlert(title: "Couldn't open book", message: error.localizedDescription)
            }
        }
    }

    private func fetchAudiobookMatch(catalogId: String) throws -> FreeBookIdentityService.Match? {
        return try FreeBookIdentityService.match(
            catalogId: catalogId,
            modelContext: modelContainer.mainContext
        )
    }

    // MARK: - Alerts

    private func presentInfoAlert(title: String, message: String) {
        guard let interfaceController else { return }
        let action = CPAlertAction(title: "OK", style: .default) { [weak interfaceController] _ in
            interfaceController?.dismissTemplate(animated: true) { _, _ in }
        }
        let alert = CPAlertTemplate(titleVariants: [title, message], actions: [action])
        interfaceController.presentTemplate(alert, animated: true) { _, _ in }
    }
}

// MARK: - CPTabBarTemplateDelegate

extension CarPlayCoordinator: CPTabBarTemplateDelegate {
    nonisolated func tabBarTemplate(_ tabBarTemplate: CPTabBarTemplate, didSelect selectedTemplate: CPTemplate) {
        Task { @MainActor in
            self.refreshLibraryTemplates()
            self.refreshFreeBooksTemplate()
        }
    }
}

// MARK: - CPNowPlayingTemplateObserver

extension CarPlayCoordinator: CPNowPlayingTemplateObserver {
    nonisolated func nowPlayingTemplateUpNextButtonTapped(_ nowPlayingTemplate: CPNowPlayingTemplate) {
        Task { @MainActor in
            self.presentChapterList()
        }
    }
}
