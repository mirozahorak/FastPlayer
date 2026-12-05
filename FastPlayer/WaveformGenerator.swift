import Foundation
import AVFoundation
import Accelerate

// Decode in bounded chunks, reducing each time bucket with Accelerate rather than
// doing floating-point time arithmetic for every sample in Swift.
enum WaveformGenerator {
    nonisolated static func generate(for url: URL,
        progress: @Sendable ([Float], Double) async -> Void = { _, _ in }
    ) async throws -> [Float] {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { return [] }
        let seconds = try await asset.load(.duration).seconds
        guard seconds.isFinite, seconds > 0 else { throw Failure.unavailable }
        try Task.checkCancellation()
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else { throw Failure.unavailable }
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? Failure.unavailable }
        // A broken decoder must not leave the UI waiting indefinitely.
        let watchdog = Task.detached {
            do { try await Task.sleep(for: .seconds(45)); reader.cancelReading() }
            catch { }
        }
        defer { watchdog.cancel() }
        return try await withTaskCancellationHandler {
            var peaks = [Float](repeating: 0, count: 1000)
            var lastUpdate = Date.distantPast
            while reader.status == .reading {
                try Task.checkCancellation()
                let position: Double? = try autoreleasepool {
                    guard let buffer = output.copyNextSampleBuffer() else { return nil }
                    guard let block = CMSampleBufferGetDataBuffer(buffer) else { throw Failure.unavailable }
                    let length = CMBlockBufferGetDataLength(block)
                    guard length > 0 else { return 0 }
                    let start = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
                    let span = CMSampleBufferGetDuration(buffer).seconds
                    guard start.isFinite, span.isFinite, span > 0 else { throw Failure.unavailable }
                    var data = Data(count: length)
                    let status = data.withUnsafeMutableBytes {
                        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!)
                    }
                    guard status == noErr else { throw Failure.unavailable }
                    let count = length / MemoryLayout<Int16>.size
                    var floats = [Float](repeating: 0, count: count)
                    data.withUnsafeBytes { bytes in
                        vDSP_vflt16(bytes.bindMemory(to: Int16.self).baseAddress!, 1, &floats, 1, vDSP_Length(count))
                    }
                    // Only the handful of bins touched by this buffer need indexing.
                    let first = min(999, max(0, Int(start / seconds * 1000)))
                    let last = min(999, max(first, Int((start + span) / seconds * 1000)))
                    floats.withUnsafeBufferPointer { values in
                        for bin in first...last {
                            let lower = max(0, min(count, Int(ceil((Double(bin) * seconds / 1000 - start) / span * Double(count)))))
                            let upper = max(lower, min(count, Int(ceil((Double(bin + 1) * seconds / 1000 - start) / span * Double(count)))))
                            guard upper > lower else { continue }
                            var peak: Float = 0
                            vDSP_maxmgv(values.baseAddress! + lower, 1, &peak, vDSP_Length(upper - lower))
                            peaks[bin] = max(peaks[bin], peak / 32768)
                        }
                    }
                    return min(1, max(0, (start + span) / seconds))
                }
                guard let position else { break }
                if Date().timeIntervalSince(lastUpdate) > 0.2 {
                    lastUpdate = Date()
                    await progress(peaks, position)
                }
            }
            try Task.checkCancellation()
            guard reader.status == .completed else { throw reader.error ?? Failure.unavailable }
            return peaks
        } onCancel: { reader.cancelReading() }
    }

    enum Failure: LocalizedError {
        case unavailable
        var errorDescription: String? { "Waveform unavailable. You can retry; playback is still available." }
    }
}
