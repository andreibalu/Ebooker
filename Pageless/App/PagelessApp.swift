//
//  PagelessApp.swift
//  Pageless
//

import AppIntents
import SwiftData
import SwiftUI

@main
struct PagelessApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var plusEntitlementStore = PlusEntitlementStore.shared
    @StateObject private var coffeeTipStore = CoffeeTipStore()
    @State private var onboardingManager = OnboardingManager()
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(AppAppearance.storageKey) private var appearance = AppAppearance.system

    init() {
        // Must run before the @AppStorage above is first read in `body`.
        AppAppearance.migrateLegacyPreference()
    }

    var body: some Scene {
        WindowGroup {
            PagelessRootView(
                downloadManager: appDelegate.libriVoxDownloadRuntime.manager
            )
                .environmentObject(appDelegate.audioPlayer)
                .environmentObject(appDelegate.audioPlayer.equalizer)
                .environmentObject(plusEntitlementStore)
                .environmentObject(coffeeTipStore)
                .environment(onboardingManager)
                .environment(appDelegate.freeBookDownloader)
                .appAppearance(appearance)
                #if DEBUG
                .e2eRootWidth()
                #endif
                .onReceive(NotificationCenter.default.publisher(for: Notification.Name("UnpagedPlayLatestBook"))) { _ in
                    handlePendingIntent()
                }
                .onReceive(NotificationCenter.default.publisher(for: SaveMomentAction.notificationName)) { _ in
                    handlePendingIntent()
                }
                .task {
                    _ = await appDelegate.freeBookDownloader.restoreBackgroundSession(
                        modelContext: appDelegate.modelContainer.mainContext
                    )
                    ContinueListeningSnapshotWriter.shared.refresh(context: appDelegate.modelContainer.mainContext)
                    handlePendingIntent()
                    UnpagedAppShortcuts.updateAppShortcutParameters()
                }
        }
        .modelContainer(appDelegate.modelContainer)
        .onChange(of: scenePhase) { _, newPhase in
            guard newPhase == .active else { return }
            ABSProgressReporter.flush()
            ABSBookmarkSync.shared.scheduleReconcileAll()
            handlePendingIntent()
        }
    }

    private func handlePendingIntent() {
        let sharedDefaults = UserDefaults(suiteName: "group.andreibaludev.Pageless")

        if UserDefaults.standard.bool(forKey: SaveMomentAction.intentFlagKey)
            || sharedDefaults?.bool(forKey: SaveMomentAction.intentFlagKey) == true {
            let note = UserDefaults.standard.string(forKey: SaveMomentAction.intentNoteKey)
                ?? sharedDefaults?.string(forKey: SaveMomentAction.intentNoteKey)
            sharedDefaults?.removeObject(forKey: SaveMomentAction.intentFlagKey)
            sharedDefaults?.removeObject(forKey: SaveMomentAction.intentNoteKey)
            UserDefaults.standard.removeObject(forKey: SaveMomentAction.intentFlagKey)
            UserDefaults.standard.removeObject(forKey: SaveMomentAction.intentNoteKey)
            SaveMomentAction.saveCurrentMoment(
                player: appDelegate.audioPlayer,
                modelContext: appDelegate.modelContainer.mainContext,
                note: note
            )
        }

        guard UserDefaults.standard.bool(forKey: "intent.playLatestBook")
            || sharedDefaults?.bool(forKey: "intent.playLatestBook") == true else { return }
        sharedDefaults?.removeObject(forKey: "intent.playLatestBook")
        UserDefaults.standard.removeObject(forKey: "intent.playLatestBook")
        let context = appDelegate.modelContainer.mainContext
        let descriptor = FetchDescriptor<Audiobook>(
            sortBy: [SortDescriptor(\.lastPlayedAt, order: .reverse)]
        )
        // Pick the most-recently-played book that's actually in the library on this device —
        // skip cloud-only own orphans and archived (removed) free books. The flags are computed
        // over private backing fields, so they can't be expressed in #Predicate; filter in memory.
        guard let latest = try? context.fetch(descriptor).first(where: {
            $0.isInActiveLibrary
        }) else { return }
        let player = appDelegate.audioPlayer
        Task { @MainActor in
            await player.startPlaybackFromSavedProgress(for: latest)
        }
    }
}

/// Injects process-lifetime download state after the app's ModelContainer exists.
private struct PagelessRootView: View {
    let downloadManager: LibriVoxDownloadManager
    @State private var router = UnpagedRouter()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ContentView()
            .environment(downloadManager)
            .environment(router)
            .onOpenURL { url in
                if url.isFileURL {
                    router.receiveFile(url)
                    return
                }
                // The innermost onOpenURL receives the URL, so `.resume` hands off to PagelessApp here.
                if UnpagedRoute(url: url) == .resume {
                    UserDefaults.standard.set(true, forKey: "intent.playLatestBook")
                    NotificationCenter.default.post(name: Notification.Name("UnpagedPlayLatestBook"), object: nil)
                } else {
                    router.open(url)
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { downloadManager.applicationDidBecomeActive() }
            }
            .task { router.sweepLeftoverInboxFiles() }
            #if DEBUG
            .task { E2EFixtures.openInFiles().forEach(router.receiveFile) }
            .task { await E2EFixtures.lateOpenInFiles().forEach(router.receiveFile) }
            #endif
    }
}
