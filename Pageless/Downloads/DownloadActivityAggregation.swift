//
//  DownloadActivityAggregation.swift
//  Pageless
//

import Foundation

enum DownloadActivityEntryPhase: Equatable, Sendable {
    case preparing
    case downloading
    case cancelling
    case failed
    case complete
}

protocol DownloadActivityEntry {
    var activityTitle: String { get }
    var activityPhase: DownloadActivityEntryPhase { get }
    var completedTracks: Int { get }
    var totalTracks: Int { get }
    var currentTrackFraction: Double { get }
    var errorMessage: String? { get }
}

struct DownloadActivityItem: DownloadActivityEntry, Equatable, Sendable {
    let activityTitle: String
    let activityPhase: DownloadActivityEntryPhase
    let completedTracks: Int
    let totalTracks: Int
    let currentTrackFraction: Double
    let errorMessage: String?

    /// Ensures no URL, server host, or username ever reaches the Lock Screen Live Activity.
    static func sanitizedFailureMessage(
        _ message: String?,
        server: URL? = nil,
        username: String? = nil
    ) -> String? {
        guard let trimmed = message?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return nil
        }
        let lower = trimmed.lowercased()
        if lower.contains("http://") || lower.contains("https://") || lower.contains("://") {
            return "Download failed. Check your connection and retry."
        }
        if let serverString = server?.absoluteString.lowercased(), !serverString.isEmpty,
           lower.contains(serverString) {
            return "Download failed. Check your connection and retry."
        }
        if let host = server?.host()?.lowercased(), !host.isEmpty, lower.contains(host) {
            return "Download failed. Check your connection and retry."
        }
        if let username = username?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !username.isEmpty, lower.contains(username) {
            return "Download failed. Check your connection and retry."
        }
        return trimmed
    }
}

extension LibriVoxDownloadManager.Entry: DownloadActivityEntry {
    var activityTitle: String { metadata.title }

    var activityPhase: DownloadActivityEntryPhase {
        switch phase {
        case .preparing: .preparing
        case .downloading: .downloading
        case .cancelling: .cancelling
        case .failed: .failed
        case .complete: .complete
        }
    }
}

extension DownloadActivitySnapshot {
    @MainActor
    static func aggregate<Entry: DownloadActivityEntry>(
        entries: [Entry]
    ) -> DownloadActivitySnapshot? {
        aggregateAny(entries.map { $0 as any DownloadActivityEntry })
    }

    @MainActor
    static func aggregateAny(
        _ entries: [any DownloadActivityEntry]
    ) -> DownloadActivitySnapshot? {
        guard !entries.isEmpty else { return nil }

        let runnable = entries.filter { entry in
            switch entry.activityPhase {
            case .preparing, .downloading, .cancelling: true
            case .failed, .complete: false
            }
        }
        if !runnable.isEmpty { return aggregateRunnable(runnable) }

        let failed = entries.filter { $0.activityPhase == .failed }
        if !failed.isEmpty {
            return .init(
                title: "Download paused",
                activeBookCount: failed.count,
                completedTracks: failed.reduce(0) { $0 + max(0, $1.completedTracks) },
                totalTracks: failed.reduce(0) { $0 + max(0, $1.totalTracks) },
                progress: weightedProgress(for: failed),
                phase: .failed,
                failureMessage: failed.compactMap {
                    DownloadActivityItem.sanitizedFailureMessage($0.errorMessage)
                }.first
            )
        }

        return .init(
            title: "Downloaded",
            activeBookCount: entries.count,
            completedTracks: entries.reduce(0) { $0 + max(0, $1.completedTracks) },
            totalTracks: entries.reduce(0) { $0 + max(0, $1.totalTracks) },
            progress: 1,
            phase: .complete,
            failureMessage: nil
        )
    }

    @MainActor
    private static func aggregateRunnable(
        _ entries: [any DownloadActivityEntry]
    ) -> DownloadActivitySnapshot {
        .init(
            title: entries.count == 1
                ? entries[0].activityTitle
                : "\(entries.count) books downloading",
            activeBookCount: entries.count,
            completedTracks: entries.reduce(0) { $0 + max(0, $1.completedTracks) },
            totalTracks: entries.reduce(0) { $0 + max(0, $1.totalTracks) },
            progress: weightedProgress(for: entries),
            phase: entries.contains { $0.activityPhase == .downloading } ? .downloading : .preparing,
            failureMessage: nil
        )
    }

    @MainActor
    private static func weightedProgress(
        for entries: [any DownloadActivityEntry]
    ) -> Double {
        let total = entries.reduce(0) { $0 + max(0, $1.totalTracks) }
        guard total > 0 else { return 0 }
        let completed = entries.reduce(0.0) { partial, entry in
            let fraction = entry.activityPhase == .cancelling
                ? 0
                : min(1, max(0, entry.currentTrackFraction))
            return partial + Double(max(0, entry.completedTracks)) + fraction
        }
        return min(1, max(0, completed / Double(total)))
    }
}
