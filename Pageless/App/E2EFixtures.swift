#if DEBUG
import Foundation
import SwiftData
import SwiftUI

/// Opt-in fixtures for the dedicated E2E simulator. Shipping builds contain no launch hooks.
@MainActor
enum E2EFixtures {
    /// `e2e.stickyFixture` lets a test launch the app cold from a URL, which carries no launch arguments.
    static var enabled: Bool {
        ProcessInfo.processInfo.arguments.contains("-e2e-fixture")
            || UserDefaults.standard.bool(forKey: "e2e.stickyFixture")
    }

    static func argument(_ key: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard enabled, let index = args.firstIndex(of: key), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }

    static var fakeRecapText: String? { argument("-e2e-fake-recap") }
    /// Replaces only the welcome-back transcriber, for qualifying the real model where the
    /// simulator has no on-device speech asset. The card then shows without Plus or the AI
    /// setting; the model stays real.
    static var transcriptText: String? {
        argument("-e2e-transcript-file").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
    }
    static var welcomeRecapCalls = 0

    /// `-e2e-root-width <points>` narrows the whole app to that width, centred, so a 402 pt simulator
    /// shows the 320 pt layout of an iPhone SE or Display Zoom. Sheets keep the real width. Applied
    /// by `e2eRootWidth()` on the root view.
    static var rootWidth: CGFloat? {
        argument("-e2e-root-width").flatMap(Double.init).map { CGFloat($0) }
    }

    /// `-e2e-icloud-account` stands in for a signed-in iCloud account, so the sync toggle and the
    /// sync-on UI run. The store itself stays local: fixture launches never use CloudKit.
    static var simulatesICloudAccount: Bool {
        enabled && ProcessInfo.processInfo.arguments.contains("-e2e-icloud-account")
    }

    /// `-e2e-icloud-drive` turns on a local folder that plays the iCloud Drive container. Without it
    /// iCloud Drive reads as off. `-e2e-icloud-full` fails every upload on quota. `-e2e-icloud-race`
    /// has another device's identical copy land at each destination just before this one.
    /// `-e2e-icloud-drive-delay <seconds>` holds the container lookup, as a slow first launch does.
    static func cloudAudioBackend() -> CloudAudioBackend {
        let arguments = ProcessInfo.processInfo.arguments
        let root = arguments.contains("-e2e-icloud-drive") ? try? fakeICloudDriveRoot() : nil
        return E2ECloudAudioBackend(
            root: root,
            uploadSeconds: argument("-e2e-icloud-upload-seconds").flatMap(Double.init) ?? 1.5,
            downloadSeconds: argument("-e2e-icloud-download-seconds").flatMap(Double.init) ?? 2,
            quotaFull: arguments.contains("-e2e-icloud-full"),
            anotherDeviceCopiesFirst: arguments.contains("-e2e-icloud-race"),
            rootDelaySeconds: argument("-e2e-icloud-drive-delay").flatMap(Double.init) ?? 0
        )
    }

    private static func fakeICloudDriveRoot() throws -> URL {
        try storeDirectoryWithoutReset()
            .appendingPathComponent("FakeICloudDrive", isDirectory: true)
            .appendingPathComponent("Audiobooks", isDirectory: true)
    }

