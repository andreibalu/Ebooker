//
//  ABSBookmarkSync.swift
//  Pageless
//

import CryptoKit
import Foundation
import Observation
import OSLog
import SwiftData

/// Two-way sync between the moments of Audiobookshelf books and the server's bookmarks.
///
/// `ABSBookmarkPlanner` decides; this runs passes and executes. Passes run one at a time. A server
/// bookmark is deleted only through the outbox, which only `momentWillBeDeleted` fills: a moment
/// that is merely gone (Remove from Library, an iCloud cascade) costs the server nothing.
@MainActor
@Observable
final class ABSBookmarkSync {
    static let shared = ABSBookmarkSync()

    /// UserDefaults keys: fingerprints of the accounts that turned Sync Bookmarks on, each
    /// account's last seen scope, and the deletes not yet delivered. None holds a token.
    static let enabledAccountsKey = "abs.bookmarkSync.enabled"
    static let scopesKey = "abs.bookmarkSync.scopes"
    static let outboxKey = "abs.bookmarkOutbox"

    nonisolated private static let log = Logger(subsystem: "andreibaludev.Pageless", category: "ABSBookmarks")
    private static let everyItem = ""

    /// A bookmark the user deleted by deleting its moment.
    private struct Deletion: Codable, Equatable {
        let server: String
        let username: String?
        let scope: String
        let itemID: String
        let time: Double

        var account: ABSProgressAccount { ABSProgressAccount(server: server, username: username) }
    }

    /// The connection one pass runs against.
    private struct Connection {
        let account: ABSProgressAccount
        let baseURL: URL
        let key: String
        let client: AudiobookshelfClient
    }

    /// The library rows of one item and their moments.
    private struct ItemState {
        let row: Audiobook
        let trackDurations: [Double]
        let moments: [Moment]
    }

    private struct Link: Hashable {
        let momentID: UUID
        let time: Double
    }

    @ObservationIgnored private let accountProvider: @MainActor () -> ABSAccount
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let isNetworkAvailable: @MainActor () -> Bool
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private var modelContainer: ModelContainer?
    /// The last pass in line, and the passes that haven't started, by item id.
    @ObservationIgnored private var lastPass: Task<Void, Never>?
    @ObservationIgnored private var waiting: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var debounced: Task<Void, Never>?
    /// Moments whose POST is in flight, and those of them the user deleted meanwhile.
    @ObservationIgnored private var creating: Set<UUID> = []
    @ObservationIgnored private var deletedWhileCreating: Set<UUID> = []
    private var enabledAccounts: Set<String>

    init(account: @escaping @MainActor () -> ABSAccount = { .shared }, defaults: UserDefaults = .standard,
         isNetworkAvailable: @escaping @MainActor () -> Bool = { NetworkMonitor.shared.isConnected },
         debounce: Duration = .seconds(1)) {
        self.accountProvider = account
        self.defaults = defaults
        self.isNetworkAvailable = isNetworkAvailable
        self.debounce = debounce
        self.enabledAccounts = Set(defaults.stringArray(forKey: Self.enabledAccountsKey) ?? [])
    }

    func configure(modelContainer: ModelContainer) {
        self.modelContainer = modelContainer
    }

    /// Sync Bookmarks for the connected server and user. Off by default, and false while nothing
    /// is connected. Turning it on starts a pass over the library.
    var isEnabled: Bool {
        get {
            guard let summary = accountProvider().summary else { return false }
            return enabledAccounts.contains(Self.accountKey(summary))
        }
        set {
            guard let summary = accountProvider().summary else { return }
            let key = Self.accountKey(summary)
            guard newValue != enabledAccounts.contains(key) else { return }
            if newValue { enabledAccounts.insert(key) } else { enabledAccounts.remove(key) }
            defaults.set(enabledAccounts.sorted(), forKey: Self.enabledAccountsKey)
            if newValue { scheduleReconcileAll() }
        }
    }

    // MARK: - Triggers

