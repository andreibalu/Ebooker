//
//  ImportTestSupport.swift
//  PagelessTests
//

import Foundation
import SwiftData
@testable import Pageless

extension LibraryImportService {
    /// Test shorthand: import a pending selection as prepared, with no edits.
    @discardableResult
    static func importAudiobook(
        from pending: PendingImportSelection,
        title: String,
        author: String,
        modelContext: ModelContext,
        mutationEnvironment: LibraryMutationEnvironment = .live(),
        copy: ImportCopyWorker.CopySeam? = nil
    ) async throws -> Audiobook {
        try await importAudiobook(
            from: pending,
            tracks: pending.tracks,
            title: title,
            author: author,
            coverArtData: pending.coverArtData,
            modelContext: modelContext,
            mutationEnvironment: mutationEnvironment,
            copy: copy
        )
    }
}

enum TestAudio {
    /// A short silent 16-bit mono PCM WAV that AVFoundation reads as playable audio.
    @discardableResult
    static func writeWAV(to url: URL, seconds: Double = 0.2, sampleRate: Int = 8000) throws -> URL {
        let sampleCount = Int(seconds * Double(sampleRate))
        let dataSize = sampleCount * 2
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + dataSize))
        data.append(contentsOf: Array("WAVE".utf8))
        data.append(contentsOf: Array("fmt ".utf8)); append(UInt32(16))
        append(UInt16(1)); append(UInt16(1)); append(UInt32(sampleRate))
        append(UInt32(sampleRate * 2)); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(UInt32(dataSize))
        data.append(Data(count: dataSize))
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    static func makeTempDirectory(_ label: String = "import-test") throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
