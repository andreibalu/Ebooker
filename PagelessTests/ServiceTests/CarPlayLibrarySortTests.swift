//
//  CarPlayLibrarySortTests.swift
//  PagelessTests
//

import CarPlay
import Foundation
import SwiftData
import Testing
@testable import Pageless

/// CarPlay can't be driven by the E2E suite, so nothing else notices when its lists stop following
/// the sort chosen on the phone. That shipped once: both lists used the Library tab's sort, and
/// neither followed Reverse Order.
@MainActor
struct CarPlayLibrarySortTests {
    @Test func eachListFollowsItsOwnTabsSortAndDirection() throws {
        let shown = try lists(settings: [
            "librarySortOption": "title", "librarySortReversed": true,
            "favoritesSortOption": "duration", "favoritesSortReversed": false
        ])
        #expect(shown.library == ["Cedar", "Birch", "Aspen"])
        // Longest first.
        #expect(shown.favorites == ["Birch", "Cedar", "Aspen"])
    }

    @Test func favoritesDirectionIsIndependentOfTheLibrarys() throws {
        let shown = try lists(settings: [
            "librarySortOption": "title", "librarySortReversed": false,
            "favoritesSortOption": "title", "favoritesSortReversed": true
        ])
        #expect(shown.library == ["Aspen", "Birch", "Cedar"])
        #expect(shown.favorites == ["Cedar", "Birch", "Aspen"])
    }

    @Test func unsetSortsShowRecentlyPlayedFirst() throws {
        let shown = try lists(settings: [:])
        #expect(shown.library == ["Aspen", "Cedar", "Birch"])
        #expect(shown.favorites == ["Aspen", "Cedar", "Birch"])
    }

    /// The titles the real CarPlay templates list for three favorite books under `settings`.
    private func lists(settings: [String: Any]) throws -> (library: [String], favorites: [String]) {
        let suite = "CarPlayLibrarySortTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for (key, value) in settings { defaults.set(value, forKey: key) }

        let container = try ModelContainer(
            for: Audiobook.self, AudioTrack.self, Moment.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        )
        let context = container.mainContext
        for (title, duration, lastPlayed) in [("Aspen", 100.0, 300.0), ("Birch", 300.0, 100.0), ("Cedar", 200.0, 200.0)] {
            context.insert(Audiobook(
                title: title, folderName: title, lastPlayedAt: Date(timeIntervalSince1970: lastPlayed),
                totalDuration: duration, isFavorite: true, isFreeBook: true, catalogId: title, isDownloaded: false
            ))
        }
        try context.save()

        let coordinator = CarPlayCoordinator(
            modelContainer: container,
            audioPlayer: AudioPlayerManager(),
            freeBookDownloader: FreeBookDownloadService()
        )
        coordinator.settingsDefaults = defaults
        let root = coordinator.makeRootTemplate()
        coordinator.refreshLibraryTemplates()

        func titles(_ tab: LibraryTab) throws -> [String] {
            let list = try #require(root.templates.compactMap { $0 as? CPListTemplate }.first { $0.title == tab.title })
            return list.sections.flatMap(\.items).compactMap { ($0 as? CPListItem)?.text }
        }
        return (try titles(.allBooks), try titles(.favorites))
    }
}
