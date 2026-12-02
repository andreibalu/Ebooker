//
//  ABSBookmarkPlannerTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

/// The rules that decide what bookmark sync does with one Audiobookshelf item. Each test names the
/// failure it catches: a duplicated moment, a lost one, or a server call that should not happen.
struct ABSBookmarkPlannerTests {
    private typealias Planner = ABSBookmarkPlanner
    private typealias Local = ABSBookmarkPlanner.LocalMoment

    private static let scope = "scope-a"
    /// Two files, 100 s of audio.
    private static let durations: [Double] = [40, 60]

    private static func id(_ number: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", number))!
    }

    private static func moment(_ number: Int, track: Int = 0, at time: Double, label: String = "Mine") -> Local {
        Local(id: id(number), trackIndex: track, time: time, label: label)
    }

    private static func linked(_ number: Int, at time: Double, label: String = "Mine", synced: String? = nil,
                               scope: String = scope, imported: Bool = false, userContent: Bool = false) -> Local {
        var moment = moment(number, at: time, label: label)
        moment.bookmarkTime = time
        moment.bookmarkTitle = synced ?? label
        moment.bookmarkScope = scope
        moment.isImported = imported
        moment.hasUserContent = userContent
        return moment
    }

    private static func bookmark(_ time: Double, _ title: String = "Mine", createdAt: Double? = nil) -> ABSBookmark {
        ABSBookmark(libraryItemId: "item1", title: title, time: time, createdAt: createdAt)
    }

    private static func plan(_ moments: [Local], _ bookmarks: [ABSBookmark], durations: [Double] = durations,
                             itemDuration: Double? = 100, pendingDeletes: [Double] = []) -> [Planner.Action] {
        Planner.plan(moments: moments, bookmarks: bookmarks, scope: scope, trackDurations: durations,
                     itemDuration: itemDuration, pendingDeletes: pendingDeletes)
    }

    // MARK: - Matching

