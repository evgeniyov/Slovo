import Foundation

/// Maps capture timestamps to the same pause-free timeline for every track.
final class MeetingRecordingTimeline: @unchecked Sendable {
    let origin: UInt64
    private let lock = NSLock()
    private var pauses: [Range<Int64>] = []
    private var pauseStart: Int64?

    init(origin: UInt64) {
        self.origin = origin
    }

    func pause(at hostTime: UInt64) {
        lock.withLock {
            guard pauseStart == nil else { return }
            pauseStart = frame(at: hostTime)
        }
    }

    func resume(at hostTime: UInt64) {
        lock.withLock {
            guard let start = pauseStart else { return }
            pauses.append(start..<max(start, frame(at: hostTime)))
            pauseStart = nil
        }
    }

    func frame(at hostTime: UInt64) -> Int64 {
        MeetingTrackWriter.frame(at: hostTime, origin: origin)
    }

    func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(pauses: pauses + (pauseStart.map { [$0..<Int64.max] } ?? []))
        }
    }

    struct Snapshot {
        let pauses: [Range<Int64>]

        func omittedFrames(before frame: Int64) -> Int64 {
            pauses.reduce(0) { $0 + max(0, min(frame, $1.upperBound) - $1.lowerBound) }
        }

        func includes(_ frame: Int64) -> Bool {
            !pauses.contains { $0.contains(frame) }
        }

        func retainedParts(of buffer: Range<Int64>) -> [Range<Int64>] {
            var parts: [Range<Int64>] = []
            var start = buffer.lowerBound
            for pause in pauses where pause.overlaps(buffer) {
                if start < pause.lowerBound {
                    parts.append(start..<pause.lowerBound)
                }
                start = min(buffer.upperBound, pause.upperBound)
            }
            if start < buffer.upperBound {
                parts.append(start..<buffer.upperBound)
            }
            return parts
        }
    }
}
