import Foundation

@MainActor
final class LibriVoxDownloadRuntime {
    let manager: LibriVoxDownloadManager

    init(
        coordinator: LibriVoxDownloadCoordinating,
        activityController: DownloadLiveActivityControlling,
        isAppActive: @escaping @MainActor () -> Bool = { true }
    ) {
        let hub = DownloadLiveActivityHub.shared
        hub.configure(controller: activityController, isAppActive: isAppActive)
        manager = LibriVoxDownloadManager(
            coordinator: coordinator,
            activityController: activityController,
            activityHub: hub,
            isAppActive: isAppActive
        )
    }
}
