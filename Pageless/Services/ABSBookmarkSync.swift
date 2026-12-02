//
//  ABSBookmarkSync.swift
//  Pageless
//

import CryptoKit
import Foundation
import Observation

/// Two-way sync between the moments of Audiobookshelf books and the server's bookmarks.
@MainActor
@Observable
final class ABSBookmarkSync {
    static let shared = ABSBookmarkSync()

    /// UserDefaults key: hashes of the accounts that turned Sync Bookmarks on.
    static let enabledAccountsKey = "abs.bookmarkSync.enabled"

    @ObservationIgnored private let accountProvider: () -> ABSAccount
    @ObservationIgnored private let defaults: UserDefaults
    private var enabledAccounts: Set<String>

    init(account: @escaping () -> ABSAccount = { .shared }, defaults: UserDefaults = .standard) {
        self.accountProvider = account
        self.defaults = defaults
        self.enabledAccounts = Set(defaults.stringArray(forKey: Self.enabledAccountsKey) ?? [])
    }

    /// Sync Bookmarks for the connected server and user. Off by default, and false while nothing
    /// is connected.
    var isEnabled: Bool {
        get {
            guard let key = accountKey else { return false }
            return enabledAccounts.contains(key)
        }
        set {
            guard let key = accountKey, newValue != enabledAccounts.contains(key) else { return }
            if newValue { enabledAccounts.insert(key) } else { enabledAccounts.remove(key) }
            defaults.set(enabledAccounts.sorted(), forKey: Self.enabledAccountsKey)
        }
    }

    func reconcile(itemID: String) async {}

    func reconcileAll() async {}

    func momentWillBeDeleted(_ moment: Moment) {}

    func momentDidChange(_ moment: Moment) {}

    private var accountKey: String? {
        guard let summary = accountProvider().summary else { return nil }
        return Self.hash([summary.baseURL.absoluteString, summary.username ?? ""])
    }

    /// A token-free fingerprint, so neither a server address nor a user name is stored in the clear.
    nonisolated static func hash(_ parts: [String]) -> String {
        SHA256.hash(data: Data(parts.joined(separator: "\n").utf8))
            .map { String(format: "%02x", $0) }.joined()
    }
}
