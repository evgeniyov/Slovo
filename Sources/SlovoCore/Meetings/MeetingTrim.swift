import AVFoundation
import Foundation

public enum MeetingTrimError: Error {
    case invalidRange
    case noMedia
    case videoExportFailed
}

enum MeetingTrim {
    struct Files: Sendable {
        var microphone: URL?
        var system: URL?
        var screen: URL?
    }

    static func write(_ files: Files, to folder: URL, range: Range<TimeInterval>) async throws -> Files {
        let audio = try await Task.detached(priority: .userInitiated) {
            let microphone = try files.microphone.flatMap { try copyAudio($0, to: folder, range: range) }
            let system = try files.system.flatMap { try copyAudio($0, to: folder, range: range) }
            return Files(microphone: microphone, system: system, screen: nil)
        }.value
        var result = audio
        if let screen = files.screen {
            result.screen = try await copyVideo(screen, to: folder, range: range)
        }
        guard result.microphone != nil || result.system != nil || result.screen != nil else {
            throw MeetingTrimError.noMedia
        }
        return result
    }

    private static func copyAudio(_ source: URL, to folder: URL, range: Range<TimeInterval>) throws -> URL? {
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        let input = try AVAudioFile(forReading: source)
        let rate = input.processingFormat.sampleRate
        guard rate > 0, let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: 8192) else {
            throw MeetingErrors.unsupportedAudioFormat()
        }
        let start = min(input.length, AVAudioFramePosition((range.lowerBound * rate).rounded()))
        let end = min(input.length, AVAudioFramePosition((range.upperBound * rate).rounded()))
        guard start < end else { return nil }

        let destination = folder.appendingPathComponent(source.lastPathComponent)
        let output = try AVAudioFile(forWriting: destination, settings: input.fileFormat.settings,
                                     commonFormat: input.processingFormat.commonFormat,
                                     interleaved: input.processingFormat.isInterleaved)
        defer {
            if #available(macOS 15, *) { output.close() }
        }
        input.framePosition = start
        while input.framePosition < end {
            let count = min(Int64(buffer.frameCapacity), end - input.framePosition)
            try input.read(into: buffer, frameCount: AVAudioFrameCount(count))
            guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
            try output.write(from: buffer)
        }
        return destination
    }

    private static func copyVideo(_ source: URL, to folder: URL, range: Range<TimeInterval>) async throws -> URL? {
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        let asset = AVURLAsset(url: source)
        let duration = try await asset.load(.duration)
        let start = CMTime(seconds: range.lowerBound, preferredTimescale: 60_000)
        let end = min(duration, CMTime(seconds: range.upperBound, preferredTimescale: 60_000))
        guard start < end else { return nil }
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else {
            throw MeetingTrimError.videoExportFailed
        }
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        export.timeRange = CMTimeRange(start: start, end: end)
        if #available(macOS 15.0, *) {
            try await export.export(to: destination, as: .mov)
        } else {
            export.outputURL = destination
            export.outputFileType = .mov
            await export.export()
            guard export.status == .completed else { throw export.error ?? MeetingTrimError.videoExportFailed }
        }
        return destination
    }
}
