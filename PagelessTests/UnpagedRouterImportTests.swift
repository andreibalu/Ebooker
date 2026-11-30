//
//  UnpagedRouterImportTests.swift
//  PagelessTests
//
//  The router's batching and access bookkeeping are the one part of Open In that E2E can't
//  pin down: a burst of files must publish ONE handoff, and release must balance exactly the
//  accesses that started. The rest is covered by the Open In E2E.
//

import Foundation
import Testing
@testable import Pageless

@MainActor
struct UnpagedRouterImportTests {
    private let a = URL(fileURLWithPath: "/tmp/router-test/a.m4b")
    private let b = URL(fileURLWithPath: "/tmp/router-test/b.m4b")
    private let c = URL(fileURLWithPath: "/tmp/router-test/Inbox/c.m4b")

    private func makeRouter(
        accessible: Set<URL>? = nil,
        inbox: Set<URL> = []
    ) -> UnpagedRouter {
        UnpagedRouter(
            importDebounce: .milliseconds(40),
            startAccess: { url in accessible?.contains(url) ?? true },
            isAppOwnedInboxFile: { inbox.contains($0) }
        )
    }

    private func waitForHandoff(_ router: UnpagedRouter) async -> Bool {
        for _ in 0..<100 {
            if router.pendingImportHandoff != nil { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return false
    }

    /// Fails if a handoff publishes per URL (the UI would open one sheet per file and refuse the
    /// rest) or if the debounce isn't restarted per URL (a slow share sheet splits the batch).
    @Test func burstOfFilesPublishesOneHandoff() async throws {
        let router = makeRouter()
        router.receiveFile(a)
        #expect(router.pendingImportHandoff == nil)
        try await Task.sleep(for: .milliseconds(25))
        router.receiveFile(b)
        try await Task.sleep(for: .milliseconds(25))
        #expect(router.pendingImportHandoff == nil)
        router.receiveFile(c)
        #expect(await waitForHandoff(router))
        let handoff = try #require(router.takeImportHandoff())
        #expect(handoff.urls == [a, b, c])
        #expect(router.pendingImportHandoff == nil)
        #expect(router.takeImportHandoff() == nil)
    }

    /// Fails if release would stop access that never started, or skip one that did, or if an
    /// Inbox copy isn't marked for deletion.
    @Test func accessAndInboxBookkeepingFollowTheUrls() async throws {
        let router = makeRouter(accessible: [b, c], inbox: [c])
        router.receiveFile(a)
        router.receiveFile(b)
        router.receiveFile(c)
        #expect(await waitForHandoff(router))
        let handoff = try #require(router.takeImportHandoff())
        #expect(handoff.urls == [a, b, c])
        #expect(handoff.accessedURLs == [b, c])
        #expect(handoff.inboxURLs == [c])
    }

    /// Fails if a second burst before anyone drains replaces the first (its security-scoped
    /// access would leak and its files would never import).
    @Test func secondBurstBeforeDrainAppendsToPendingHandoff() async throws {
        let router = makeRouter()
        router.receiveFile(a)
        #expect(await waitForHandoff(router))
        router.receiveFile(b)
        try await Task.sleep(for: .milliseconds(150))
        let handoff = try #require(router.takeImportHandoff())
        #expect(handoff.urls == [a, b])
        #expect(router.takeImportHandoff() == nil)
    }

    /// Fails if the same file delivered twice (cold launch plus scene reconnect) is imported twice.
    @Test func sameFileTwiceIsKeptOnce() async throws {
        let router = makeRouter()
        router.receiveFile(a)
        router.receiveFile(a)
        #expect(await waitForHandoff(router))
        #expect(router.takeImportHandoff()?.urls == [a])
    }

    /// Fails if a file the router has received (a cold-launch Inbox copy, say) can be swept for
    /// being old before an import takes it over, as after a long suspension.
    @Test func inboxFileHeldByTheRouterSurvivesASweep() async throws {
        let sandbox = try TestAudio.makeTempDirectory("router-inbox")
        defer { try? FileManager.default.removeItem(at: sandbox) }
        let tmp = sandbox.appendingPathComponent("tmp", isDirectory: true)
        let file = try TestAudio.writeWAV(to: tmp.appendingPathComponent("andreibaludev.Pageless-Inbox/Late.wav"))
        let router = makeRouter(inbox: [file])
        router.receiveFile(file)

        AppInbox.sweep(
            documentsURL: sandbox.appendingPathComponent("Documents", isDirectory: true),
            temporaryURL: tmp,
            now: .now.addingTimeInterval(3_600)
        )

        #expect(FileManager.default.fileExists(atPath: file.path))
        AppInbox.unprotect([file])
    }
}
