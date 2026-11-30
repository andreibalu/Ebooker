//
//  ImportHandoff.swift
//  Pageless
//

import Foundation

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

    /// Empties both Inbox folders. Call at launch, when no import can be open.
    static func sweep() {
        sweep(documentsURL: documentsURL, temporaryURL: FileManager.default.temporaryDirectory)
    }

    static func sweep(documentsURL: URL, temporaryURL: URL) {
        let fileManager = FileManager.default
        empty(documentsURL.appendingPathComponent(inboxName, isDirectory: true), fileManager: fileManager)

        let entries = (try? fileManager.contentsOfDirectory(
            at: temporaryURL,
            includingPropertiesForKeys: nil,
            options: []
        )) ?? []
        for entry in entries where entry.lastPathComponent.hasSuffix(temporaryInboxSuffix) {
            empty(entry, fileManager: fileManager)
        }
    }

    /// Deletes only URLs that are inside an Inbox. Anything else is left alone.
    static func delete(_ urls: [URL]) {
        for url in urls where isAppOwned(url) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
    }

    private static func empty(_ directory: URL, fileManager: FileManager) {
        let children = (try? fileManager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        )) ?? []
        for child in children {
            try? fileManager.removeItem(at: child)
        }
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
