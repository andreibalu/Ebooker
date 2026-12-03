//
//  UnpagedRouteContentTests.swift
//  PagelessTests
//
//  Book and moment links (slice 10, decision 6). Parsing and resolution are isolated because the
//  E2E link run covers one book; these pin the malformed links and the hidden/archived/deleted
//  cases that would otherwise open the wrong screen or trap on a dead model.
//

import CoreSpotlight
import Foundation
import SwiftData
import Testing
@testable import Pageless

@MainActor
struct UnpagedRouteContentTests {
    private let id = UUID(uuidString: "6F9619FF-8B86-4011-B42D-00C04FC964FF")!

    /// Fails if a well-formed link doesn't open its item, or if the new hosts swallow the
    /// existing `resume` / `library` / `downloads` links.
    @Test func parsesBookAndMomentLinks() throws {
        #expect(UnpagedRoute(url: try #require(URL(string: "unpaged://book/\(id.uuidString)"))) == .book(id))
        #expect(UnpagedRoute(url: try #require(URL(string: "unpaged://moment/\(id.uuidString.lowercased())")))
            == .moment(id))
        #expect(UnpagedRoute(url: try #require(URL(string: "UNPAGED://Book/\(id.uuidString)"))) == .book(id))
        #expect(UnpagedRoute(url: try #require(URL(string: "unpaged://resume"))) == .resume)
        #expect(UnpagedRoute(url: try #require(URL(string: "unpaged://library"))) == .library)
        #expect(UnpagedRoute(url: try #require(URL(string: "unpaged://library/downloads"))) == .downloads)
        #expect(UnpagedRoute.book(id).url?.absoluteString == "unpaged://book/\(id.uuidString)")
    }

    /// Fails if a malformed link opens something instead of being ignored.
    @Test func rejectsMalformedLinks() throws {
        for link in ["unpaged://book", "unpaged://book/", "unpaged://book/not-a-uuid",
                     "unpaged://book/\(id.uuidString)/extra", "unpaged://moments/\(id.uuidString)",
                     "https://book/\(id.uuidString)"] {
            #expect(UnpagedRoute(url: try #require(URL(string: link))) == nil, "\(link)")
        }
    }

    /// Fails if a Spotlight tap isn't mapped to the same route as the link, or if another app's
    /// activity or an unknown id is.
    @Test func mapsSpotlightTaps() {
        func activity(_ type: String, _ identifier: String?) -> NSUserActivity {
            let activity = NSUserActivity(activityType: type)
            if let identifier { activity.userInfo = [CSSearchableItemActivityIdentifier: identifier] }
            return activity
        }
        #expect(UnpagedRoute(userActivity: activity(CSSearchableItemActionType, "book.\(id.uuidString)")) == .book(id))
        #expect(UnpagedRoute(userActivity: activity(CSSearchableItemActionType, "moment.\(id.uuidString)"))
            == .moment(id))
        #expect(UnpagedRoute(userActivity: activity(CSSearchableItemActionType, "track.\(id.uuidString)")) == nil)
        #expect(UnpagedRoute(userActivity: activity(CSSearchableItemActionType, "book.nope")) == nil)
        #expect(UnpagedRoute(userActivity: activity(CSSearchableItemActionType, nil)) == nil)
        #expect(UnpagedRoute(userActivity: activity("com.example.other", "book.\(id.uuidString)")) == nil)
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([Audiobook.self, AudioTrack.self, Moment.self, ReadingSession.self])
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Fails if a hidden book opens its detail screen, a moment of an archived book opens nothing,
    /// or an unknown or deleted id does anything but land on the Library.
    @Test func resolvesThroughLibraryVisibility() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let visible = Audiobook(title: "Visible", folderName: "v")
        let archived = Audiobook(title: "Archived", folderName: "a", isFreeBook: true, catalogId: "1",
                                 isDownloaded: false)
        archived.isArchived = true
        context.insert(visible)
        context.insert(archived)
        let visibleMoment = Moment(trackIndex: 0, time: 1, label: "Here", audiobook: visible)
        let archivedMoment = Moment(trackIndex: 0, time: 1, label: "There", audiobook: archived)
        let doomed = Moment(trackIndex: 0, time: 2, label: "Gone", audiobook: visible)
        [visibleMoment, archivedMoment, doomed].forEach(context.insert)
        try context.save()
        let doomedID = doomed.id
        context.delete(doomed)

        #expect(UnpagedRouteDestination.resolve(.book(visible.id), in: context)
            == .bookDetail(visible, highlightMomentID: nil))
        #expect(UnpagedRouteDestination.resolve(.book(archived.id), in: context) == .library)
        #expect(UnpagedRouteDestination.resolve(.moment(visibleMoment.id), in: context)
            == .bookDetail(visible, highlightMomentID: visibleMoment.id))
        #expect(UnpagedRouteDestination.resolve(.moment(archivedMoment.id), in: context)
            == .momentSearch(archivedMoment.id))
        #expect(UnpagedRouteDestination.resolve(.moment(doomedID), in: context) == .library)
        #expect(UnpagedRouteDestination.resolve(.book(UUID()), in: context) == .library)
        #expect(UnpagedRouteDestination.resolve(.downloads, in: context) == nil)
    }
}
