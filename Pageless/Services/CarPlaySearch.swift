//
//  CarPlaySearch.swift
//  Pageless
//

import CryptoKit
import Foundation

/// Pure ranking and local-cache helpers for CarPlay voice search.
enum CarPlaySearch {
    enum Source: Equatable, Sendable {
        case library(id: UUID)
        case audiobookshelf(itemID: String)
        case catalog(catalogID: String)
        case librivox(id: String)
    }

    struct LibraryMatch: Equatable, Sendable {
        let id: UUID
        let title: String
        let subtitle: String
        let coverData: Data?
    }

    struct ABSCandidate: Equatable, Sendable {
        let id: String
        let title: String
        let author: String
        let subtitle: String?
        let narrator: String?
        let seriesNames: [String]
        let durationSeconds: Double
    }

    struct CatalogCandidate: Equatable, Sendable {
        let id: String
        let title: String
        let author: String
        let durationSeconds: Double
    }

    struct LibriVoxCandidate: Equatable, Sendable {
        let id: String
        let title: String
        let author: String
        let durationSeconds: Double
    }

    struct Result: Equatable, Sendable {
        let title: String
        let subtitle: String
        let source: Source
        let coverData: Data?
    }

    /// Ranks CarPlay search results: visible library matches first, then cached Audiobookshelf
    /// items, then legacy seed catalog and LibriVox cache. Items already in the library
    /// (`libraryABSItemIDs` / `libraryCatalogIDs`) collapse to the library row.
    static func rank(
        query: String,
        libraryMatches: [LibraryMatch],
        libraryABSItemIDs: Set<String>,
        libraryCatalogIDs: Set<String>,
        audiobookshelf: [ABSCandidate],
        catalog: [CatalogCandidate],
        librivox: [LibriVoxCandidate],
        limit: Int = 30
    ) -> [Result] {
        let words = MomentSearch.words(query)
        guard !words.isEmpty, limit > 0 else { return [] }

        var results: [Result] = []
        results.reserveCapacity(min(limit, libraryMatches.count + 10))

        // 1. Visible library books (already matched and ranked by LibrarySearch)
        for match in libraryMatches {
            results.append(Result(
                title: match.title,
                subtitle: match.subtitle,
                source: .library(id: match.id),
                coverData: match.coverData
            ))
            if results.count >= limit { return results }
        }

        // 2. Cached Audiobookshelf browse items (when connected)
        let matchedABS = audiobookshelf.compactMap { item -> (item: ABSCandidate, tier: Int)? in
            guard !libraryABSItemIDs.contains(item.id) else { return nil }
            let foldedTitle = MomentSearch.fold(item.title)
            var fields = [foldedTitle, MomentSearch.fold(item.author)]
            if let subtitle = item.subtitle, !subtitle.isEmpty {
                fields.append(MomentSearch.fold(subtitle))
            }
            if let narrator = item.narrator, !narrator.isEmpty {
                fields.append(MomentSearch.fold(narrator))
            }
            fields.append(contentsOf: item.seriesNames.map(MomentSearch.fold))
            guard words.allSatisfy({ word in fields.contains { $0.contains(word) } }) else { return nil }
            let tier = foldedTitle.hasPrefix(words[0]) ? 0 : (foldedTitle.contains(words[0]) ? 1 : 2)
            return (item, tier)
        }.sorted { lhs, rhs in
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            return lhs.item.title.localizedCaseInsensitiveCompare(rhs.item.title) == .orderedAscending
        }

        for entry in matchedABS {
            let item = entry.item
            let durationText = item.durationSeconds > 0
                ? TimeFormatter.durationSummary(seconds: item.durationSeconds)
                : "Audiobookshelf"
            let authorText = item.author.isEmpty ? "Unknown Author" : item.author
            results.append(Result(
                title: item.title,
                subtitle: "\(authorText) · \(durationText)",
                source: .audiobookshelf(itemID: item.id),
                coverData: nil
            ))
            if results.count >= limit { return results }
        }

        // 3. Hardcoded legacy seed catalog
        var seenFreeTitles = Set<String>()
        for entry in catalog {
            guard !libraryCatalogIDs.contains(entry.id) else { continue }
            let foldedTitle = MomentSearch.fold(entry.title)
            let fields = [foldedTitle, MomentSearch.fold(entry.author)]
            guard words.allSatisfy({ word in fields.contains { $0.contains(word) } }) else { continue }
            seenFreeTitles.insert(foldedTitle)
            let durationText = TimeFormatter.durationSummary(seconds: entry.durationSeconds)
            results.append(Result(
                title: entry.title,
                subtitle: "\(entry.author) · \(durationText)",
                source: .catalog(catalogID: entry.id),
                coverData: nil
            ))
            if results.count >= limit { return results }
        }

        // 4. Local LibriVox catalog
        for book in librivox {
            guard !libraryCatalogIDs.contains(book.id) else { continue }
            let foldedTitle = MomentSearch.fold(book.title)
            guard !seenFreeTitles.contains(foldedTitle) else { continue }
            let fields = [foldedTitle, MomentSearch.fold(book.author)]
            guard words.allSatisfy({ word in fields.contains { $0.contains(word) } }) else { continue }
            seenFreeTitles.insert(foldedTitle)
            let duration = book.durationSeconds > 0
                ? TimeFormatter.durationSummary(seconds: book.durationSeconds)
                : "Unknown length"
            results.append(Result(
                title: book.title,
                subtitle: "\(book.author) · \(duration)",
                source: .librivox(id: book.id),
                coverData: nil
            ))
            if results.count >= limit { return results }
        }

        return results
    }
}

/// Reads cached Audiobookshelf browse pages from `ABSResponseCache` without network calls.
enum CarPlayABSCache {
    static func cachedBookItems(baseURL: URL, username: String?) -> [ABSLibraryItem] {
        let identity = baseURL.absoluteString + "\n" + (username ?? "")
        let hash = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Audiobookshelf", isDirectory: true)
            .appendingPathComponent(hash, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return []
        }
        let decoder = JSONDecoder()
        var seen = Set<String>()
        var items: [ABSLibraryItem] = []
        for url in files where url.pathExtension == "json" {
            guard let data = try? Data(contentsOf: url),
                  let page = try? decoder.decode(ABSPage.self, from: data) else { continue }
            for item in page.results where item.mediaType == "book" {
                if seen.insert(item.id).inserted {
                    items.append(item)
                }
            }
        }
        return items
    }
}
