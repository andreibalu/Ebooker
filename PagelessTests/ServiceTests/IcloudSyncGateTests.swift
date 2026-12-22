//
//  IcloudSyncGateTests.swift
//  PagelessTests
//

import Foundation
import Testing
@testable import Pageless

@MainActor
struct IcloudSyncGateTests {
    @Test func capturedActiveStateIgnoresPreferenceMutationUntilRelaunch() {
        let defaults = UserDefaults.standard
        let originalPreference = defaults.object(forKey: AppSettingKey.iCloudSyncEnabled.rawValue)
        defer {
            if let originalPreference {
                defaults.set(originalPreference, forKey: AppSettingKey.iCloudSyncEnabled.rawValue)
            } else {
                defaults.removeObject(forKey: AppSettingKey.iCloudSyncEnabled.rawValue)
            }
        }

        let activeAtLaunch = IcloudSyncGate.isEnabled()
        defaults.set(!defaults.value(for: AppSettings.iCloudSyncEnabled), for: AppSettings.iCloudSyncEnabled)

        #expect(IcloudSyncGate.isEnabled() == activeAtLaunch)
        #expect(IcloudSyncGate.isEnabled() == IcloudSyncGate.enabledAtLaunch)
    }
}
