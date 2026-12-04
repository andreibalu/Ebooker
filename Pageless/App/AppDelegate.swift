//
//  AppDelegate.swift
//  Pageless
//

import CarPlay
import CoreData
import OSLog
import SwiftData
import UIKit

private let carPlayLog = Logger(subsystem: "andreibaludev.Pageless", category: "CarPlay")

@MainActor
final class BackgroundSessionCompletionRegistry {
    private var handlers: [String: [() -> Void]] = [:]
    private var pendingReleases: Set<String> = []
    private var restorationReady: Set<String> = []
    private var consumed: Set<String> = []
    private var activeCycles: Set<String> = []

    func beginCycle(for identifier: String) {
        guard !activeCycles.contains(identifier) else { return }
        activeCycles.insert(identifier)
        restorationReady.remove(identifier)
        consumed.remove(identifier)
    }

    private func consumeHandlers(for identifier: String) -> (() -> Void)? {
        guard let handlers = handlers.removeValue(forKey: identifier), !handlers.isEmpty else {
            return nil
        }
        consumed.insert(identifier)
        activeCycles.remove(identifier)
        return {
            handlers.forEach { $0() }
        }
    }

    @discardableResult
    func store(_ handler: @escaping () -> Void, for identifier: String) -> (() -> Void)? {
        guard !consumed.contains(identifier) else { return nil }
        handlers[identifier, default: []].append(handler)
        if pendingReleases.contains(identifier), restorationReady.contains(identifier) {
            pendingReleases.remove(identifier)
            return consumeHandlers(for: identifier)
        }
        return nil
    }

    func take(for identifier: String) -> (() -> Void)? {
        consumeHandlers(for: identifier)
    }

    func requestCompletion(for identifier: String) -> (() -> Void)? {
        guard !consumed.contains(identifier) else { return nil }
        if !handlers[identifier, default: []].isEmpty {
            guard restorationReady.contains(identifier) else {
                pendingReleases.insert(identifier)
                return nil
            }
            pendingReleases.remove(identifier)
            return consumeHandlers(for: identifier)
        }
        pendingReleases.insert(identifier)
        return nil
    }

    @discardableResult
    func markRestorationReady(for identifier: String) -> (() -> Void)? {
        restorationReady.insert(identifier)
        guard pendingReleases.remove(identifier) != nil else { return nil }
        return consumeHandlers(for: identifier)
    }

    @discardableResult
    func markRestorationFailed(for identifier: String) -> (() -> Void)? {
        // Durable fail-closed outcome. Preserve release handshake.
        restorationReady.insert(identifier)
        guard pendingReleases.remove(identifier) != nil else { return nil }
        return consumeHandlers(for: identifier)
    }
}