    func reconcile(itemID: String) async {
        guard !itemID.isEmpty else { return }
        await enqueue(itemID)
    }

    func reconcileAll() async {
        await enqueue(Self.everyItem)
    }

    /// For the foreground, connectivity and connect flush points, which can arrive in bursts.
    func scheduleReconcileAll() {
        guard debounced == nil else { return }
        debounced = Task {
            try? await Task.sleep(for: debounce)
            debounced = nil
            await reconcileAll()
        }
    }

    /// Call after a moment is created or renamed.
    func momentDidChange(_ moment: Moment) {
        guard let itemID = moment.audiobook?.absItemID, !itemID.isEmpty, isEnabled else { return }
        Task { await reconcile(itemID: itemID) }
    }

    /// Call before deleting a moment because the user asked to. This is the only way a server
    /// bookmark gets deleted.
    func momentWillBeDeleted(_ moment: Moment) {
        guard let itemID = moment.audiobook?.absItemID, !itemID.isEmpty,
              isEnabled, let summary = accountProvider().summary else { return }
        if creating.contains(moment.id) { deletedWhileCreating.insert(moment.id) }
        guard let time = moment.absBookmarkTime, let scope = moment.absBookmarkScope else { return }
        if let known = scopes[Self.accountKey(summary)], known != scope { return }
        queue(Deletion(server: summary.baseURL.absoluteString, username: summary.username,
                       scope: scope, itemID: itemID, time: time))
        // Runs after the caller's delete: a main actor task can't start before it returns.
        Task { await reconcile(itemID: itemID) }
    }

    /// Disconnecting or switching accounts forgets the deletes queued for any other account.
    func connectionChanged(account: ABSProgressAccount?) {
        outbox = outbox.filter { $0.account == account }
    }

    // MARK: - Passes

    private func enqueue(_ key: String) async {
        // A pass that hasn't started yet will see everything this request is about.
        if let pass = waiting[key] ?? waiting[Self.everyItem] {
            await pass.value
            return
        }
        let previous = lastPass
        let pass = Task {
            await previous?.value
            waiting[key] = nil
            await run(only: key == Self.everyItem ? nil : key)
        }
        waiting[key] = pass
        lastPass = pass
        await pass.value
    }

    private func run(only itemID: String?) async {
        guard let context = modelContainer?.mainContext, isEnabled, isNetworkAvailable(),
              let summary = accountProvider().summary else { return }
        let connection = Connection(account: summary.progressAccount, baseURL: summary.baseURL,
                                    key: Self.accountKey(summary), client: accountProvider().client)
        do {
            let itemIDs = try syncableItemIDs(only: itemID, server: connection.baseURL, context: context)
            guard !itemIDs.isEmpty || outbox.contains(where: { $0.account == connection.account }) else { return }
            // Links that exist before the list is read. One that appears later (iCloud) may be
            // newer than the list, so its absence there means nothing.
            let earlierLinks = Set(try context.fetch(FetchDescriptor<Moment>()).compactMap { moment in
                moment.absBookmarkTime.map { Link(momentID: moment.id, time: $0) }
            })
            let user = try await connection.client.userBookmarks(expectedAccount: connection.account)
            try requireCurrent(connection)
            let scope = Self.scope(server: connection.baseURL, userID: user.id)
            scopes[connection.key] = scope
            var bookmarks = Dictionary(grouping: user.bookmarks, by: \.libraryItemId)
            // Deletes go first, so a queued one is never pulled back in.
            try await deliverDeletions(connection, scope: scope, bookmarks: &bookmarks, context: context)
            for id in itemIDs {
                try await sync(itemID: id, bookmarks: bookmarks[id] ?? [], earlierLinks: earlierLinks,
                               connection: connection, scope: scope, context: context)
            }
        } catch {
            // Whatever wasn't done stays as it was; the next trigger tries again.
            Self.log.info("Bookmark sync stopped: \(String(describing: error), privacy: .public)")
        }
    }

