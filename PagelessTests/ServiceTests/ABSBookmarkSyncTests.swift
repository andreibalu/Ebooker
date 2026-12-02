//
//  ABSBookmarkSyncTests.swift
//  PagelessTests
//

import Foundation
import SwiftData
import Testing
@testable import Pageless

/// The failures of bookmark sync that the native E2E flows can't time or provoke: server errors,
/// a delete racing a create, a link arriving from iCloud mid-pass, and rows that must not sync.
@MainActor
@Suite(.serialized)
struct ABSBookmarkSyncTests {
    /// Catches DELETE aimed at a re-floored time, and a queued delete re-imported by the same pass.
    @Test func aQueuedDeleteIsSentAtTheExactTimeAndNothingComesBack() async throws {
        let rig = try Rig(bookmarks: [12.5: "Mine"])
        await rig.sync.reconcile(itemID: "item1")
        let moment = try #require(try rig.moments().first)
        rig.delete(moment)
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.writes == ["DELETE /api/me/item/item1/bookmark/12.5"])
        #expect(rig.server.bookmarks.isEmpty)
        #expect(try rig.moments().isEmpty)
    }

    /// Catches a failed pass losing a queued delete, or reading an error as "the bookmark is gone".
    @Test func aServerErrorChangesNothingAndTheNextPassDelivers() async throws {
        let rig = try Rig(bookmarks: [12: "Gone", 30: "Kept"])
        await rig.sync.reconcile(itemID: "item1")
        rig.server.failure = 500
        rig.delete(try #require(try rig.moments().first { $0.label == "Gone" }))
        await rig.sync.reconcile(itemID: "item1")
        #expect(try rig.moments().map(\.label) == ["Kept"])
        #expect(try rig.moments().first?.absBookmarkTime == 30)
        #expect(rig.server.bookmarks.count == 2)
        rig.server.failure = nil
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.bookmarks == [30: "Kept"])
    }

    /// Catches a moment deleted while its POST was in flight coming back on the next pull.
    @Test func deletingAMomentWhileItsBookmarkIsBeingCreatedRemovesTheBookmark() async throws {
        let rig = try Rig()
        let moment = try rig.addMoment(at: 7.8, label: "Short lived")
        rig.server.duringCreate = { rig.delete(moment) }
        await rig.sync.reconcile(itemID: "item1")
        rig.server.duringCreate = nil
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.writes == ["POST /api/me/item/item1/bookmark", "DELETE /api/me/item/item1/bookmark/7"])
        #expect(try rig.moments().isEmpty)
    }

    /// Catches private annotations leaving the phone: only the title and the time are sent.
    @Test func onlyTitleAndTimeAreSent() async throws {
        let rig = try Rig()
        let moment = try rig.addMoment(at: 7.8, label: "Title")
        moment.notes = "private note"
        moment.transcript = "private transcript"
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.bodies.map { $0.keys.sorted() } == [["time", "title"]])
        #expect(moment.absBookmarkTime == 7 && moment.absBookmarkTitle == "Title")
    }

    /// Catches removing a bookmark another live moment (a second device's copy) still points at.
    @Test func aSharedBookmarkSurvivesDeletingOneOfItsMoments() async throws {
        let rig = try Rig(bookmarks: [12: "Mine"])
        await rig.sync.reconcile(itemID: "item1")
        let first = try #require(try rig.moments().first)
        let second = try rig.addMoment(at: 12, label: "Mine")
        second.absBookmarkTime = 12
        second.absBookmarkTitle = "Mine"
        second.absBookmarkScope = first.absBookmarkScope
        rig.delete(first)
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.writes.isEmpty)
        #expect(try rig.moments().map(\.id) == [second.id])
    }

    /// Catches one refused delete being retried forever.
    @Test func aDeleteTheServerNoLongerKnowsIsDropped() async throws {
        let rig = try Rig(bookmarks: [12: "Mine"])
        await rig.sync.reconcile(itemID: "item1")
        rig.server.bookmarks = [:]
        rig.delete(try #require(try rig.moments().first))
        await rig.sync.reconcile(itemID: "item1")
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.writes == ["DELETE /api/me/item/item1/bookmark/12"])
    }

    /// Catches a queued delete surviving a disconnect and reaching the next connection.
    @Test func disconnectingForgetsQueuedDeletes() async throws {
        let rig = try Rig(bookmarks: [12: "Mine"])
        await rig.sync.reconcile(itemID: "item1")
        rig.online = false
        rig.delete(try #require(try rig.moments().first))
        await rig.sync.reconcile(itemID: "item1")
        rig.sync.connectionChanged(account: nil)
        rig.online = true
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.writes.isEmpty)
    }

    /// Catches a link that iCloud delivered after the bookmark list was read being treated as a
    /// bookmark deleted on the server.
    @Test func aLinkArrivingDuringThePassIsNotAServerDelete() async throws {
        let rig = try Rig(bookmarks: [12: "Mine"])
        await rig.sync.reconcile(itemID: "item1")
        let scope = try #require(try rig.moments().first?.absBookmarkScope)
        var arrived: Moment?
        rig.server.afterRead = {
            guard arrived == nil, let moment = try? rig.addMoment(at: 30, label: "Other device") else { return }
            moment.absBookmarkTime = 30
            moment.absBookmarkTitle = "Other device"
            moment.absBookmarkScope = scope
            arrived = moment
        }
        await rig.sync.reconcile(itemID: "item1")
        #expect(arrived?.absBookmarkTime == 30)
        #expect(arrived?.isABSBookmarkDetached == false)
    }

    /// Catches an imported moment the user renamed counting as untouched again once the rename
    /// reached the server, so a later delete on the server would delete the user's edit.
    @Test func aRenamedImportSurvivesAServerDelete() async throws {
        let rig = try Rig(bookmarks: [12: "From server"])
        await rig.sync.reconcile(itemID: "item1")
        let moment = try #require(try rig.moments().first)
        moment.label = "My name for it"
        await rig.sync.reconcile(itemID: "item1")
        #expect(rig.server.bookmarks == [12: "My name for it"])
        rig.server.bookmarks = [:]
        await rig.sync.reconcile(itemID: "item1")
        #expect(try rig.moments().map(\.label) == ["My name for it"])
        #expect(moment.isABSBookmarkDetached)
    }

    /// Catches sending one server's item ids and moment titles to another.
    @Test func aRowFromAnotherServerMakesNoRequest() async throws {
        let rig = try Rig(rowServer: "https://elsewhere.example.test")
        _ = try rig.addMoment(at: 7, label: "Mine")
        await rig.sync.reconcileAll()
        #expect(rig.server.requests.isEmpty)
    }

    // MARK: - Rig

    @MainActor
    private final class Network {
        var isAvailable = true
    }

    @MainActor
    private final class Rig {
        let container: ModelContainer
        let book: Audiobook
        let server: FakeServer
        private(set) var sync: ABSBookmarkSync!
        let network = Network()
        var online: Bool {
            get { network.isAvailable }
            set { network.isAvailable = newValue }
        }
        private let suite = "abs-bookmark-tests-\(UUID().uuidString)"

        init(bookmarks: [Double: String] = [:], rowServer: String? = nil) throws {
            // A host of its own, so a pass left over from one test never reaches another's server.
            let host = "bookmarks-\(UUID().uuidString.lowercased()).example.test"
            let base = "https://\(host)"
            container = try ModelContainer(
                for: Audiobook.self, AudioTrack.self, Moment.self,
                configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
            let item = try JSONDecoder().decode(ABSLibraryItem.self, from: Data(FakeServer.item.utf8))
            let urls = (1...2).map { URL(string: "\(rowServer ?? base)/api/items/item1/file/\($0)")! }
            book = try AudiobookshelfLibraryService.addToLibrary(
                item: item, trackURLs: urls, progress: nil, coverArtData: nil, modelContext: container.mainContext)
            server = FakeServer(bookmarks: bookmarks)
            FakeProtocol.register(server, host: host)
            let configuration = URLSessionConfiguration.ephemeral
            configuration.protocolClasses = [FakeProtocol.self]
            let credentials = MockABSCredentialStore(ABSConnection(
                baseURL: URL(string: base)!, credential: .apiKey("test-key"), username: "reader"))
            let account = ABSAccount(credentials: credentials, session: URLSession(configuration: configuration))
            sync = ABSBookmarkSync(account: { account }, defaults: UserDefaults(suiteName: suite)!,
                                   isNetworkAvailable: { [network] in network.isAvailable }, debounce: .seconds(3600))
            sync.configure(modelContainer: container)
            sync.isEnabled = true
        }

        deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

        func moments() throws -> [Moment] {
            try container.mainContext.fetch(FetchDescriptor<Moment>(sortBy: [SortDescriptor(\.time)]))
        }

        @discardableResult
        func addMoment(at time: Double, label: String) throws -> Moment {
            let moment = Moment(trackIndex: 0, time: time, label: label, audiobook: book)
            container.mainContext.insert(moment)
            try container.mainContext.save()
            return moment
        }

        /// What the app's delete site does.
        func delete(_ moment: Moment) {
            sync.momentWillBeDeleted(moment)
            container.mainContext.delete(moment)
            try? container.mainContext.save()
        }
    }

    /// The bookmark routes as the real server behaves: exact time match, POST overwrites.
    private final class FakeServer: @unchecked Sendable {
        static let item = """
        {"id":"item1","libraryId":"lib1","mediaType":"book","media":{"metadata":{"title":"Book"},"duration":40,
         "tracks":[{"index":1,"startOffset":0,"duration":20,"title":"1.mp3","contentUrl":"/api/items/item1/file/1"},
                   {"index":2,"startOffset":20,"duration":20,"title":"2.mp3","contentUrl":"/api/items/item1/file/2"}]}}
        """
        var bookmarks: [Double: String]
        var failure: Int?
        var requests: [String] = []
        var bodies: [[String: Any]] = []
        var duringCreate: (@MainActor () -> Void)?
        var afterRead: (@MainActor () -> Void)?
        var writes: [String] { requests.filter { !$0.hasPrefix("GET") } }

        init(bookmarks: [Double: String]) { self.bookmarks = bookmarks }


        func reply(method: String, path: String, body: Data?) -> (Int, Data) {
            requests.append("\(method) \(path)")
            if let failure { return (failure, Data()) }
            let sent = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            if let sent { bodies.append(sent) }
            switch (method, path) {
            case ("GET", "/api/me"):
                let list: [[String: Any]] = bookmarks.map { ["libraryItemId": "item1", "time": $0.key, "title": $0.value] }
                let data = try! JSONSerialization.data(withJSONObject: ["id": "user-1", "bookmarks": list])
                run(afterRead)
                return (200, data)
            case ("GET", "/api/items/item1"):
                return (200, Data(Self.item.utf8))
            case ("POST", "/api/me/item/item1/bookmark"), ("PATCH", "/api/me/item/item1/bookmark"):
                guard let time = (sent?["time"] as? NSNumber)?.doubleValue, let title = sent?["title"] as? String else { return (400, Data()) }
                if method == "PATCH", bookmarks[time] == nil { return (404, Data()) }
                bookmarks[time] = title
                run(duringCreate)
                return (200, Data("{}".utf8))
            default:
                guard method == "DELETE", let time = Double((path as NSString).lastPathComponent),
                      bookmarks.removeValue(forKey: time) != nil else { return (404, Data()) }
                return (200, Data())
            }
        }

        /// Runs a hook on the main actor while the request is still unanswered.
        private func run(_ hook: (@MainActor () -> Void)?) {
            guard let hook else { return }
            DispatchQueue.main.sync { MainActor.assumeIsolated { hook() } }
        }
    }

    private final class FakeProtocol: URLProtocol {
        private static let lock = NSLock()
        nonisolated(unsafe) private static var servers: [String: FakeServer] = [:]

        static func register(_ server: FakeServer, host: String) {
            lock.withLock { servers[host] = server }
        }

        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func startLoading() {
            let url = request.url!
            let server = Self.lock.withLock { Self.servers[url.host() ?? ""] }
            let (status, data) = server?.reply(method: request.httpMethod ?? "GET", path: url.path,
                                               body: Self.body(of: request)) ?? (404, Data())
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
        override func stopLoading() {}

        /// URLSession hands a protocol the body as a stream.
        private static func body(of request: URLRequest) -> Data? {
            if let body = request.httpBody { return body }
            guard let stream = request.httpBodyStream else { return nil }
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(contentsOf: buffer[0..<count])
            }
            return data
        }
    }
}