/// Supplies the CarPlay scene configuration alongside SwiftUI `WindowGroup`.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    static weak var shared: AppDelegate?

    let modelContainer: ModelContainer
    let audioPlayer: AudioPlayerManager
    let freeBookDownloader: FreeBookDownloadService
    let libriVoxDownloadCoordinator: LibriVoxBackgroundDownloadCoordinator
    let libriVoxDownloadRuntime: LibriVoxDownloadRuntime
    private let backgroundSessionCompletionRegistry = BackgroundSessionCompletionRegistry()
    private var cloudKitImportObserver: NSObjectProtocol?

    override init() {
        // Synced models live in the default store and optionally back onto the user's private
        // CloudKit database. The LibriVox catalog cache (20k rows) is in a separate store and
        // never syncs — it refreshes from the LibriVox API on its own cadence.
        let syncedSchema = Schema([
            Audiobook.self,
            AudioTrack.self,
            Moment.self,
            ReadingSession.self,
        ])
        let localSchema = Schema([
            LibriVoxBook.self,
        ])

        let supportURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        try? FileManager.default.createDirectory(at: supportURL, withIntermediateDirectories: true)
        #if DEBUG
        let storeDirectory: URL
        if E2EFixtures.enabled {
            do { storeDirectory = try E2EFixtures.storeDirectory(in: supportURL) }
            catch { fatalError("Could not prepare E2E stores: \(error)") }
        } else { storeDirectory = supportURL }
        #else
        let storeDirectory = supportURL
        #endif
        let syncedStoreURL = storeDirectory.appendingPathComponent("default.store")
        let localStoreURL = storeDirectory.appendingPathComponent("librivox-catalog.store")

        #if DEBUG
        let syncEnabled = !E2EFixtures.enabled && IcloudSyncGate.isEnabled()
        #else
        let syncEnabled = IcloudSyncGate.isEnabled()
        #endif
        let syncedConfiguration = ModelConfiguration(
            "synced",
            schema: syncedSchema,
            url: syncedStoreURL,
            cloudKitDatabase: syncEnabled ? .private(IcloudSyncGate.containerIdentifier) : .none
        )
        let localConfiguration = ModelConfiguration(
            "local",
            schema: localSchema,
            url: localStoreURL,
            cloudKitDatabase: .none
        )

        do {
            self.modelContainer = try ModelContainer(
                for: Audiobook.self,
                AudioTrack.self,
                Moment.self,
                ReadingSession.self,
                LibriVoxBook.self,
                configurations: syncedConfiguration, localConfiguration
            )
        } catch {
            fatalError("Could not create ModelContainer: \(error)")
        }
        self.audioPlayer = AudioPlayerManager()
        self.freeBookDownloader = FreeBookDownloadService()
        #if DEBUG
        if E2EFixtures.enabled {
            // Resetting the fixture database must also discard jobs referencing its old IDs.
            self.libriVoxDownloadCoordinator = LibriVoxBackgroundDownloadCoordinator(
                modelContext: modelContainer.mainContext,
                store: LibriVoxDownloadManifestStore(
                    rootURL: storeDirectory.appendingPathComponent("DownloadJobs", isDirectory: true)
                ),
                fileManager: .default
            )
        } else {
            self.libriVoxDownloadCoordinator = LibriVoxBackgroundDownloadCoordinator(
                modelContext: modelContainer.mainContext
            )
        }
        #else
        self.libriVoxDownloadCoordinator = LibriVoxBackgroundDownloadCoordinator(
            modelContext: modelContainer.mainContext
        )
        #endif
        #if DEBUG
        let runtimeCoordinator: LibriVoxDownloadCoordinating = E2EFixtures.downloadCardsCoordinator(
            modelContext: modelContainer.mainContext
        ) ?? libriVoxDownloadCoordinator
        #else
        let runtimeCoordinator: LibriVoxDownloadCoordinating = libriVoxDownloadCoordinator
        #endif
        self.libriVoxDownloadRuntime = LibriVoxDownloadRuntime(
            coordinator: runtimeCoordinator,
            activityController: DownloadLiveActivityController(),
            isAppActive: { UIApplication.shared.applicationState == .active }
        )
        super.init()
        AppDelegate.shared = self
        // An `AudioPlaybackIntent` can launch the app in the background with no scene, so
        // `ContentView.onAppear` never runs. Without a store the player saves no progress, and
        // without the stored settings it ignores skip and resume intervals.
        audioPlayer.configureFromStorage(modelContext: modelContainer.mainContext)
        installIntentBridge()

        #if DEBUG
        if E2EFixtures.enabled {
            do {
                try E2EFixtures.seedIfNeeded(modelContainer.mainContext)
                try E2EFixtures.applyOtherDeviceSync(modelContainer)
            } catch { fatalError("Could not seed E2E fixtures: \(error)") }
        }
        #endif
        // Before any import can start: remove folders an interrupted import left behind. The Inbox
        // sweep runs from the root view (`UnpagedRouter.sweepLeftoverInboxFiles`) and keeps entries
        // younger than ten minutes, because a file opened in Unpaged on a cold launch is already in
        // the Inbox here.
        LibraryMutationTransaction.sweepInterruptedTransactions(rootURL: LibraryMutationTransaction.defaultAudiobooksRoot())
        ABSDownloadManager.shared.configure(context: modelContainer.mainContext)
        #if DEBUG
        E2EFixtures.startDownloadCards(
            libriVox: libriVoxDownloadRuntime.manager,
            context: modelContainer.mainContext
        )
        #endif
        ABSBookmarkSync.shared.configure(modelContainer: modelContainer)
        FingerprintBackfillService.runIfNeeded(modelContainer: modelContainer)
        OrphanDetectionService.runIfNeeded(modelContainer: modelContainer)
        CloudAudioStore.shared.start(modelContainer: modelContainer)
        SpotlightIndexingService.shared.start(container: modelContainer)
        // A snapshot left `isPlaying` from before a kill must not leave Control Center showing Pause.
        ContinueListeningSnapshotWriter.shared.playbackStateChanged(isPlaying: false)

        // Re-run orphan detection whenever CloudKit finishes an import: records that just arrived
        // need this device's download answer from their files, and a book whose files went away
        // leaves the library.
        if syncEnabled {
            cloudKitImportObserver = NotificationCenter.default.addObserver(
                forName: NSPersistentCloudKitContainer.eventChangedNotification,
                object: nil,
                queue: .main
            ) { [weak self] notification in
                guard let self,
                      let event = notification.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                        as? NSPersistentCloudKitContainer.Event,
                      event.type == .import,
                      event.endDate != nil,
                      event.succeeded
                else { return }
                CloudKitImportStatus.shared.markImportSucceeded()
                OrphanDetectionService.runIfNeeded(modelContainer: self.modelContainer)
            }
        }

    }

    // MARK: - Intents

    func libraryDownloadEntry(_ book: Audiobook) -> LibriVoxDownloadManager.Entry? {
        book.catalogId.flatMap(libriVoxDownloadRuntime.manager.entry(for:))
    }

    /// The one play-latest entry: the flag path (`unpaged://resume`), the intents and the controls.
    func playLatestBook() async throws {
        try await PlayLatestBookEngine.playLatest(
            player: audioPlayer,
            context: modelContainer.mainContext,
            isConnected: NetworkMonitor.shared.isConnected,
            downloadEntry: libraryDownloadEntry
        )
    }

    /// Hands the app-side behavior to the intents that are also compiled into the widget extension.
    /// Only the app process runs this, so out of process the closures stay nil and those intents do
    /// nothing.
    private func installIntentBridge() {
        IntentBridge.playLatestBook = { [weak self] in
            try await self?.playLatestBook()
        }
        IntentBridge.togglePlayback = { [weak self] target in
            guard let self else { return }
            try await PlayLatestBookEngine.setPlayback(
                target: target,
                player: audioPlayer,
                context: modelContainer.mainContext,
                isConnected: NetworkMonitor.shared.isConnected,
                downloadEntry: libraryDownloadEntry
            )
        }
        IntentBridge.saveMoment = { [weak self] in
            guard let self else { return }
            try PlayLatestBookEngine.requireUnlocked()
            guard SaveMomentAction.saveCurrentMoment(
                player: audioPlayer,
                modelContext: modelContainer.mainContext
            ) != nil else { throw PlaybackIntentError.nothingPlaying }
        }
        IntentBridge.toggleSleepTimer = { [weak self] in
            guard let self else { return }
            try PlayLatestBookEngine.requireUnlocked()
            try PlayLatestBookEngine.toggleSleepTimer(player: audioPlayer)
        }
    }

    nonisolated func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        Task { @MainActor in
            backgroundSessionCompletionRegistry.beginCycle(for: identifier)
            let handlerReadyBeforeConfiguration = backgroundSessionCompletionRegistry.store(
                completionHandler,
                for: identifier
            )
            var restorationSucceeded = true
            if identifier == FreeBookDownloadService.backgroundSessionIdentifier {
                restorationSucceeded = await freeBookDownloader.restoreBackgroundSession(
                    modelContext: modelContainer.mainContext
                )
            } else if identifier == ABSDownloadManager.sessionIdentifier {
                await ABSDownloadManager.shared.reconcile()
            } else if identifier == LibriVoxBackgroundDownloadCoordinator.sessionIdentifier {
                restorationSucceeded = await libriVoxDownloadCoordinator.restoreBackgroundSession()
            }
            if restorationSucceeded {
                UserDefaults.standard.removeObject(
                    forKey: "BackgroundSessionRecoveryError.\(identifier)"
                )
                (handlerReadyBeforeConfiguration
                    ?? backgroundSessionCompletionRegistry.markRestorationReady(for: identifier))?()
            } else {
                UserDefaults.standard.set(
                    "Background restoration halted; retry required.",
                    forKey: "BackgroundSessionRecoveryError.\(identifier)"
                )
                backgroundSessionCompletionRegistry.markRestorationFailed(for: identifier)?()
            }
        }
    }

    func takeBackgroundSessionCompletionHandler(for identifier: String) -> (() -> Void)? {
        backgroundSessionCompletionRegistry.take(for: identifier)
    }

    func requestBackgroundSessionCompletionHandler(for identifier: String) -> (() -> Void)? {
        backgroundSessionCompletionRegistry.requestCompletion(for: identifier)
    }

    nonisolated func application(
        _ application: UIApplication,
        configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        carPlayLog.info("configurationForConnecting role=\(connectingSceneSession.role.rawValue, privacy: .public)")
        if connectingSceneSession.role == .carTemplateApplication {
            carPlayLog.info("returning CarPlay scene configuration")
            let configuration = UISceneConfiguration(
                name: "CarPlay",
                sessionRole: connectingSceneSession.role
            )
            configuration.delegateClass = CarPlaySceneDelegate.self
            return configuration
        }
        return UISceneConfiguration(
            name: "Default Configuration",
            sessionRole: connectingSceneSession.role
        )
    }
}