    /// Stops a pass whose connection was replaced, whose toggle was turned off or which went offline.
    private func requireCurrent(_ connection: Connection) throws {
        guard accountProvider().summary?.progressAccount == connection.account,
              isEnabled, isNetworkAvailable() else { throw CancellationError() }
    }

    private func deliverDeletions(_ connection: Connection, scope: String, bookmarks: inout [String: [ABSBookmark]],
                                  context: ModelContext) async throws {
        for deletion in outbox where deletion.account == connection.account {
            try requireCurrent(connection)
            // Another user's id under the same name, or a time another moment still points at.
            let stillLinked = try context.fetch(FetchDescriptor<Moment>()).contains {
                !$0.isDeleted && $0.audiobook?.absItemID == deletion.itemID
                    && $0.absBookmarkScope == deletion.scope && $0.absBookmarkTime == deletion.time
            }
            if deletion.scope != scope || stillLinked {
                remove(deletion)
                continue
            }
            do {
                try await connection.client.deleteBookmark(itemID: deletion.itemID, time: deletion.time,
                                                           expectedAccount: connection.account)
            } catch let error where Self.isRefusal(error) {
                Self.log.info("Dropped a bookmark delete: \(String(describing: error), privacy: .public)")
            }
            remove(deletion)
            bookmarks[deletion.itemID]?.removeAll { $0.time == deletion.time }
        }
    }

    private func sync(itemID: String, bookmarks: [ABSBookmark], earlierLinks: Set<Link>,
                      connection: Connection, scope: String, context: ModelContext) async throws {
        func plan(_ state: ItemState, itemDuration: Double?) -> [ABSBookmarkPlanner.Action] {
            var known = bookmarks
            for moment in state.moments where moment.absBookmarkScope == scope {
                guard let time = moment.absBookmarkTime, !earlierLinks.contains(Link(momentID: moment.id, time: time)),
                      !known.contains(where: { $0.time == time }) else { continue }
                known.append(ABSBookmark(libraryItemId: itemID, title: moment.absBookmarkTitle ?? "", time: time))
            }
            let pending = outbox.filter { $0.account == connection.account && $0.scope == scope && $0.itemID == itemID }
            return ABSBookmarkPlanner.plan(
                moments: state.moments.map(Self.snapshot), bookmarks: known, scope: scope,
                trackDurations: state.trackDurations, itemDuration: itemDuration, pendingDeletes: pending.map(\.time))
        }

        try requireCurrent(connection)
        // Only an item with something to do costs a request for its current duration.
        guard let first = try state(of: itemID, server: connection.baseURL, context: context),
              !plan(first, itemDuration: nil).isEmpty else { return }
        let item: ABSLibraryItem
        do {
            let cacheUse = ABSCacheUse()
            item = try await ABSCacheUse.$current.withValue(cacheUse) {
                try await connection.client.item(id: itemID)
            }
            if cacheUse.used { throw AudiobookshelfError.unreachableServer }
        } catch let error where Self.isRefusal(error) || error as? AudiobookshelfError == .unreadableResponse {
            Self.log.info("Skipped bookmarks of one item: \(String(describing: error), privacy: .public)")
            return
        }
        try requireCurrent(connection)
        guard let current = try state(of: itemID, server: connection.baseURL, context: context) else { return }
        let liveDuration = item.media.duration.flatMap { $0 > 0 ? $0 : nil }
        let actions = plan(current, itemDuration: liveDuration ?? current.row.totalDuration)

        // Local changes first, before anything can change under the plan.
        for action in actions where !action.needsServer {
            apply(action, to: current, scope: scope, context: context)
        }
        try context.save()
        for action in actions where action.needsServer {
            try requireCurrent(connection)
            try await send(action, itemID: itemID, connection: connection, scope: scope, context: context)
        }
    }