    /// Catches a duplicate: a moment saved a fraction after the server's whole second.
    @Test func momentWithinASecondPairsInsteadOfDuplicating() {
        #expect(Self.plan([Self.moment(1, at: 12.9)], [Self.bookmark(12)])
            == [.link(momentID: Self.id(1), time: 12, title: "Mine")])
    }

    /// Catches a tolerance so wide that two different places collapse into one.
    @Test func momentFurtherThanASecondStaysSeparate() {
        #expect(Self.plan([Self.moment(1, at: 13.5)], [Self.bookmark(12, "Server")]) == [
            .importBookmark(time: 12, title: "Server", createdAt: nil, trackIndex: 0, timeInTrack: 12),
            .create(momentID: Self.id(1), time: 13, title: "Mine"),
        ])
    }

    /// Catches matching on the in-track time instead of the book-global one.
    @Test func matchingUsesBookGlobalTime() {
        #expect(Self.plan([Self.moment(1, track: 1, at: 5)], [Self.bookmark(45)])
            == [.link(momentID: Self.id(1), time: 45, title: "Mine")])
    }

    /// Catches first-come pairing: each bookmark takes its nearest moment, and only one.
    @Test func pairingIsOneToOneNearestFirst() {
        let moments = [Self.moment(1, at: 11.4), Self.moment(2, at: 12.1)]
        #expect(Self.plan(moments, [Self.bookmark(11), Self.bookmark(12)]) == [
            .link(momentID: Self.id(2), time: 12, title: "Mine"),
            .link(momentID: Self.id(1), time: 11, title: "Mine"),
        ])
        // One bookmark, two candidates: the nearer one links; the other is neither linked nor posted.
        #expect(Self.plan(moments, [Self.bookmark(12)]) == [.link(momentID: Self.id(2), time: 12, title: "Mine")])
    }

    /// Catches a pairing that leaves the two titles apart forever.
    @Test func pairingADifferentTitleSendsTheLocalOne() {
        #expect(Self.plan([Self.moment(1, at: 12, label: "Local")], [Self.bookmark(12, "Server")]) == [
            .link(momentID: Self.id(1), time: 12, title: "Server"),
            .updateTitle(momentID: Self.id(1), time: 12, title: "Local"),
        ])
    }

    // MARK: - Pull

    /// Catches a wrong track or offset, and a lost creation date.
    @Test func unmatchedBookmarkIsImportedAtItsTrackAndDate() {
        #expect(Self.plan([], [Self.bookmark(47.5, "Server", createdAt: 1_700_000_000_000)]) == [
            .importBookmark(time: 47.5, title: "Server", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
                            trackIndex: 1, timeInTrack: 7.5),
        ])
    }

    @Test func bookmarksOutsideTheBookAreSkipped() {
        #expect(Self.plan([], [Self.bookmark(101), Self.bookmark(-3)]) == [])
    }

    // MARK: - Push

    /// Catches a rejected POST (empty title) and a time the server stores as a long fraction.
    @Test func createPostsTheWholeSecondAndANonEmptyTitle() {
        #expect(Self.plan([Self.moment(1, track: 1, at: 2.8, label: "  ")], [])
            == [.create(momentID: Self.id(1), time: 42, title: "Saved Moment")])
        #expect(Self.plan([Self.moment(1, at: 7, label: "  Padded ")], [])
            == [.create(momentID: Self.id(1), time: 7, title: "Padded")])
    }

    /// Catches the second POST overwriting the first one's title, then both claiming one bookmark.
    @Test func twoMomentsInOneSecondPostOnlyOne() {
        let moments = [Self.moment(2, at: 12.8, label: "Second"), Self.moment(1, at: 12.2, label: "First")]
        #expect(Self.plan(moments, []) == [.create(momentID: Self.id(1), time: 12, title: "First")])
    }

    @Test func momentBesideAnotherMomentsBookmarkStaysLocal() {
        let moments = [Self.linked(1, at: 12), Self.moment(2, at: 12.7, label: "Second")]
        #expect(Self.plan(moments, [Self.bookmark(12)]) == [])
    }

    @Test func momentOnATrackTheBookDoesNotHaveIsNotPosted() {
        #expect(Self.plan([Self.moment(1, track: 5, at: 3)], []) == [])
    }

    // MARK: - Rename

    /// Catches PATCH or DELETE aimed at a re-floored time, which the server's exact match misses.
    @Test func renameKeepsTheServersExactFractionalTime() {
        var moment = Self.linked(1, at: 12.5, label: "Renamed", synced: "Mine")
        moment.time = 12.5
        #expect(Self.plan([moment], [Self.bookmark(12.5)])
            == [.updateTitle(momentID: Self.id(1), time: 12.5, title: "Renamed")])
        // Pairing stores the server's value too, not the moment's.
        #expect(Self.plan([Self.moment(1, at: 12.1)], [Self.bookmark(12.5)])
            == [.link(momentID: Self.id(1), time: 12.5, title: "Mine")])
    }

    /// Catches a server-side rename being overwritten by the stale local title.
    @Test func serverRenameIsAdoptedWhenTheMomentWasNotRenamed() {
        #expect(Self.plan([Self.linked(1, at: 12)], [Self.bookmark(12, "Renamed on server")])
            == [.adoptTitle(momentID: Self.id(1), title: "Renamed on server")])
    }

    @Test func localRenameWinsOverAServerRename() {
        #expect(Self.plan([Self.linked(1, at: 12, label: "Local", synced: "Old")], [Self.bookmark(12, "Server")])
            == [.updateTitle(momentID: Self.id(1), time: 12, title: "Local")])
    }

    /// Catches a PATCH repeated forever, or for a change the server already has.
    @Test func settledTitlesNeedNoServerCall() {
        #expect(Self.plan([Self.linked(1, at: 12)], [Self.bookmark(12)]) == [])
        #expect(Self.plan([Self.linked(1, at: 12, label: "  ", synced: "Saved Moment")],
                          [Self.bookmark(12, "Saved Moment")]) == [])
        #expect(Self.plan([Self.linked(1, at: 12, label: "New", synced: "Old")], [Self.bookmark(12, "New")])
            == [.link(momentID: Self.id(1), time: 12, title: "New")])
    }

    // MARK: - Deletes

    /// A moment that is merely gone (Remove from Library, iCloud cascade) must not cost the server
    /// its bookmark: with nothing local, the only thing sync does is bring it back.
    @Test func aMissingMomentOnlyEverImports() {
        #expect(Self.plan([], [Self.bookmark(12)])
            == [.importBookmark(time: 12, title: "Mine", createdAt: nil, trackIndex: 0, timeInTrack: 12)])
    }

    /// Catches a deleted moment coming back because its DELETE has not been sent yet.
    @Test func aQueuedDeleteIsNeitherImportedNorPaired() {
        #expect(Self.plan([], [Self.bookmark(12)], pendingDeletes: [12]) == [])
        #expect(Self.plan([Self.moment(1, at: 12.4)], [Self.bookmark(12)], pendingDeletes: [12]) == [])
    }

    @Test func serverDeleteRemovesAnUntouchedImport() {
        #expect(Self.plan([Self.linked(1, at: 12, imported: true)], []) == [.delete(momentID: Self.id(1))])
    }

    /// Catches losing the user's work to a deletion made on the server.
    @Test func serverDeleteKeepsAndDetachesAnythingTheUserTouched() {
        let annotated = Self.linked(1, at: 12, imported: true, userContent: true)
        let renamed = Self.linked(2, at: 30, label: "Mine now", synced: "Server", imported: true)
        let own = Self.linked(3, at: 50)
        #expect(Self.plan([annotated, renamed, own], []) == [
            .detach(momentID: Self.id(1)), .detach(momentID: Self.id(2)), .detach(momentID: Self.id(3)),
        ])
    }

    /// Catches a detached moment re-creating the bookmark someone deleted.
    @Test func aDetachedMomentIsNeverPushed() {
        var moment = Self.moment(1, at: 12, label: "Kept")
        moment.isDetached = true
        #expect(Self.plan([moment], []) == [])
        // A bookmark that reappears there is paired, so it isn't imported beside it; nothing is sent.
        #expect(Self.plan([moment], [Self.bookmark(12, "Back")])
            == [.link(momentID: Self.id(1), time: 12, title: "Back")])
        moment.bookmarkTime = 12
        moment.bookmarkTitle = "Back"
        moment.bookmarkScope = Self.scope
        #expect(Self.plan([moment], [Self.bookmark(12, "Back")]) == [])
        // Once kept, it is never removed automatically, even if it looks like an untouched import.
        moment.isImported = true
        moment.label = "Back"
        #expect(Self.plan([moment], []) == [.detach(momentID: Self.id(1))])
    }

    // MARK: - Dedupe

    /// Two devices imported the same bookmark before iCloud delivered either copy. Both must keep
    /// the same one whatever order they read them in.
    @Test func duplicateImportsKeepExactlyOneOnEveryDevice() {
        let first = Self.linked(1, at: 12, imported: true)
        let second = Self.linked(2, at: 12, imported: true)
        for order in [[first, second], [second, first]] {
            #expect(Self.plan(order, [Self.bookmark(12)]) == [.delete(momentID: Self.id(2))])
        }
    }

    @Test func aLosingCopyWithUserContentIsDetachedNotDeleted() {
        let first = Self.linked(1, at: 12, imported: true)
        let annotated = Self.linked(2, at: 12, imported: true, userContent: true)
        let own = Self.linked(3, at: 12)
        #expect(Self.plan([own, annotated, first], [Self.bookmark(12)])
            == [.detach(momentID: Self.id(2)), .detach(momentID: Self.id(3))])
    }

    /// Two devices saved a moment in the same second before iCloud delivered either link, so the
    /// later POST overwrote the earlier title. Catches the kept moment taking the losing one's name,
    /// including on the retry after a PATCH that never arrived.
    @Test func aLosingCopysTitleOnTheServerIsOverwrittenByTheKeepers() {
        var keeper = Self.linked(1, at: 10, label: "A")
        let loser = Self.linked(2, at: 10, label: "B")
        for order in [[keeper, loser], [loser, keeper]] {
            #expect(Self.plan(order, [Self.bookmark(10, "B")]) == [
                .detach(momentID: Self.id(2)),
                .link(momentID: Self.id(1), time: 10, title: "B"),
                .updateTitle(momentID: Self.id(1), time: 10, title: "A"),
            ])
        }
        keeper.bookmarkTitle = "B"
        #expect(Self.plan([keeper], [Self.bookmark(10, "B")])
            == [.updateTitle(momentID: Self.id(1), time: 10, title: "A")])
    }

    /// Catches a rename made on the server being undone because a duplicate also carries it: a
    /// title that is no copy's, or only an import's, did not come from a moment saved here.
    @Test func aServerRenameBesideADuplicateIsStillAdopted() {
        let keeper = Self.linked(1, at: 10, label: "A")
        let saved = Self.linked(2, at: 10, label: "B")
        #expect(Self.plan([keeper, saved], [Self.bookmark(10, "Server")]) == [
            .detach(momentID: Self.id(2)), .adoptTitle(momentID: Self.id(1), title: "Server"),
        ])
        let imported = Self.linked(2, at: 10, label: "Server", imported: true)
        #expect(Self.plan([keeper, imported], [Self.bookmark(10, "Server")]) == [
            .delete(momentID: Self.id(2)), .adoptTitle(momentID: Self.id(1), title: "Server"),
        ])
    }

    /// Catches the user's original losing the link to another device's imported copy of it, which
    /// would leave both on screen: imported ids sort after the random ids of saved moments.
    @Test func anImportedCopyLosesToTheMomentItWasCopiedFrom() {
        let original = Local(id: UUID(uuidString: "F0000000-0000-4000-8000-000000000000")!,
                             trackIndex: 0, time: 12, label: "Mine", bookmarkTime: 12, bookmarkTitle: "Mine",
                             bookmarkScope: Self.scope)
        var copy = original
        copy.id = Planner.importedMomentID()
        copy.isImported = true
        #expect(Self.plan([copy, original], [Self.bookmark(12)]) == [.delete(momentID: copy.id)])
    }

    // MARK: - Eligibility

    /// Catches positions computed from a half-synced or re-scanned track list.
    @Test func unreliableTrackListsDoNothing() {
        let moments = [Self.moment(1, at: 5), Self.linked(2, at: 30, imported: true)]
        let bookmarks = [Self.bookmark(60, "Server")]
        #expect(Self.plan(moments, bookmarks, durations: [40, 0]) == [])
        #expect(Self.plan(moments, bookmarks, durations: []) == [])
        #expect(Self.plan(moments, bookmarks, durations: [40, 58.5]) == [])
        #expect(!Self.plan(moments, bookmarks, durations: [40, 59.2]).isEmpty)
        #expect(!Self.plan(moments, bookmarks, itemDuration: nil).isEmpty)
    }

    /// Catches another server user's links being deleted, detached or pushed to this one.
    @Test func momentsLinkedUnderAnotherScopeAreLeftAlone() {
        let other = Self.linked(1, at: 12, label: "Renamed", synced: "Old", scope: "scope-b", imported: true)
        #expect(Self.plan([other], []) == [])
        #expect(Self.plan([other], [Self.bookmark(70, "Server")])
            == [.importBookmark(time: 70, title: "Server", createdAt: nil, trackIndex: 1, timeInTrack: 30)])
    }
}
