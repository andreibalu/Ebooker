//
//  CloudKitImportStatus.swift
//  Pageless
//

import Foundation
import Observation

/// Whether CloudKit has finished an import in this launch, and whether the iCloud account is
/// there. Until both hold, a book folder whose record is still on its way down looks like a
/// leftover, so Settings → Other files keeps its deletes off (docs/ios/icloud-sync.md).
@MainActor @Observable
final class CloudKitImportStatus {
    static let shared = CloudKitImportStatus()

    /// A CloudKit import succeeded since launch, or since the last account change.
    private(set) var importSucceededThisLaunch = false
    private(set) var isAccountAvailable = IcloudSyncGate.hasUbiquityIdentity()

    @ObservationIgnored private var accountObserver: NSObjectProtocol?

    private init() {
        accountObserver = NotificationCenter.default.addObserver(
            forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { CloudKitImportStatus.shared.accountDidChange() }
        }
    }

    /// From `AppDelegate`'s CloudKit event observer, on a finished, successful import. Also the
    /// E2E fixture's way to stand in for one.
    func markImportSucceeded() {
        importSucceededThisLaunch = true
    }

    /// A new account re-imports every record in batches; wait for its first import again.
    func accountDidChange() {
        isAccountAvailable = IcloudSyncGate.hasUbiquityIdentity()
        importSucceededThisLaunch = false
    }

    #if DEBUG
    /// E2E only: an account that is signed out, or back.
    func e2eSetAccountAvailable(_ available: Bool) { isAccountAvailable = available }
    #endif
}
