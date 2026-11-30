//
//  ImportCopyWorker.swift
//  Pageless
//

import Foundation

nonisolated struct StagedCopyJob: Sendable, Equatable {
    let source: URL
    let destination: URL
}

/// Copies imported audio into a transaction's staging folder, off the main actor.
///
/// The project's default isolation is the main actor, so everything here is explicitly `nonisolated`
/// and takes only values. Files copy in chunks so a cancel stops within one chunk instead of after a
/// multi-hundred-megabyte `copyItem`, and so progress follows bytes. Nothing here touches the model
/// context or the transaction object: callers own rollback.
nonisolated enum ImportCopyWorker {
    static let defaultChunkSize = 4 * 1024 * 1024

    /// `fraction` is 0...1 by bytes, `completedTracks` counts finished files.
    typealias Progress = @Sendable (_ fraction: Double, _ completedTracks: Int, _ totalTracks: Int) -> Void
    /// Replaces the chunked copy of one file. `onBytes` reports bytes written so far, as a delta.
    typealias CopySeam = @Sendable (_ job: StagedCopyJob, _ onBytes: (Int64) -> Void) throws -> Void

    @concurrent
    static func copyAll(
        _ jobs: [StagedCopyJob],
        chunkSize: Int = defaultChunkSize,
        progress: Progress,
        copy: CopySeam? = nil
    ) async throws {
        let totalBytes = jobs.reduce(Int64(0)) { $0 + fileSize(of: $1.source) }
        var copiedBytes: Int64 = 0
        var lastReported = -1.0

        func fraction(completedTracks: Int) -> Double {
            if totalBytes > 0 { return min(1, Double(copiedBytes) / Double(totalBytes)) }
            return jobs.isEmpty ? 1 : Double(completedTracks) / Double(jobs.count)
        }

        progress(0, 0, jobs.count)
        for (index, job) in jobs.enumerated() {
            try Task.checkCancellation()
            let onBytes: (Int64) -> Void = { delta in
                copiedBytes += delta
                let current = fraction(completedTracks: index)
                // At most ~100 updates over the whole copy, never one per chunk of a small file.
                if current - lastReported >= 0.01 {
                    lastReported = current
                    progress(current, index, jobs.count)
                }
            }
            if let copy {
                try copy(job, onBytes)
            } else {
                try copyFile(job, chunkSize: chunkSize, onBytes: onBytes)
            }
            lastReported = fraction(completedTracks: index + 1)
            progress(lastReported, index + 1, jobs.count)
        }
    }

    /// Chunked copy of one file. Throws `CancellationError` between chunks when the task is cancelled.
    static func copyFile(_ job: StagedCopyJob, chunkSize: Int, onBytes: (Int64) -> Void) throws {
        let accessed = job.source.startAccessingSecurityScopedResource()
        defer { if accessed { job.source.stopAccessingSecurityScopedResource() } }

        let input = try FileHandle(forReadingFrom: job.source)
        defer { try? input.close() }

        guard FileManager.default.createFile(atPath: job.destination.path(percentEncoded: false), contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let output = try FileHandle(forWritingTo: job.destination)
        defer { try? output.close() }

        while true {
            try Task.checkCancellation()
            guard let chunk = try input.read(upToCount: chunkSize), !chunk.isEmpty else { break }
            try output.write(contentsOf: chunk)
            onBytes(Int64(chunk.count))
        }
    }

    private static func fileSize(of url: URL) -> Int64 {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        return Int64(size ?? 0)
    }
}
