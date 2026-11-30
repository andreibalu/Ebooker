//
//  ImportHandoff.swift
//  Pageless
//

import Foundation
import os

/// Files delivered by "Open in Unpaged", the share sheet or AirDrop, waiting to start an import.
///
/// The router builds one per burst of `file://` URLs. `accessedURLs` are the URLs whose
/// security-scoped access the router already started, so whoever ends the flow stops each once.
/// `inboxURLs` are the URLs inside the app's own Inbox, which are ours to delete afterwards.
nonisolated struct ImportHandoff: Sendable {
    var urls: [URL] = []
    var accessedURLs: [URL] = []
    var inboxURLs: [URL] = []

    var isEmpty: Bool { urls.isEmpty }
}

/// The folders iOS copies incoming documents into when a document type doesn't open in place:
/// `Documents/Inbox` and `tmp/<bundle id>-Inbox`. SwiftUI's `onOpenURL` doesn't say whether a file
/// was opened in place, so the path is the only signal. A file in an Inbox is our own copy and is
/// deleted when the import ends. Any other URL belongs to the user and is never written or deleted.
nonisolated enum AppInbox {
    private static let inboxName = "Inbox"
    private static let temporaryInboxSuffix = "-Inbox"

    static func isAppOwned(_ url: URL) -> Bool {
        isAppOwned(url, documentsURL: documentsURL, temporaryURL: FileManager.default.temporaryDirectory)
    }

    static func isAppOwned(_ url: URL, documentsURL: URL, temporaryURL: URL) -> Bool {
        let path = canonicalComponents(url)

        let documentsInbox = canonicalComponents(documentsURL) + [inboxName]
        if path.count > documentsInbox.count, path.starts(with: documentsInbox) {
            return true
        }

        let temporary = canonicalComponents(temporaryURL)
        if path.count > temporary.count + 1,
           path.starts(with: temporary),
           path[temporary.count].hasSuffix(temporaryInboxSuffix) {
            return true
        }
        return false
    }

    /// Entries younger than this survive a sweep: a file iOS copied in moments ago may be about to be
    /// delivered (a late `onOpenURL`), and a clock that jumps on resume from suspension must not age it.
    static let sweepAge: TimeInterval = 10 * 60

    /// Removes leftover Inbox entries older than `sweepAge`, except any a flow or the router holds.
    static func sweep() {
        sweep(documentsURL: documentsURL, temporaryURL: FileManager.default.temporaryDirectory)
    }

    static func sweep(
        documentsURL: URL,
        temporaryURL: URL,
        olderThan age: TimeInterval = sweepAge,
        now: Date = .now,
        addedDate: (URL) -> Date? = addedToDirectoryDate
    ) {
        let fileManager = FileManager.default
        let cutoff = now.addingTimeInterval(-age)
        func sweepDirectory(_ directory: URL) {
            let children = (try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            )) ?? []
            for child in children where !isProtected(child) && !holdsProtectedEntry(child) {
                // No readable date means unknown age, so the entry stays.
                guard let added = addedDate(child), added < cutoff else { continue }
                try? fileManager.removeItem(at: child)
            }
        }

        sweepDirectory(documentsURL.appendingPathComponent(inboxName, isDirectory: true))
        let entries = (try? fileManager.contentsOfDirectory(
            at: temporaryURL,
            includingPropertiesForKeys: nil,
            options: []
        )) ?? []
        for entry in entries where entry.lastPathComponent.hasSuffix(temporaryInboxSuffix) {
            sweepDirectory(entry)
        }
    }

    /// When the entry reached its Inbox folder, falling back to its creation date.
    static func addedToDirectoryDate(_ url: URL) -> Date? {
        let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        return values?.addedToDirectoryDate ?? values?.creationDate
    }

    // MARK: - Protection

    private static let protectedPaths = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// Marks URLs a flow or the router holds, so no sweep deletes them however old they are.
    /// `delete` and `unprotect` lift the mark.
    static func protect(_ urls: [URL]) {
        let keys = urls.map(pathKey)
        protectedPaths.withLock { $0.formUnion(keys) }
    }

    static func unprotect(_ urls: [URL]) {
        let keys = urls.map(pathKey)
        protectedPaths.withLock { $0.subtract(keys) }
    }

    static func isProtected(_ url: URL) -> Bool {
        let key = pathKey(url)
        return protectedPaths.withLock { $0.contains(key) }
    }

    /// A folder is held when any file inside it is, so a held `Disc 1/01.mp3` keeps `Disc 1`.
    private static func holdsProtectedEntry(_ url: URL) -> Bool {
        let prefix = pathKey(url) + "/"
        return protectedPaths.withLock { $0.contains { $0.hasPrefix(prefix) } }
    }

    /// Whether two URLs name the same Inbox entry, however the path is spelled (`/private/var` vs `/var`).
    static func isSameEntry(_ lhs: URL, _ rhs: URL) -> Bool {
        pathKey(lhs) == pathKey(rhs)
    }

    private static func pathKey(_ url: URL) -> String {
        canonicalComponents(url).joined(separator: "/")
    }

    /// Deletes only URLs that are inside an Inbox. Anything else is left alone.
    static func delete(_ urls: [URL]) {
        unprotect(urls)
        for url in urls where isAppOwned(url) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    /// `/private/var/…` and `/var/…` name the same file, and a URL that doesn't exist yet may use either
    /// spelling, so both sides drop the `/private` prefix after resolving symlinks.
    private static func canonicalComponents(_ url: URL) -> [String] {
        var path = url.standardizedFileURL.resolvingSymlinksInPath().path(percentEncoded: false)
        if path.hasPrefix("/private/") {
            path.removeFirst("/private".count)
        }
        return path.split(separator: "/").map(String.init)
    }
}
