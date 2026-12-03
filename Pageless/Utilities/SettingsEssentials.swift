//
//  SettingsEssentials.swift
//  Pageless
//
//  Read-only facts the Settings sheet shows: the app version, the voice permissions' status
//  and how much downloaded audio this iPhone holds.
//

import AVFAudio
import Foundation
import Speech

/// "1.4 (37)": `CFBundleShortVersionString (CFBundleVersion)`.
enum AppVersionInfo {
    static func displayString(info: [String: Any]? = Bundle.main.infoDictionary) -> String {
        let version = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "\(version) (\(build))"
    }
}

/// The status of a permission as Settings shows it. Reading it never prompts: the onboarding
/// Permissions scene is the app's only up-front request.
enum PermissionDisplayState: Equatable {
    case allowed
    case denied
    case notAsked

    var title: String {
        switch self {
        case .allowed: "Allowed"
        case .denied: "Off"
        case .notAsked: "Not asked"
        }
    }

    static var microphone: PermissionDisplayState {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .allowed
        case .denied: .denied
        default: .notAsked
        }
    }

    static var speechRecognition: PermissionDisplayState {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized: .allowed
        case .denied, .restricted: .denied
        default: .notAsked
        }
    }
}

/// Downloaded audio on this iPhone: every source's book files live under
/// `Application Support/Audiobooks`, and Audiobookshelf stages tracks in `ABSDownloads`.
nonisolated enum DownloadedAudioStorage {
    static var directories: [URL] {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return [
            support.appendingPathComponent("Audiobooks", isDirectory: true),
            support.appendingPathComponent("ABSDownloads", isDirectory: true),
        ]
    }

    /// Walks the folders off the main actor; a large library has thousands of files.
    @concurrent
    static func totalBytes() async -> Int64 {
        totalBytes(in: directories)
    }

    static func totalBytes(in directories: [URL]) -> Int64 {
        let keys: [URLResourceKey] = [.isRegularFileKey, .totalFileAllocatedSizeKey, .fileAllocatedSizeKey]
        var total: Int64 = 0
        for directory in directories {
            guard let enumerator = FileManager.default.enumerator(
                at: directory,
                includingPropertiesForKeys: keys,
                options: [],
                errorHandler: { _, _ in true }
            ) else { continue }
            for case let url as URL in enumerator {
                guard let values = try? url.resourceValues(forKeys: Set(keys)),
                      values.isRegularFile == true else { continue }
                total += Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
            }
        }
        return total
    }

    static func displayString(bytes: Int64) -> String {
        guard bytes > 0 else { return "None" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