    private func apply(_ action: ABSBookmarkPlanner.Action, to state: ItemState, scope: String, context: ModelContext) {
        func moment(_ id: UUID) -> Moment? { state.moments.first { $0.id == id && !$0.isDeleted } }
        switch action {
        case let .link(id, time, title):
            guard let moment = moment(id) else { return }
            Self.link(moment, time: time, title: title, scope: scope)
        case let .adoptTitle(id, title):
            guard let moment = moment(id) else { return }
            moment.label = ABSBookmarkPlanner.title(for: title)
            moment.absBookmarkTitle = title
        case let .delete(id):
            // Cleanup, not a user's delete: it never enters the outbox.
            if let moment = moment(id) { context.delete(moment) }
        case let .detach(id):
            guard let moment = moment(id) else { return }
            moment.absBookmarkTime = nil
            moment.absBookmarkTitle = nil
            moment.absBookmarkScope = nil
            moment.isABSBookmarkDetached = true
        case let .importBookmark(time, title, createdAt, trackIndex, timeInTrack):
            let moment = Moment(trackIndex: trackIndex, time: timeInTrack,
                                label: ABSBookmarkPlanner.title(for: title), audiobook: state.row)
            moment.id = ABSBookmarkPlanner.importedMomentID()
            if let createdAt { moment.createdAt = createdAt }
            moment.isABSBookmarkImported = true
            Self.link(moment, time: time, title: title, scope: scope)
            context.insert(moment)
        case .updateTitle, .create:
            break
        }
    }

    private func send(_ action: ABSBookmarkPlanner.Action, itemID: String, connection: Connection,
                      scope: String, context: ModelContext) async throws {
        switch action {
        case let .updateTitle(id, time, _):
            guard let moment = try liveMoment(id, context: context), moment.absBookmarkTime == time,
                  moment.absBookmarkScope == scope else { return }
            let title = ABSBookmarkPlanner.title(for: moment.label)
            do {
                try await connection.client.updateBookmark(itemID: itemID, time: time, title: title,
                                                           expectedAccount: connection.account)
            } catch let error where Self.isRefusal(error) {
                Self.log.info("Dropped a bookmark rename: \(String(describing: error), privacy: .public)")
                return
            }
            if let moment = try liveMoment(id, context: context) {
                moment.absBookmarkTitle = title
                // The user renamed it, so it is theirs now: a server-side delete must keep it.
                moment.isABSBookmarkImported = false
            }
        case let .create(id, time, _):
            guard let moment = try liveMoment(id, context: context), moment.absBookmarkTime == nil
                    || moment.absBookmarkScope == nil, !moment.isABSBookmarkDetached else { return }
            let title = ABSBookmarkPlanner.title(for: moment.label)
            creating.insert(id)
            defer {
                creating.remove(id)
                deletedWhileCreating.remove(id)
            }
            do {
                try await connection.client.createBookmark(itemID: itemID, time: time, title: title,
                                                           expectedAccount: connection.account)
            } catch let error where Self.isRefusal(error) {
                Self.log.info("Dropped a new bookmark: \(String(describing: error), privacy: .public)")
                return
            }
            if deletedWhileCreating.contains(id) {
                queue(Deletion(server: connection.account.server, username: connection.account.username,
                               scope: scope, itemID: itemID, time: time))
                Task { await reconcile(itemID: itemID) }
            } else if let moment = try liveMoment(id, context: context) {
                Self.link(moment, time: time, title: title, scope: scope)
            }
        case .link, .adoptTitle, .delete, .detach, .importBookmark:
            return
        }
        // At once, so a link survives the app being suspended mid-pass.
        try context.save()
    }

    // MARK: - Library

    private func syncableItemIDs(only itemID: String?, server: URL, context: ModelContext) throws -> [String] {
        let rows = try context.fetch(FetchDescriptor<Audiobook>()).filter {
            !($0.absItemID ?? "").isEmpty && (itemID == nil || $0.absItemID == itemID)
        }
        return Dictionary(grouping: rows) { $0.absItemID ?? "" }
            .filter { Self.state(of: $0.value, server: server) != nil }
            .keys.sorted()
    }

    private func state(of itemID: String, server: URL, context: ModelContext) throws -> ItemState? {
        let rows = try context.fetch(FetchDescriptor<Audiobook>()).filter { $0.absItemID == itemID }
        return Self.state(of: rows, server: server)
    }