    /// Smart save transcribes to this file's text instead of the audio (fixture audio is
    /// silence and simulators lack the speech asset). The model stays real.
    static var momentTranscriptText: String? {
        argument("-e2e-moment-transcript-file").flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }
    }

    /// `-e2e-moment-analysis declined` makes every analysis decline, for the fallback-name path.
    static var momentAnalysisDeclines: Bool { argument("-e2e-moment-analysis") == "declined" }

    /// Either moment hook turns smart save on without Plus or the AI settings. Only the real
    /// model still needs Apple Intelligence; the declining analyzer runs on any iOS.
    static var smartSaveEnabled: Bool {
        guard momentTranscriptText != nil || momentAnalysisDeclines else { return false }
        return momentAnalysisDeclines || AppleIntelligenceCapability.isSmartNamingAvailable
    }

    static var momentAnalyzer: (any MomentAnalyzing)? {
        momentAnalysisDeclines ? E2EDecliningMomentAnalyzer() : nil
    }

    static var momentTranscriber: (any SegmentTranscribing)? {
        guard smartSaveEnabled else { return nil }
        return E2EWelcomeTranscriber(text: momentTranscriptText ?? "The traveller reached the harbour.")
    }

    /// Counts rating requests on screen (`ratingPrompt.requests`) instead of raising the system sheet.
    static var ratingStubbed: Bool {
        enabled && ProcessInfo.processInfo.arguments.contains("-e2e-rating-stub")
    }

    /// `-e2e-rating-poll-seconds <n>` slows the rating prompt's watch, which asks after two calm polls.
    /// A test that must see "nothing yet" after closing a sheet needs that slack on a slow simulator.
    static var ratingPollSeconds: Double? {
        argument("-e2e-rating-poll-seconds").flatMap(Double.init)
    }

    /// `-e2e-rating-install-days <n>` backdates the first launch, which the rating prompt needs to
    /// be at least two days old. Without it a fixture launch counts as a first day.
    /// `-e2e-rating-finished-hours-ago <n>` records a finished book that long ago, so a test can reach
    /// the prompt's positive moment without playing a book to its end.
    static func applyRatingPromptOverrides(to store: RatingPromptStore) {
        if let value = argument("-e2e-rating-install-days"), let days = Double(value) {
            store.defaults.set(Date.now.addingTimeInterval(-days * 86_400).timeIntervalSince1970,
                               forKey: "ratingPrompt.firstLaunch")
        }
        if let value = argument("-e2e-rating-finished-hours-ago"), let hours = Double(value) {
            store.recordFinishedBook(now: Date.now.addingTimeInterval(-hours * 3_600))
        }
    }

    static func storeDirectory(in support: URL) throws -> URL {
        let directory = support.appendingPathComponent("E2EFixtures", isDirectory: true)
        if ProcessInfo.processInfo.arguments.contains("-e2e-reset-fixture") {
            if FileManager.default.fileExists(atPath: directory.path) {
                try FileManager.default.removeItem(at: directory)
            }
            for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("welcomeBackDismissed.") {
                UserDefaults.standard.removeObject(forKey: key)
            }
            UserDefaults.standard.removeObject(forKey: AISettingsKey.welcomeBackRecaps.rawValue)
            // The cards switch and the AI Features toggles are plain string keys. A reset run starts
            // with the defaults (cards on, AI off), so a UI toggle in one test never leaks into the next.
            for key in [PlaybackSettingKey.welcomeBackCards.rawValue, "useLocalAIFeatures", "useSmartMomentNaming", "useSmartSummary"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
            // UIKit scene restoration would otherwise reopen whatever screen the previous run
            // ended on (for example Reading stats), so a reset must also start from the root.
            let savedState = support.deletingLastPathComponent()
                .appendingPathComponent("Saved Application State", isDirectory: true)
            if FileManager.default.fileExists(atPath: savedState.path) {
                try FileManager.default.removeItem(at: savedState)
            }
            // A reset run starts with no Audiobookshelf server; the fixture login is separate.
            try? ABSKeychainCredentialStore().clear()
            try? FileManager.default.removeItem(at: support.appendingPathComponent("ABSDownloads"))
            let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            try? FileManager.default.removeItem(at: cache.appendingPathComponent("Audiobookshelf"))
            for key in RatingPromptStore.allKeys { UserDefaults.standard.removeObject(forKey: key) }
            // Onboarding and the ABS library menu write these; a reset run must see the defaults again.
            for key in ["resumeBacktrackSeconds", "skipBackSeconds", "skipForwardSeconds", "momentBacktrackSeconds",
                        "playerScrubberShowsChapter",
                        SleepTimerSettingsKey.rewindSeconds.rawValue, SleepTimerSettingsKey.lastSeconds.rawValue,
                        SleepTimerSettingsKey.shakeToExtend.rawValue,
                        "dailyListeningGoalMinutes", "readingHeatmapPalette",
                        SaveMomentAction.intentFlagKey, SaveMomentAction.intentNoteKey,
                        "absSelectedLibraryID", "abs.progressOutbox",
                        IcloudSyncGate.preferenceKey, CloudAudioStore.preferenceKey,
                        CloudAudioStore.pendingUploadsKey, CloudAudioStore.pendingDeletesKey,
                        // The global audio defaults a new book is seeded from. Plain strings, not
                        // `PlaybackSettingKey`, so this file builds whichever layer lands first.
                        "defaultPlaybackRate", "defaultEqualizerConfigurationJSON",
                        // Library search and filter state (slice 07). Plain strings for the same
                        // reason. The sort keys persist across launches too, so a test that picks
                        // Title would otherwise leave every later reset run sorted by title.
                        "librarySearchScope", "libraryHideFinished", "librarySortReversed",
                        "favoritesSortReversed", "librarySortOption", "favoritesSortOption",
                        // Audiobookshelf sort and bookmark sync, LibriVox sort and Saved for Later
                        // (slice 09). Plain strings, for the same reason as above.
                        "absBrowseSort", "abs.bookmarkSync.enabled", "abs.bookmarkSync.scopes",
                        "abs.bookmarkOutbox", "librivoxSort", "librivox.wishlistIDs"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Fixed ids for the rows `unpaged://book/<id>` and `unpaged://moment/<id>` tests open.
    /// `e2e/support/fixture-ids.ts` holds the same values.
    enum FixtureID {
        static let listeningBook = UUID(uuidString: "E2E00000-0000-4000-8000-000000000001")!
        static let firstMoment = UUID(uuidString: "E2E00000-0000-4000-8000-000000000101")!
        /// `-e2e-moment-search` only: the orphan book (hidden from the Library) and its moment.
        static let missingAudioBook = UUID(uuidString: "E2E00000-0000-4000-8000-000000000003")!
        static let orphanMoment = UUID(uuidString: "E2E00000-0000-4000-8000-000000000103")!
    }

    static func seedIfNeeded(_ context: ModelContext) throws {
        // Audiobookshelf books as saved before the local progress timestamp existed.
        if ProcessInfo.processInfo.arguments.contains("-e2e-abs-legacy-progress") {
            for book in try context.fetch(FetchDescriptor<Audiobook>()) where book.isAudiobookshelfBook {
                book.absProgressWrittenAt = nil
            }
            try context.save()
        }
        // Saves Audiobookshelf books' current position as their marker, then moves the current
        // position back, as after replaying an earlier part of the book.
        if let value = argument("-e2e-abs-rewind-current"), let seconds = Double(value) {
            for book in try context.fetch(FetchDescriptor<Audiobook>()) where book.isAudiobookshelfBook {
                book.progressTrackIndex = book.currentTrackIndex
                book.progressTime = book.currentTime
                book.currentTime = seconds
            }
            try context.save()
        }
        E2EDownloadedAudioFixtures.launchHook()
        let marker = try storeDirectoryWithoutReset()
            .appendingPathComponent("seeded")
        guard !FileManager.default.fileExists(atPath: marker.path) else { return }
        // Before the standard book writes its folder: earlier runs' files would read as leftovers.
        if E2EDownloadedAudioFixtures.enabled { try E2EDownloadedAudioFixtures.resetRoots() }
        if ProcessInfo.processInfo.arguments.contains("-guide-clean-library") {
            for row in catalogRows {
                context.insert(LibriVoxBook(id: row.id, title: row.title, authorDisplay: row.author,
                                            bookDescription: row.description, language: row.language,
                                            totalTimeSecs: row.seconds, genres: row.genres))
            }
            try context.save()
            try Data().write(to: marker)
            return
        }
        if ProcessInfo.processInfo.arguments.contains("-e2e-marketing") {
            for row in catalogRows {
                context.insert(LibriVoxBook(id: row.id, title: row.title, authorDisplay: row.author,
                                            bookDescription: row.description, language: row.language,
                                            totalTimeSecs: row.seconds, genres: row.genres))
            }
            try E2EMarketingLibrary.seed(context)
            try context.save()
            try Data().write(to: marker)
            return
        }
        let book = Audiobook(title: "E2E The Listening Book", author: "Fixture Author",
                             folderName: "E2E-Listening-Book", totalDuration: 600,
                             isFavorite: true)
        book.id = FixtureID.listeningBook
        context.insert(book)
        let audioDirectory = LibraryMutationTransaction.defaultAudiobooksRoot()
            .appendingPathComponent(book.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        for index in 0..<2 {
            let name = "chapter-\(index).wav"
            try silenceWAV(seconds: 300).write(to: audioDirectory.appendingPathComponent(name))
            let track = AudioTrack(title: "E2E Chapter \(index + 1)", originalFileName: name,
                                   storedFileName: name, orderIndex: index, duration: 300,
                                   audiobook: book)
            context.insert(track)
            book.tracks.append(track)
        }
        if let value = argument("-e2e-welcome-days"), let days = Double(value) {
            book.lastPlayedAt = Date.now.addingTimeInterval(-days * 86_400)
            book.currentTrackIndex = 0
            book.currentTime = 200
            book.progressTrackIndex = 0
            book.progressTime = 200
            book.progressUpdatedAt = book.lastPlayedAt
            if let text = argument("-e2e-persisted-recap") {
                let anchor = argument("-e2e-persisted-recap-anchor").flatMap(Double.init) ?? 200
                book.storeProgressRecap(text: text, headline: "At the harbour", anchorTrackIndex: 0, anchorTime: anchor)
            }
        }
        // Four seconds before the end of the last track, so one tap on Play finishes the book.
        if ProcessInfo.processInfo.arguments.contains("-e2e-rating-near-end") {
            book.currentTrackIndex = 1
            book.currentTime = 296
            book.progressTrackIndex = 1
            book.progressTime = 296
        }
        // Four listening days (60 minutes each, the latest yesterday): the rating prompt's habit signal.
        if ProcessInfo.processInfo.arguments.contains("-e2e-rating-seed-listening") {
            let calendar = Calendar.current
            for daysAgo in 1...4 {
                let date = sessionDate(daysAgo: daysAgo, calendar: calendar)
                context.insert(ReadingSession(
                    date: date, dayKey: ReadingSession.makeDayKey(date: date, calendar: calendar), hour: 20,
                    minutes: 60, bookID: book.id, bookTitle: book.title, bookAuthor: book.author,
                    isFreeBook: false,
                    createdAt: realisticCreatedAt(date: date, hour: 20, minutes: 60, calendar: calendar)))
            }
        }
        let moment = Moment(trackIndex: 0, time: 30, label: "E2E First Moment",
                            audiobook: book, notes: "A saved fixture note", categories: [.dialogue])
        moment.id = FixtureID.firstMoment
        context.insert(moment)
        book.moments.append(moment)
        // The first moment stays sparse (a note and one category, no quote, mood or cast): the
        // moments tests edit it, and it shows a row without a quote line. The second carries every
        // field the book-detail row and the edit sheet surface. "lighthouse" appears only in its
        // transcript, so a search for it proves transcript matching. Its mood, cast and categories
        // differ from what the filter tests add to the first moment.
        let secondMoment = Moment(
            trackIndex: 0, time: 60, label: "E2E Second Moment", audiobook: book,
            transcript: "We rounded the point at dusk, and the old lighthouse keeper waved us in, "
                + "calling out that every harbour keeps a light for strangers.",
            aiGeneratedName: true, notes: "Said while the fog rolled in.",
            categories: [.reflection, .quote], quoteLine: "Every harbour keeps a light for strangers.",
            characters: ["Marlow"], mood: .peaceful)
        context.insert(secondMoment)
        book.moments.append(secondMoment)
        let secondBook = Audiobook(title: "E2E Another Book", author: "Another Fixture Author",
                                   folderName: "E2E-Another-Book", totalDuration: 300)
        context.insert(secondBook)
        let secondAudioDirectory = LibraryMutationTransaction.defaultAudiobooksRoot()
            .appendingPathComponent(secondBook.folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: secondAudioDirectory, withIntermediateDirectories: true)
        try silenceWAV(seconds: 300).write(to: secondAudioDirectory.appendingPathComponent("chapter.wav"))
        let secondTrack = AudioTrack(title: "E2E Another Chapter", originalFileName: "chapter.wav",
                                     storedFileName: "chapter.wav", orderIndex: 0, duration: 300,
                                     audiobook: secondBook)
        context.insert(secondTrack)
        secondBook.tracks.append(secondTrack)
        // A free LibriVox book kept as a stream (no files here), left 200 s into its first chapter
        // five days ago, so the universal welcome-back card can be shown on a streaming book.
        if ProcessInfo.processInfo.arguments.contains("-e2e-welcome-streaming") {
            let days = argument("-e2e-welcome-days").flatMap(Double.init) ?? 5
            let streaming = Audiobook(title: "E2E Streaming Book", author: "Fixture Author",
                                      folderName: "E2E-Streaming-Book", totalDuration: 600,
                                      isFreeBook: true, isDownloaded: false)
            context.insert(streaming)
            for index in 0..<2 {
                let streamTrack = AudioTrack(title: "E2E Stream Chapter \(index + 1)",
                                             originalFileName: "stream-\(index).mp3", storedFileName: "",
                                             orderIndex: index, duration: 300, audiobook: streaming)
                // Port 9 (discard) refuses connections: the card needs no network, and a stray
                // Resume fails fast instead of reaching a real host.
                streamTrack.remoteURLString = "http://127.0.0.1:9/e2e-stream-\(index).mp3"
                context.insert(streamTrack)
                streaming.tracks.append(streamTrack)
            }
            streaming.lastPlayedAt = Date.now.addingTimeInterval(-days * 86_400)
            streaming.currentTrackIndex = 0
            streaming.currentTime = 200
            streaming.progressTrackIndex = 0
            streaming.progressTime = 200
            streaming.progressUpdatedAt = streaming.lastPlayedAt
        }
        // A streaming Audiobookshelf book (no files here) left 200 s in, aged like the listening
        // book. Its item id is the fake server's `abs-hobbit`, so a signed-in launch can fetch it and
        // a launch without a connection can't. Don't combine with `-e2e-moment-search`, which seeds
        // another `E2E Server Book`.
        if ProcessInfo.processInfo.arguments.contains("-e2e-welcome-server-book") {
            let days = argument("-e2e-welcome-days").flatMap(Double.init) ?? 5
            let server = Audiobook(title: "E2E Server Book", author: "Fixture Author",
                                   folderName: "E2E-Server-Book", totalDuration: 300)
            server.isDownloaded = false
            server.absItemID = "abs-hobbit"
            context.insert(server)
            let serverTrack = AudioTrack(title: "E2E Server Chapter", originalFileName: "server.mp3",
                                         storedFileName: "server.mp3", orderIndex: 0, duration: 300,
                                         audiobook: server)
            // Port 9 (discard) refuses connections, so a stray Resume fails fast.
            serverTrack.remoteURLString = "http://127.0.0.1:9/api/items/abs-hobbit/file/1"
            context.insert(serverTrack)
            server.tracks.append(serverTrack)
            server.lastPlayedAt = Date.now.addingTimeInterval(-days * 86_400)
            server.currentTrackIndex = 0
            server.currentTime = 200
            server.progressTrackIndex = 0
            server.progressTime = 200
            server.progressUpdatedAt = server.lastPlayedAt
        }
        if ProcessInfo.processInfo.arguments.contains("-e2e-moment-search") {
            let orphan = Audiobook(title: "E2E Missing Audio", author: "Fixture Author",
                                   folderName: "E2E-Missing-Audio", totalDuration: 300)
            orphan.isDownloaded = false
            orphan.id = FixtureID.missingAudioBook
            context.insert(orphan)
            // Local audio for track 1 only: the missing track 2 file keeps the book downloaded, as
            // a synced row looks before orphan detection checks this device.
            let partial = Audiobook(title: "E2E Partial Audio", author: "Fixture Author",
                                    folderName: "E2E-Partial-Audio", totalDuration: 600)
            context.insert(partial)
            let partialDirectory = LibraryMutationTransaction.defaultAudiobooksRoot()
                .appendingPathComponent(partial.folderName, isDirectory: true)
            try FileManager.default.createDirectory(at: partialDirectory, withIntermediateDirectories: true)
            try silenceWAV(seconds: 300).write(to: partialDirectory.appendingPathComponent("chapter-0.wav"))
            for index in 0..<2 {
                let partialTrack = AudioTrack(title: "E2E Partial \(index + 1)", originalFileName: "chapter-\(index).wav",
                                              storedFileName: "chapter-\(index).wav", orderIndex: index, duration: 300,
                                              audiobook: partial)
                context.insert(partialTrack)
                partial.tracks.append(partialTrack)
            }
            // A streaming Audiobookshelf book kept after disconnect: no credentials can play it.
            let serverBook = Audiobook(title: "E2E Server Book", author: "Fixture Author",
                                       folderName: "E2E-Server-Book", totalDuration: 300)
            serverBook.isDownloaded = false
            serverBook.absItemID = "e2e-disconnected"
            context.insert(serverBook)
            let serverTrack = AudioTrack(title: "E2E Server Chapter", originalFileName: "server.mp3",
                                         storedFileName: "server.mp3", orderIndex: 0, duration: 300,
                                         audiobook: serverBook)
            serverTrack.remoteURLString = "http://127.0.0.1:9/api/items/e2e-disconnected/file/1"
            context.insert(serverTrack)
            serverBook.tracks.append(serverTrack)
            let searchMoments = [
                Moment(trackIndex: 1, time: 45, label: "E2E Harbor", audiobook: book,
                       quoteLine: "The lantern shone across the harbor."),
                Moment(trackIndex: 0, time: 90, label: "E2E Arrival", audiobook: secondBook,
                       characters: ["Ariadne"]),
                Moment(trackIndex: 0, time: 120, label: "E2E Café", audiobook: secondBook),
                Moment(trackIndex: 0, time: 150, label: "E2E Unrelated", audiobook: secondBook),
                {
                    let entry = Moment(trackIndex: 0, time: 30, label: "E2E Orphan", audiobook: orphan)
                    entry.id = FixtureID.orphanMoment
                    return entry
                }(),
                Moment(trackIndex: 0, time: 60, label: "E2E Server Moment", audiobook: serverBook),
                Moment(trackIndex: 1, time: 20, label: "E2E Missing Track", audiobook: partial),
            ]
            for entry in searchMoments {
                context.insert(entry)
                entry.audiobook?.moments.append(entry)
            }
        }
        if ProcessInfo.processInfo.arguments.contains("-e2e-cloud-audio") {
            try seedCloudOnlyBooks(context)
        }
        if ProcessInfo.processInfo.arguments.contains("-e2e-library-mix") {
            try seedLibraryMix(context)
        }
        if downloadCardsEnabled {
            try seedDownloadCardBooks(context)
        }
        if E2EDownloadedAudioFixtures.enabled {
            try E2EDownloadedAudioFixtures.seedFiles()
            try E2EDownloadedAudioFixtures.seedRecords(context)
        }
        let calendar = Calendar.current
        if ProcessInfo.processInfo.arguments.contains("-e2e-reading-streak-yesterday") {
            // Three-day streak ending yesterday with no rows today, exercising the streak grace copy.
            for daysAgo in 1...3 {
                let date = sessionDate(daysAgo: daysAgo, calendar: calendar)
                context.insert(ReadingSession(
                    date: date, dayKey: ReadingSession.makeDayKey(date: date, calendar: calendar), hour: 20,
                    minutes: 25, bookID: book.id, bookTitle: book.title, bookAuthor: book.author,
                    isFreeBook: false,
                    createdAt: realisticCreatedAt(date: date, hour: 20, minutes: 25, calendar: calendar)))
            }
        } else {
            let today = calendar.startOfDay(for: .now)
            context.insert(ReadingSession(
                date: today, dayKey: ReadingSession.makeDayKey(date: today, calendar: calendar),
                hour: 10, minutes: 42, bookID: book.id,
                bookTitle: book.title, bookAuthor: book.author, isFreeBook: false,
                createdAt: realisticCreatedAt(date: today, hour: 10, minutes: 42, calendar: calendar)))
        }
        for row in catalogRows {
            context.insert(LibriVoxBook(id: row.id, title: row.title, authorDisplay: row.author,
                                        bookDescription: row.description, language: row.language,
                                        totalTimeSecs: row.seconds, genres: row.genres))
        }
        try context.save()
        try Data().write(to: marker)
    }

    /// Eight more books for the library search, filter, sort and list tests, beside the two
    /// standard ones (not started, downloaded, own). Together they cover every cell the filters
    /// split on, and each has one distinguishing trait the tests lean on:
    /// - `E2E Finished Book`: finished; the author's "Zoë Müller" folds to "zoe muller".
    /// - `E2E In Progress Book`: a progress marker, 30 s of 120 s left, in the "Road Trip" list.
    /// - `E2E Listened Only Book`: 20 s in but no progress marker (listening without Mark Progress),
    ///   so only `listenedDuration` says it has been started. In Up Next.
    /// - `E2E Harbour One`, `Two`, `Ten`: series "Harbour Chronicles", books 1, 2 and 10, whose title
    ///   order (One, Ten, Two) differs from their series order. All three are in the "Harbour Reads"
    ///   list, so a List filter isolates them for an order check, and One is also in "Road Trip".
    /// - `E2E Free Stream Book`: a LibriVox book kept as a stream, no files here.
    /// - `E2E Shelf Server Book`: a streaming Audiobookshelf book, no files here. Its item id is
    ///   not the fake server's, so a signed-in launch doesn't fetch it. Don't combine with
    ///   `-e2e-moment-search` or `-e2e-welcome-server-book` (other `E2E Server Book` rows).
    /// The streaming rows point at port 9, which refuses connections, so a stray Play fails fast.
    private static func seedLibraryMix(_ context: ModelContext) throws {
        let day: TimeInterval = 86_400
        func ownBook(_ title: String, author: String, folder: String, tracks: [Int],
                     setUp: (Audiobook) -> Void = { _ in }) throws -> Audiobook {
            let book = Audiobook(title: title, author: author, folderName: folder,
                                 totalDuration: Double(tracks.reduce(0, +)))
            context.insert(book)
            let directory = LibraryMutationTransaction.defaultAudiobooksRoot()
                .appendingPathComponent(folder, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for (index, seconds) in tracks.enumerated() {
                let name = "chapter-\(index).wav"
                try silenceWAV(seconds: seconds).write(to: directory.appendingPathComponent(name))
                let track = AudioTrack(title: "\(title) Chapter \(index + 1)", originalFileName: name,
                                       storedFileName: name, orderIndex: index, duration: Double(seconds),
                                       audiobook: book)
                context.insert(track)
                book.tracks.append(track)
            }
            setUp(book)
            return book
        }

        _ = try ownBook("E2E Finished Book", author: "Zoë Müller", folder: "E2E-Finished-Book", tracks: [60]) {
            $0.isFinished = true
            $0.currentTime = 60
            $0.progressTrackIndex = 0
            $0.progressTime = 60
            $0.lastPlayedAt = Date.now.addingTimeInterval(-2 * day)
        }
        _ = try ownBook("E2E In Progress Book", author: "Marcus Lane", folder: "E2E-In-Progress-Book",
                        tracks: [60, 60]) {
            $0.currentTrackIndex = 1
            $0.currentTime = 30
            $0.progressTrackIndex = 1
            $0.progressTime = 30
            $0.lastPlayedAt = Date.now.addingTimeInterval(-1 * day)
            $0.listNames = ["Road Trip"]
        }
        _ = try ownBook("E2E Listened Only Book", author: "Nora Fields", folder: "E2E-Listened-Only-Book",
                        tracks: [180]) {
            $0.currentTime = 20
            $0.lastPlayedAt = Date.now.addingTimeInterval(-3 * day)
            $0.listNames = ["Up Next"]
        }
        for (title, folder, number, seconds) in [("E2E Harbour One", "E2E-Harbour-One", "1", 200),
                                                 ("E2E Harbour Two", "E2E-Harbour-Two", "2", 220),
                                                 ("E2E Harbour Ten", "E2E-Harbour-Ten", "10", 240)] {
            _ = try ownBook(title, author: "Series Author", folder: folder, tracks: [seconds]) {
                $0.seriesName = "Harbour Chronicles"
                $0.seriesSequence = number
                $0.listNames = number == "1" ? ["Road Trip", "Harbour Reads"] : ["Harbour Reads"]
            }
        }

        let stream = Audiobook(title: "E2E Free Stream Book", author: "Free Author",
                               folderName: "E2E-Free-Stream-Book", totalDuration: 120,
                               isFreeBook: true, isDownloaded: false)
        context.insert(stream)
        for index in 0..<2 {
            let track = AudioTrack(title: "E2E Free Stream Chapter \(index + 1)",
                                   originalFileName: "free-stream-\(index).mp3", storedFileName: "",
                                   orderIndex: index, duration: 60, audiobook: stream)
            track.remoteURLString = "http://127.0.0.1:9/e2e-free-stream-\(index).mp3"
            context.insert(track)
            stream.tracks.append(track)
        }

        let server = Audiobook(title: "E2E Shelf Server Book", author: "Server Author",
                               folderName: "E2E-Shelf-Server-Book", totalDuration: 120)
        server.isDownloaded = false
        server.absItemID = "e2e-shelf-server"
        context.insert(server)
        let serverTrack = AudioTrack(title: "E2E Shelf Server Chapter", originalFileName: "shelf-server.mp3",
                                     storedFileName: "shelf-server.mp3", orderIndex: 0, duration: 120,
                                     audiobook: server)
        serverTrack.remoteURLString = "http://127.0.0.1:9/api/items/e2e-shelf-server/file/1"
        context.insert(serverTrack)
        server.tracks.append(serverTrack)
    }

    // MARK: - Download cards (`-e2e-download-cards`)

    /// `-e2e-download-cards` puts every Library download state on screen without a network: a
    /// scripted LibriVox coordinator replaces the background one, and an Audiobookshelf job is held.
    /// - `Treasure Island` (449): a streaming free book downloading, 42 %.
    /// - `Frankenstein, or The Modern Prometheus` (381): a streaming free book whose download
    ///   failed. Retry runs to completion in about three seconds.
    /// - `War of the Worlds` (436): a fresh download with no book yet, 18 %, so a placeholder card.
    /// - `Dracula` (271): a fresh download still preparing, a placeholder with a spinning arc.
    /// - `E2E Download Server Book`: an Audiobookshelf book downloading, 63 %, held there.
    /// `-e2e-download-cards-finish <seconds>` runs Treasure Island and War of the Worlds to 100 %
    /// that long after launch; War of the Worlds then becomes a book and its placeholder leaves.
    static var downloadCardsEnabled: Bool {
        enabled && ProcessInfo.processInfo.arguments.contains("-e2e-download-cards")
    }

    enum DownloadCards {
        static let downloadingID = "449"
        static let failingID = "381"
        static let freshID = "436"
        static let preparingID = "271"
        static let serverBookID = UUID(uuidString: "E2E00000-0000-4000-8000-000000000004")!
        static let serverJobID = UUID(uuidString: "E2E00000-0000-4000-8000-000000000204")!
        static let failureMessage = "Couldn't reach LibriVox. Check your connection and try again."

        /// Where each scripted download starts: (completed tracks, total tracks, current fraction).
        static let startingPoints: [String: (completed: Int, total: Int, fraction: Double)] = [
            downloadingID: (1, 3, 0.26),
            freshID: (0, 5, 0.9),
            failingID: (0, 2, 0),
        ]
    }

    static func downloadCardsCoordinator(modelContext: ModelContext) -> LibriVoxDownloadCoordinating? {
        downloadCardsEnabled ? E2EDownloadCardsCoordinator(modelContext: modelContext) : nil
    }

    private static func seedDownloadCardBooks(_ context: ModelContext) throws {
        func streamingFreeBook(_ catalogID: String, title: String, author: String, seconds: Int,
                               tracks: Int, folder: String) {
            let book = Audiobook(title: title, author: author, folderName: folder,
                                 totalDuration: Double(seconds), isFreeBook: true,
                                 catalogId: catalogID, isDownloaded: false)
            context.insert(book)
            for index in 0..<tracks {
                let track = AudioTrack(title: "\(title) Chapter \(index + 1)",
                                       originalFileName: "\(folder)-\(index).mp3", storedFileName: "",
                                       orderIndex: index, duration: Double(seconds / tracks), audiobook: book)
                track.remoteURLString = "http://127.0.0.1:9/e2e-download-\(catalogID)-\(index).mp3"
                context.insert(track)
                book.tracks.append(track)
            }
        }
        streamingFreeBook(DownloadCards.downloadingID, title: "Treasure Island", author: "Robert Louis Stevenson",
                          seconds: 25200, tracks: 3, folder: "E2E-Download-Treasure-Island")
        streamingFreeBook(DownloadCards.failingID, title: "Frankenstein, or The Modern Prometheus",
                          author: "Mary Shelley", seconds: 30600, tracks: 2, folder: "E2E-Download-Frankenstein")

        let server = Audiobook(title: "E2E Download Server Book", author: "Server Author",
                               folderName: "E2E-Download-Server-Book", totalDuration: 480,
                               absItemID: "e2e-download-server", isDownloaded: false)
        server.id = DownloadCards.serverBookID
        context.insert(server)
        for index in 0..<4 {
            let track = AudioTrack(title: "E2E Download Server Chapter \(index + 1)",
                                   originalFileName: "\(index).mp3", storedFileName: "\(index).mp3",
                                   orderIndex: index, duration: 120, audiobook: server)
            track.remoteURLString = "http://127.0.0.1:9/api/items/e2e-download-server/file/\(index)"
            context.insert(track)
            server.tracks.append(track)
        }
    }

    /// Starts the scripted downloads. Runs on every launch with the flag, after the managers exist.
    static func startDownloadCards(libriVox manager: LibriVoxDownloadManager, context: ModelContext) {
        guard downloadCardsEnabled else { return }
        let books = (try? context.fetch(FetchDescriptor<Audiobook>())) ?? []
        func existing(_ catalogID: String) -> LibriVoxDownloadManager.Target? {
            books.first { $0.catalogId == catalogID }.map { .existing(audiobookID: $0.id) }
        }
        let requests: [(String, String, LibriVoxDownloadManager.Target?)] = [
            (DownloadCards.downloadingID, "Treasure Island", existing(DownloadCards.downloadingID)),
            (DownloadCards.failingID, "Frankenstein, or The Modern Prometheus", existing(DownloadCards.failingID)),
            (DownloadCards.freshID, "War of the Worlds", .fresh),
            (DownloadCards.preparingID, "Dracula", .fresh),
        ]
        for (catalogID, title, target) in requests {
            guard let target else { continue }
            manager.start(request: .init(catalogID: catalogID, metadata: .init(title: title), target: target))
        }

        guard let server = books.first(where: { $0.id == DownloadCards.serverBookID }),
              let host = URL(string: "http://127.0.0.1:9") else { return }
        var job = ABSDownloadJob(
            id: DownloadCards.serverJobID,
            bookID: server.id,
            title: server.title,
            server: host,
            username: "e2e-reader",
            tracks: server.sortedTracks.enumerated().compactMap { index, track in
                track.remoteURL.map { .init(id: track.id, url: $0, name: "\(index).mp3") }
            }
        )
        job.completed = [0, 1]
        ABSDownloadManager.shared.e2eHold(job, fraction: 0.52)
    }

    /// Another device's sync, as CloudKit would deliver it. The synced record still carries the
    /// legacy download flag, and another iPhone (or an older app) writes its own answer there.
    /// `-e2e-other-device-flags` writes the opposite of this device's files into every record,
    /// the worst case. `-e2e-forget-device-downloads` also drops this device's own answers, as on
    /// the first launch after the update. `-e2e-other-device-import-after <seconds>` repeats the
    /// flags mid-session and runs what a finished CloudKit import runs. Each pass appends what it
    /// saw to `E2EFixtures/other-device-imports.json`.
    static func applyOtherDeviceSync(_ container: ModelContainer) throws {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-e2e-other-device-flags") else { return }
        try writeOtherDeviceFlags(container.mainContext, pass: "launch")
        if arguments.contains("-e2e-forget-device-downloads") {
            DeviceDownloadState.shared.e2eForgetAll()
        }
        if let delay = argument("-e2e-other-device-import-after").flatMap(Double.init) {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(delay))
                try? writeOtherDeviceFlags(container.mainContext, pass: "import")
                await OrphanDetectionService.run(modelContainer: container)
                try? recordOtherDeviceImport(container.mainContext, pass: "after-import")
            }
        }
    }

    private static func writeOtherDeviceFlags(_ context: ModelContext, pass: String) throws {
        for book in try context.fetch(FetchDescriptor<Audiobook>()) {
            book.e2eSetSyncedDownloadedFlag(!book.hasLocalAudio())
        }
        try context.save()
        try recordOtherDeviceImport(context, pass: pass)
    }

    private static func recordOtherDeviceImport(_ context: ModelContext, pass: String) throws {
        let url = try storeDirectoryWithoutReset().appendingPathComponent("other-device-imports.json")
        var log = (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) as? [[String: Any]] ?? []
        let books = try context.fetch(FetchDescriptor<Audiobook>()).sorted { $0.folderName < $1.folderName }
        log.append([
            "pass": pass,
            "books": books.map { book in
                ["folder": book.folderName,
                 "filesHere": book.hasLocalAudio(),
                 "downloadedHere": book.isDownloaded,
                 "inLibrary": book.isInActiveLibrary] as [String: Any]
            },
        ])
        try JSONSerialization.data(withJSONObject: log, options: [.prettyPrinted, .sortedKeys]).write(to: url)
    }

    /// Two own books synced from another device without their audio: one whose audio that device
    /// stored in iCloud (Download), and one it didn't (Locate…).
    private static func seedCloudOnlyBooks(_ context: ModelContext) throws {
        let root = try fakeICloudDriveRoot()
        var remoteKeys: [String] = []
        for (title, folder, inCloud) in [("E2E Cloud Book", "E2E-Cloud-Book", true),
                                         ("E2E Locate Book", "E2E-Locate-Book", false)] {
            let book = Audiobook(title: title, author: "Fixture Author", folderName: folder,
                                 totalDuration: 60, isDownloaded: false)
            context.insert(book)
            let cloudFolder = root.appendingPathComponent(folder, isDirectory: true)
            if inCloud { try FileManager.default.createDirectory(at: cloudFolder, withIntermediateDirectories: true) }
            for index in 0..<2 {
                let name = "00\(index + 1)-part-\(index + 1).wav"
                let track = AudioTrack(title: "\(title) Part \(index + 1)", originalFileName: "part-\(index + 1).wav",
                                       storedFileName: name, orderIndex: index, duration: 30, audiobook: book)
                context.insert(track)
                book.tracks.append(track)
                if inCloud {
                    try silenceWAV(seconds: 30).write(to: cloudFolder.appendingPathComponent(name))
                    remoteKeys.append(CloudAudioPlan.key(folder, name))
                }
            }
        }
        try E2ECloudAudioBackend.writeRemoteOnly(remoteKeys, root: root)
    }

    /// Every curated classic (so any day's pick resolves), the full Love & Society shelf, an
    /// alternate recording of Pride and Prejudice, and one German book for the language filter.
    /// IDs match the live feed; e2e/fake-librivox serves the same rows when tests go "online".
    private static let catalogRows: [(id: String, title: String, author: String, description: String,
                                      language: String, seconds: Int, genres: [String])] = [
        ("253", "Pride and Prejudice", "Jane Austen", "An offline cached public-domain classic.",
         "English", 47204, ["General Fiction"]),
        ("314", "Adventures of Sherlock Holmes", "Arthur Conan Doyle", "Twelve cases from Baker Street.",
         "English", 37800, ["Detective Fiction"]),
        ("133", "Jane Eyre", "Charlotte Brontë", "An orphan governess and Thornfield Hall.",
         "English", 68400, ["Romance"]),
        ("381", "Frankenstein, or The Modern Prometheus", "Mary Shelley", "A creature and its maker.",
         "English", 30600, ["Horror & Supernatural Fiction"]),
        ("271", "Dracula", "Bram Stoker", "Letters and diaries from Transylvania.",
         "English", 55800, ["Horror & Supernatural Fiction"]),
        ("449", "Treasure Island", "Robert Louis Stevenson", "A map, a cook and a mutiny.",
         "English", 25200, ["Action & Adventure Fiction"]),
        ("436", "War of the Worlds", "H. G. Wells", "Cylinders fall on Surrey.",
         "English", 22800, ["Science Fiction"]),
        ("510", "Tale of Two Cities", "Charles Dickens", "London, Paris and the Revolution.",
         "English", 57600, ["Historical Fiction"]),
        ("661", "Persuasion", "Jane Austen", "Anne Elliot, eight years later.",
         "English", 30000, ["Romance"]),
        ("620", "Sense and Sensibility", "Jane Austen", "Two Dashwood sisters.",
         "English", 42000, ["Romance"]),
        ("86", "Emma", "Jane Austen", "Highbury's matchmaker.",
         "English", 57000, ["Romance"]),
        ("911", "Wuthering Heights", "Emily Brontë", "The moors and Heathcliff.",
         "English", 44000, ["Romance"]),
        ("2531", "Pride and Prejudice (version 2)", "Jane Austen", "A second full-cast recording.",
         "English", 45000, ["General Fiction"]),
        ("1203", "Die Verwandlung", "Franz Kafka", "Gregor Samsa erwacht als Ungeziefer.",
         "German", 7200, ["Short Stories"]),
    ]

    /// The file the DEBUG import button hands to the import pipeline. `-e2e-import-file <name>`
    /// picks a file the test copied into the fixture directory (for example a chaptered M4B);
    /// otherwise a generated 123-second WAV.
    static func importSource() throws -> URL {
        let arguments = ProcessInfo.processInfo.arguments
        if let name = argument("-e2e-import-folder") {
            return try importFolder(named: name)
        }
        if let index = arguments.firstIndex(of: "-e2e-import-file"), arguments.indices.contains(index + 1) {
            let name = (arguments[index + 1] as NSString).lastPathComponent
            return try storeDirectoryWithoutReset().appendingPathComponent(name)
        }
        let url = try storeDirectoryWithoutReset().appendingPathComponent("E2E Import.wav")
        try silenceWAV(seconds: 123).write(to: url)
        return url
    }

    /// `-e2e-import-folder <name>` makes the import button hand the pipeline a folder named
    /// `<name>` in the fixture directory. A folder the test copied in is used as it is; otherwise
    /// the app builds one, so the test needs no files of its own:
    ///
    /// - default: a two-disc book plus the junk a real folder holds. `Disc 1/Chapter 1.wav` (1 min),
    ///   `Disc 1/Chapter 2.wav` (2 min), `Disc 1/Chapter 10.wav` (4 min), `Disc 2/Chapter 1.wav`
    ///   (5 min), `.DS_Store`, `notes.txt`, `__MACOSX/._x.wav`, and `broken.mp3`
    ///   (text that is not audio, the one file the sheet reports as skipped). The lengths are whole
    ///   minutes because the sheet's total length has minute resolution. Natural order puts
    ///   Chapter 10 after Chapter 2.
    /// - `-e2e-import-folder-files <n>`: instead `n` flat two-second WAVs (`Track 001.wav`…), enough
    ///   that preparing takes visible time, for cancelling from the banner.
    /// - `-e2e-import-folder-megabytes <n>` (under 4096, a WAV header counts to 4 GiB): instead three `n` MB WAVs (`Part 1.wav`…), sparse on
    ///   disk, so the copy runs long enough to see its progress and to cancel it.
    private static func importFolder(named name: String) throws -> URL {
        let folderName = (name as NSString).lastPathComponent
        let fileManager = FileManager.default
        let folder = try storeDirectoryWithoutReset().appendingPathComponent(folderName, isDirectory: true)
        let isGenerated = argument("-e2e-import-folder-files") != nil || argument("-e2e-import-folder-megabytes") != nil
            || !fileManager.fileExists(atPath: folder.path)
        guard isGenerated else { return folder }
        try? fileManager.removeItem(at: folder)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        if let count = argument("-e2e-import-folder-files").flatMap(Int.init) {
            for number in 1...max(count, 1) {
                try silenceWAV(seconds: 2).write(to: folder.appendingPathComponent(String(format: "Track %03d.wav", number)))
            }
            return folder
        }
        if let megabytes = argument("-e2e-import-folder-megabytes").flatMap(Int.init) {
            for number in 1...3 {
                try writeSparseWAV(megabytes: megabytes, to: folder.appendingPathComponent("Part \(number).wav"))
            }
            return folder
        }
        let parts: [(path: String, seconds: Int)] = [
            ("Disc 1/Chapter 1.wav", 60), ("Disc 1/Chapter 2.wav", 120),
            ("Disc 1/Chapter 10.wav", 240), ("Disc 2/Chapter 1.wav", 300),
        ]
        for part in parts {
            let url = folder.appendingPathComponent(part.path)
            try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try silenceWAV(seconds: part.seconds).write(to: url)
        }
        try Data("junk".utf8).write(to: folder.appendingPathComponent(".DS_Store"))
        try Data("liner notes".utf8).write(to: folder.appendingPathComponent("notes.txt"))
        try Data("not audio at all, only text".utf8).write(to: folder.appendingPathComponent("broken.mp3"))
        let resourceFork = folder.appendingPathComponent("__MACOSX", isDirectory: true)
        try fileManager.createDirectory(at: resourceFork, withIntermediateDirectories: true)
        try silenceWAV(seconds: 2).write(to: resourceFork.appendingPathComponent("._x.wav"))
        return folder
    }

    /// A valid WAV header declaring `megabytes` MB of 8 kHz audio, followed by a hole: creating it is
    /// instant, and the import's copy still reads and writes every byte.
    static func writeSparseWAV(megabytes: Int, to url: URL) throws {
        let byteCount = megabytes * 1_048_576
        var header = silenceWAV(seconds: 0)
        func patch(_ offset: Int, _ value: UInt32) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { header.replaceSubrange(offset..<offset + 4, with: $0) }
        }
        patch(4, UInt32(byteCount + 36))
        patch(40, UInt32(byteCount))
        try header.write(to: url)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.truncate(atOffset: UInt64(header.count + byteCount))
    }

    private static var openInDelivered = false
    private static var lateOpenInDelivered = false

    /// `-e2e-open-in <name>[,<name>…]` simulates Open In on a cold launch: each name is a file in the
    /// fixture directory, handed to `UnpagedRouter.receiveFile` once. A name with no file there gets a
    /// generated WAV (3 s, 4 s, 5 s… in order), so a test needs no files of its own.
    static func openInFiles() -> [URL] {
        guard !openInDelivered, let names = argument("-e2e-open-in") else { return [] }
        openInDelivered = true
        return openInURLs(names: names)
    }

    /// `-e2e-open-in-late <name>[,<name>…]` is the same hand-over after `-e2e-open-in-late-after <seconds>`
    /// (default 8), so a second Open In reaches the app while its import sheet is already up.
    static func lateOpenInFiles() async -> [URL] {
        guard !lateOpenInDelivered, let names = argument("-e2e-open-in-late") else { return [] }
        lateOpenInDelivered = true
        let delay = argument("-e2e-open-in-late-after").flatMap(Double.init) ?? 8
        try? await Task.sleep(for: .seconds(delay))
        return openInURLs(names: names)
    }

    private static func openInURLs(names: String) -> [URL] {
        guard let directory = try? storeDirectoryWithoutReset() else { return [] }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return names.split(separator: ",").enumerated().map { index, name in
            let url = directory.appendingPathComponent((String(name) as NSString).lastPathComponent)
            if !FileManager.default.fileExists(atPath: url.path) {
                try? silenceWAV(seconds: 3 + index).write(to: url)
            }
            return url
        }
    }

    private static func sessionDate(daysAgo: Int, calendar: Calendar = .current) -> Date {
        let today = calendar.startOfDay(for: .now)
        return calendar.date(byAdding: .day, value: -daysAgo, to: today) ?? today
    }

    private static func realisticCreatedAt(date: Date, hour: Int, minutes: Int, calendar: Calendar = .current) -> Date {
        let atHour = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: date) ?? date
        return calendar.date(byAdding: .minute, value: minutes, to: atHour) ?? atHour
    }

    private static func storeDirectoryWithoutReset() throws -> URL {
        let support = try FileManager.default.url(for: .applicationSupportDirectory,
                                                 in: .userDomainMask, appropriateFor: nil, create: true)
        return support.appendingPathComponent("E2EFixtures", isDirectory: true)
    }

    /// Real PCM audio exercises AVPlayer, track transitions, seeking and EQ without downloads.
    static func silenceWAV(seconds: Int) -> Data {
        let samples = seconds * 8_000
        let byteCount = UInt32(samples * 2)
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func integer<T: FixedWidthInteger>(_ value: T) {
            var little = value.littleEndian
            withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
        }
        text("RIFF"); integer(byteCount + 36); text("WAVEfmt ")
        integer(UInt32(16)); integer(UInt16(1)); integer(UInt16(1))
        integer(UInt32(8_000)); integer(UInt32(16_000)); integer(UInt16(2)); integer(UInt16(16))
        text("data"); integer(byteCount)
        data.append(Data(count: Int(byteCount)))
        return data
    }
}

extension View {
    /// Applies `-e2e-root-width <points>`; a no-op without it and in shipping builds (this file is DEBUG-only).
    @MainActor @ViewBuilder
    func e2eRootWidth() -> some View {
        if let width = E2EFixtures.rootWidth {
            frame(maxWidth: width)
        } else {
            self
        }
    }
}

struct E2EWelcomeRecapProvider: RecapProviding {
    let text: String
    func generateRecap(transcript: String, context: AIPassageContext, includeProgressHeadline: Bool) async throws -> RecapGenerationResult {
        await MainActor.run { E2EFixtures.welcomeRecapCalls += 1 }
        return RecapGenerationResult(recap: text, progressHeadline: "At the harbour")
    }
}

struct E2EDecliningMomentAnalyzer: MomentAnalyzing {
    func analyzeMoment(transcript: String, context: AIPassageContext) async throws -> MomentAnalysis {
        throw MomentNamingError.declined
    }
}

struct E2EWelcomeTranscriber: SegmentTranscribing {
    var text = "The traveller reached the harbour."

    func transcribeSegment(fileURL: URL, startSeconds: Double, endSeconds: Double) async throws -> String {
        text
    }
}

/// The LibriVox coordinator `-e2e-download-cards` runs instead of the background one. Each catalog
/// id follows a script (`E2EFixtures.DownloadCards`), so the cards' states are deterministic.
@MainActor
final class E2EDownloadCardsCoordinator: LibriVoxDownloadCoordinating {
    struct ScriptedFailure: LocalizedError {
        var errorDescription: String? { E2EFixtures.DownloadCards.failureMessage }
    }

    private let modelContext: ModelContext
    private var sink: (@MainActor (LibriVoxDownloadCoordinatorEvent) -> Void)?
    private var sweeps: [String: Task<Void, Never>] = [:]

    init(modelContext: ModelContext) {
        self.modelContext = modelContext
    }

    var restoredJobs: [LibriVoxDownloadJob] { [] }

    func setEventSink(_ sink: @escaping @MainActor (LibriVoxDownloadCoordinatorEvent) -> Void) {
        self.sink = sink
    }

    func start(_ request: LibriVoxDownloadManager.Request, attemptID: UUID) async throws {
        typealias Cards = E2EFixtures.DownloadCards
        switch request.catalogID {
        case Cards.preparingID:
            // Preparing until cancelled; the manager's cancel cancels this task.
            try await Task.sleep(for: .seconds(86_400))
        case Cards.failingID:
            try await Task.sleep(for: .milliseconds(300))
            throw ScriptedFailure()
        default:
            guard let point = Cards.startingPoints[request.catalogID] else { return }
            emit(request.catalogID, attemptID, progress: Self.progress(of: point), total: point.total)
            if let delay = E2EFixtures.argument("-e2e-download-cards-finish").flatMap(Double.init) {
                sweep(request, attemptID: attemptID, from: Self.progress(of: point), total: point.total,
                      after: delay)
            }
        }
    }

    func cancel(catalogID: String, attemptID: UUID) async {
        sweeps.removeValue(forKey: catalogID)?.cancel()
    }

    func retry(_ request: LibriVoxDownloadManager.Request, attemptID: UUID) async throws {
        let total = E2EFixtures.DownloadCards.startingPoints[request.catalogID]?.total ?? 2
        sweep(request, attemptID: attemptID, from: 0, total: total, after: 0.6)
    }

    func reconcile() async {}

    private static func progress(of point: (completed: Int, total: Int, fraction: Double)) -> Double {
        (Double(point.completed) + point.fraction) / Double(point.total)
    }

    private func emit(_ catalogID: String, _ attemptID: UUID, progress: Double, total: Int) {
        let done = Double(total) * min(1, max(0, progress))
        let completed = min(total, Int(done.rounded(.down)))
        sink?(.progress(catalogID: catalogID, attemptID: attemptID, completed: completed, total: total,
                        currentTrackFraction: completed == total ? 0 : done - Double(completed)))
    }

    /// Climbs to 100 % in uneven steps, as a real transfer does, then completes. A fresh download
    /// becomes a streaming free book first, as finishing one adds the book.
    private func sweep(_ request: LibriVoxDownloadManager.Request, attemptID: UUID, from start: Double,
                       total: Int, after delay: Double) {
        sweeps[request.catalogID]?.cancel()
        sweeps[request.catalogID] = Task { [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
                var progress = start
                let steps = [0.07, 0.11, 0.05, 0.13, 0.09, 0.12, 0.06, 0.14, 0.1, 0.08, 0.15, 0.12]
                var index = 0
                while progress < 1 {
                    try await Task.sleep(for: .milliseconds(260))
                    progress = min(1, progress + steps[index % steps.count])
                    index += 1
                    self?.emit(request.catalogID, attemptID, progress: progress, total: total)
                }
                try await Task.sleep(for: .milliseconds(200))
                if request.target == .fresh { self?.addFinishedFreshBook(request) }
                self?.sink?(.completed(catalogID: request.catalogID, attemptID: attemptID))
            } catch {}
        }
    }

    private func addFinishedFreshBook(_ request: LibriVoxDownloadManager.Request) {
        let catalogID = request.catalogID
        var descriptor = FetchDescriptor<LibriVoxBook>(predicate: #Predicate { $0.id == catalogID })
        descriptor.fetchLimit = 1
        let catalog = try? modelContext.fetch(descriptor).first
        let book = Audiobook(title: request.metadata.title, author: catalog?.authorDisplay ?? "",
                             folderName: "E2E-Download-\(catalogID)",
                             totalDuration: Double(catalog?.totalTimeSecs ?? 0), isFreeBook: true,
                             catalogId: catalogID, isDownloaded: false)
        modelContext.insert(book)
        let track = AudioTrack(title: "\(request.metadata.title) Chapter 1", originalFileName: "1.mp3",
                               storedFileName: "", orderIndex: 0, duration: book.totalDuration, audiobook: book)
        track.remoteURLString = "http://127.0.0.1:9/e2e-download-\(catalogID)-0.mp3"
        modelContext.insert(track)
        book.tracks.append(track)
        try? modelContext.save()
    }
}

#endif
