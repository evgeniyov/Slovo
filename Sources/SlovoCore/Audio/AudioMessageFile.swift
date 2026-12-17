import AVFoundation
import Foundation

/// Encodes dictation audio as an `.m4a` (AAC) file for pasting as a voice message
/// into messengers and other apps that accept audio attachments.
public enum AudioMessageFile {
    /// Writes `audio` as an MPEG-4 AAC `.m4a` file, creating the parent folder.
    public static func write(_ audio: RecordedAudio, to url: URL) throws {
        guard !audio.samples.isEmpty, audio.sampleRate.isFinite, audio.sampleRate > 0 else {
            throw SlovoError(CoreStrings.format("audio.error.writeFailed", table: .audio, "empty audio"))
        }
        guard let inputFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: audio.sampleRate,
                                              channels: 1, interleaved: false) else {
            throw SlovoError(CoreStrings.string("audio.error.formatUnsupported", table: .audio))
        }
        // Let Core Audio choose a bitrate valid for `audio.sampleRate` (e.g., 16 kHz mono
        // rejects 64 kbps with '!dat' / 560226676).
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: audio.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let file = try AVAudioFile(forWriting: url, settings: settings,
                                       commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunkFrames = 16_384
            guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat, frameCapacity: AVAudioFrameCount(chunkFrames)),
                  let channel = buffer.floatChannelData?[0] else {
                throw SlovoError(CoreStrings.string("audio.error.formatUnsupported", table: .audio))
            }
            var offset = 0
            while offset < audio.samples.count {
                let count = min(chunkFrames, audio.samples.count - offset)
                audio.samples.withUnsafeBufferPointer { source in
                    if let base = source.baseAddress {
                        for index in 0..<count {
                            let sample = base[offset + index]
                            channel[index] = sample.isFinite ? max(-1, min(1, sample)) : 0
                        }
                    }
                }
                buffer.frameLength = AVAudioFrameCount(count)
                try file.write(from: buffer)
                offset += count
            }
            if #available(macOS 15.0, *) {
                file.close()
            }
        } catch let error as SlovoError {
            throw error
        } catch {
            try? FileManager.default.removeItem(at: url)
            throw SlovoError(CoreStrings.format("audio.error.writeFailed", table: .audio, error.localizedDescription))
        }
    }

    /// `yyyy-MM-dd/Voice-yyyy-MM-dd-HHmmss-<4hex>.m4a`, stored under `AppDirectories.recordingsFolder`.
    public static func relativePath(for id: UUID, date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return "\(day)/\(fileName(for: id, date: date, calendar: calendar))"
    }

    /// Clean human-readable filename for messengers and Finder (`Voice-2026-12-17-153012-a1b2.m4a`).
    public static func fileName(for id: UUID, date: Date, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let stamp = String(format: "%04d-%02d-%02d-%02d%02d%02d",
                           parts.year ?? 0, parts.month ?? 0, parts.day ?? 0,
                           parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
        let suffix = String(id.uuidString.prefix(4)).lowercased()
        return "Voice-\(stamp)-\(suffix).m4a"
    }
}