    /// Nil when the item must be left alone: every row carrying it has to stream from the connected
    /// server, be in use and have the same complete track list.
    private static func state(of rows: [Audiobook], server: URL) -> ItemState? {
        let rows = rows.sorted { $0.id.uuidString < $1.id.uuidString }
        guard let row = rows.first else { return nil }
        let durations = row.sortedTracks.map(\.duration)
        guard rows.allSatisfy({ other in
            let theirs = other.sortedTracks.map(\.duration)
            return !other.isArchived
                && AudiobookshelfLibraryService.isStored(other, onServer: server)
                && ABSBookmarkPlanner.isReliable(trackDurations: theirs, itemDuration: other.totalDuration)
                && theirs.count == durations.count
                && zip(theirs, durations).allSatisfy { abs($0 - $1) <= ABSBookmarkPlanner.durationTolerance }
        }) else { return nil }
        var seen = Set<UUID>()
        let moments = rows.flatMap(\.moments).filter { !$0.isDeleted && seen.insert($0.id).inserted }
        return ItemState(row: row, trackDurations: durations, moments: moments)
    }

    private func liveMoment(_ id: UUID, context: ModelContext) throws -> Moment? {
        try context.fetch(FetchDescriptor<Moment>(predicate: #Predicate { $0.id == id })).first { !$0.isDeleted }
    }

    private static func link(_ moment: Moment, time: Double, title: String, scope: String) {
        moment.absBookmarkTime = time
        moment.absBookmarkTitle = title
        moment.absBookmarkScope = scope
    }

    private static func snapshot(_ moment: Moment) -> ABSBookmarkPlanner.LocalMoment {
        let hasUserContent = !(moment.notes ?? "").isEmpty || !moment.categories.isEmpty
            || !(moment.quoteLine ?? "").isEmpty || !moment.characters.isEmpty || moment.mood != nil
            || moment.isPinned || !(moment.transcript ?? "").isEmpty
        return ABSBookmarkPlanner.LocalMoment(
            id: moment.id, trackIndex: moment.trackIndex, time: moment.time, label: moment.label,
            bookmarkTime: moment.absBookmarkTime, bookmarkTitle: moment.absBookmarkTitle,
            bookmarkScope: moment.absBookmarkScope, isImported: moment.isABSBookmarkImported,
            isDetached: moment.isABSBookmarkDetached, hasUserContent: hasUserContent)
    }

    /// The server rejected this one request for good; anything else is worth retrying.
    private static func isRefusal(_ error: Error) -> Bool {
        guard case AudiobookshelfError.serverError(let status) = error else { return false }
        return status == 400 || status == 404
    }

    // MARK: - Stored state

    private var outbox: [Deletion] {
        get {
            defaults.data(forKey: Self.outboxKey).flatMap { try? JSONDecoder().decode([Deletion].self, from: $0) } ?? []
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: Self.outboxKey) }
        }
    }

    private func queue(_ deletion: Deletion) {
        if !outbox.contains(deletion) { outbox.append(deletion) }
    }

    private func remove(_ deletion: Deletion) {
        outbox.removeAll { $0 == deletion }
    }

    private var scopes: [String: String] {
        get { defaults.dictionary(forKey: Self.scopesKey) as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: Self.scopesKey) }
    }

    // MARK: - Fingerprints

    private static func accountKey(_ summary: ABSAccount.Summary) -> String {
        hash([summary.baseURL.absoluteString, summary.username ?? ""])
    }

    /// What a link on a synced moment records: the server's origin and the user's id there.
    private static func scope(server: URL, userID: String) -> String {
        let port = server.port.map { ":\($0)" } ?? ""
        return hash(["\(server.scheme?.lowercased() ?? "")://\(server.host()?.lowercased() ?? "")\(port)", userID])
    }

    /// A token-free fingerprint, so neither a server address nor a user name is stored in the clear.
    private static func hash(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}
