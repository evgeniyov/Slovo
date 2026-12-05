import AVFoundation
import CoreAudio
import XCTest
@testable import SlovoCore

@MainActor
final class MeetingsVideoEditTests: XCTestCase {
    func testScreenRecordingSkipsPausedFramesAndCanBeTrimmed() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = MeetingStore(directories: AppDirectories(base: folder))
        var meeting = try store.create(title: "Screen")
        let originalURL = store.screenRecordingURL(for: meeting.id)
        let origin = AudioGetCurrentHostTime()
        let timeline = MeetingRecordingTimeline(origin: origin)
        let writer = try MeetingScreenWriter(url: originalURL, originHostTime: origin, width: 64, height: 64,
                                             timeline: timeline)

        let second = AudioConvertNanosToHostTime(1_000_000_000)
        for index in 0..<40 {
            let time = origin + UInt64(index) * second / 10
            if index == 10 { timeline.pause(at: time) }
            if index == 20 { timeline.resume(at: time) }
            let brightness: UInt8 = [32, 224, 96, 160][index / 10]
            writer.append(try sample(brightness: brightness, at: time))
            try await Task.sleep(for: .milliseconds(15))
        }
        XCTAssertTrue(writer.finish())

        let original = AVURLAsset(url: originalURL)
        let duration = try await original.load(.duration).seconds
        XCTAssertEqual(duration, 3, accuracy: 0.12)
        let originalFrame = try await frame(in: original, at: 1.5)
        XCTAssertEqual(try brightness(of: originalFrame), 96, accuracy: 12)

        meeting.duration = duration
        meeting.status = .recorded
        meeting.hasAudio = false
        meeting.hasScreenRecording = true
        store.update(meeting)
        let copy = try await store.trimmedCopy(of: meeting.id, from: 1.2, to: 1.8, title: "Last part")

        XCTAssertTrue(copy.hasScreenRecording)
        XCTAssertFalse(copy.hasAudio)
        let trimmed = AVURLAsset(url: store.screenRecordingURL(for: copy.id))
        let trimmedDuration = try await trimmed.load(.duration).seconds
        XCTAssertEqual(trimmedDuration, 0.6, accuracy: 0.12)
        let trimmedFrame = try await frame(in: trimmed, at: 0.3)
        XCTAssertEqual(try brightness(of: trimmedFrame), 96, accuracy: 12)

        let edited = try await store.trimmedCopy(of: meeting.id, removing: [1.7..<2.3, 0.6..<1.2], title: "Three parts")
        let editedVideo = AVURLAsset(url: store.screenRecordingURL(for: edited.id))
        let editedDuration = try await editedVideo.load(.duration).seconds
        XCTAssertEqual(editedDuration, duration - 1.2, accuracy: 0.12)
        for (time, expected) in [(0.3, 32.0), (0.85, 96.0), (1.4, 160.0)] {
            let editedFrame = try await frame(in: editedVideo, at: time)
            XCTAssertEqual(try brightness(of: editedFrame), expected, accuracy: 12)
        }
        let unchangedDuration = try await AVURLAsset(url: originalURL).load(.duration).seconds
        XCTAssertEqual(unchangedDuration, duration)
    }

    private func frame(in asset: AVAsset, at time: TimeInterval) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        let tolerance = CMTime(value: 1, timescale: 10)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        return try await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
    }

    private func sample(brightness: UInt8, at time: UInt64) throws -> CMSampleBuffer {
        var pixelBuffer: CVPixelBuffer?
        let result = CVPixelBufferCreate(kCFAllocatorDefault, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixelBuffer)
        XCTAssertEqual(result, kCVReturnSuccess)
        let pixels = try XCTUnwrap(pixelBuffer)
        CVPixelBufferLockBaseAddress(pixels, [])
        let address = try XCTUnwrap(CVPixelBufferGetBaseAddress(pixels)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(pixels)
        for row in 0..<64 {
            for column in 0..<64 {
                let offset = row * stride + column * 4
                address[offset] = brightness
                address[offset + 1] = brightness
                address[offset + 2] = brightness
                address[offset + 3] = 255
            }
        }
        CVPixelBufferUnlockBaseAddress(pixels, [])

        var format: CMVideoFormatDescription?
        let formatResult = CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault,
                                                                       imageBuffer: pixels, formatDescriptionOut: &format)
        XCTAssertEqual(formatResult, noErr)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 10),
                                        presentationTimeStamp: CMClockMakeHostTimeFromSystemUnits(time),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        let sampleResult = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixels,
                                                                   formatDescription: try XCTUnwrap(format),
                                                                   sampleTiming: &timing, sampleBufferOut: &sample)
        XCTAssertEqual(sampleResult, noErr)
        return try XCTUnwrap(sample)
    }

    private func brightness(of image: CGImage) throws -> Double {
        let context = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return Double(try XCTUnwrap(context.data).load(as: UInt8.self))
    }
}
