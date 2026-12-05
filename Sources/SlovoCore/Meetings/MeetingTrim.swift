import AVFoundation
import Foundation

public enum MeetingTrimError: Error {
    case invalidRange
    case noMedia
    case videoExportFailed
}

public struct MeetingEditPlan: Sendable {
    struct Part: Sendable {
        let source: Range<TimeInterval>
        let outputStart: TimeInterval
    }

    public let removed: [Range<TimeInterval>]
    public let duration: TimeInterval
    let parts: [Part]

    public init(sourceDuration: TimeInterval, removing cuts: [Range<TimeInterval>]) throws {
        guard sourceDuration.isFinite, sourceDuration > 0,
              cuts.allSatisfy({ !$0.isEmpty && $0.lowerBound >= 0 && $0.upperBound <= sourceDuration }) else {
            throw MeetingTrimError.invalidRange
        }
        var removed: [Range<TimeInterval>] = []
        for cut in cuts.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            if let last = removed.last, cut.lowerBound <= last.upperBound {
                removed[removed.count - 1] = last.lowerBound..<max(last.upperBound, cut.upperBound)
            } else {
                removed.append(cut)
            }
        }

        var parts: [Part] = []
        var sourceStart: TimeInterval = 0
        var outputStart: TimeInterval = 0
        for cut in removed + [sourceDuration..<sourceDuration] {
            if cut.lowerBound > sourceStart {
                parts.append(Part(source: sourceStart..<cut.lowerBound, outputStart: outputStart))
                outputStart += cut.lowerBound - sourceStart
            }
            sourceStart = cut.upperBound
        }
        guard !parts.isEmpty else { throw MeetingTrimError.invalidRange }
        self.removed = removed
        self.duration = outputStart
        self.parts = parts
    }

    func outputTime(for sourceTime: TimeInterval) -> TimeInterval? {
        guard let part = parts.first(where: { $0.source.contains(sourceTime) }) else { return nil }
        return part.outputStart + sourceTime - part.source.lowerBound
    }

    public func sourceTime(forOutputTime time: TimeInterval) -> TimeInterval? {
        guard time >= 0, time <= duration, let part = parts.last(where: { $0.outputStart <= time }) else {
            return nil
        }
        return min(part.source.upperBound, part.source.lowerBound + (time - part.outputStart))
    }
}

enum MeetingTrim {
    struct Files: Sendable {
        var microphone: URL?
        var system: URL?
        var screen: URL?
    }

    static func write(_ files: Files, to folder: URL, plan: MeetingEditPlan) async throws -> Files {
        var result = try await writeAudio(files, to: folder, plan: plan)
        if let screen = files.screen {
            result.screen = try await copyVideo(screen, to: folder, plan: plan)
        }
        guard result.microphone != nil || result.system != nil || result.screen != nil else {
            throw MeetingTrimError.noMedia
        }
        return result
    }

    static func writeAudio(_ files: Files, to folder: URL, plan: MeetingEditPlan) async throws -> Files {
        try await Task.detached(priority: .userInitiated) {
            let microphone = try files.microphone.flatMap { try copyAudio($0, to: folder, plan: plan) }
            let system = try files.system.flatMap { try copyAudio($0, to: folder, plan: plan) }
            return Files(microphone: microphone, system: system, screen: nil)
        }.value
    }

    private static func copyAudio(_ source: URL, to folder: URL, plan: MeetingEditPlan) throws -> URL? {
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let rate = format.sampleRate
        guard rate.isFinite, rate > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192),
              let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else {
            throw MeetingErrors.unsupportedAudioFormat()
        }
        func frame(at time: TimeInterval) -> AVAudioFramePosition {
            AVAudioFramePosition((time * rate).rounded())
        }
        let length = input.length
        guard plan.parts.contains(where: { frame(at: $0.source.lowerBound) < min(length, frame(at: $0.source.upperBound)) }) else {
            return nil
        }

        let destination = folder.appendingPathComponent(source.lastPathComponent)
        let output = try AVAudioFile(forWriting: destination, settings: input.fileFormat.settings,
                                     commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        defer {
            if #available(macOS 15, *) { output.close() }
        }
        silence.frameLength = silence.frameCapacity
        for channel in UnsafeMutableAudioBufferListPointer(silence.mutableAudioBufferList) {
            channel.mData?.initializeMemory(as: UInt8.self, repeating: 0, count: Int(channel.mDataByteSize))
        }
        for (index, part) in plan.parts.enumerated() {
            let next = index + 1
            let outputEnd = next < plan.parts.count ? plan.parts[next].outputStart : plan.duration
            let targetLength = frame(at: outputEnd) - frame(at: part.outputStart)
            let start = min(length, frame(at: part.source.lowerBound))
            let end = min(length, frame(at: part.source.upperBound), start + targetLength)
            if start < end {
                input.framePosition = start
                while input.framePosition < end {
                    let count = min(Int64(buffer.frameCapacity), end - input.framePosition)
                    try input.read(into: buffer, frameCount: AVAudioFrameCount(count))
                    guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
                    try output.write(from: buffer)
                }
            }
            // One track can end early. Its silence must occupy the same interval as media on the other track.
            var padding = targetLength - (end - start)
            while padding > 0 {
                silence.frameLength = AVAudioFrameCount(min(Int64(silence.frameCapacity), padding))
                try output.write(from: silence)
                padding -= Int64(silence.frameLength)
            }
        }
        return destination
    }

    private static func copyVideo(_ source: URL, to folder: URL, plan: MeetingEditPlan) async throws -> URL? {
        guard FileManager.default.fileExists(atPath: source.path) else { return nil }
        let asset = AVURLAsset(url: source)
        guard let video = try await asset.loadTracks(withMediaType: .video).first else { return nil }
        let available = try await video.load(.timeRange)
        let composition = AVMutableComposition()
        guard let track = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw MeetingTrimError.videoExportFailed
        }
        track.preferredTransform = try await video.load(.preferredTransform)
        func time(_ seconds: TimeInterval) -> CMTime {
            CMTime(seconds: seconds, preferredTimescale: 60_000)
        }
        for part in plan.parts {
            let start = time(part.source.lowerBound)
            let end = time(part.source.upperBound)
            let slice = CMTimeRange(start: start, end: end).intersection(available)
            guard !slice.isEmpty, slice.isValid else { continue }
            try track.insertTimeRange(slice, of: video, at: time(part.outputStart) + (slice.start - start))
        }
        guard !track.segments.isEmpty else { return nil }
        guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw MeetingTrimError.videoExportFailed
        }
        let destination = folder.appendingPathComponent(source.lastPathComponent)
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
