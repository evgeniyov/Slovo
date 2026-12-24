import XCTest
@testable import SlovoCore

@MainActor
final class GigaAMRecordingSessionTests: XCTestCase {
    private final class Decoder: GigaAMChunkDecoding {
        let started = DictationFakes.Gate()
        var gate: DictationFakes.Gate?
        var windows: [Range<Int>] = []
        var seamWindows: [Range<Int>] = []
        var tail: ArraySlice<Float>?
        var seams: [String]?
        var prefix: [String]?
        var chunkError: Error?
        var tailError: Error?

        func decodeFinalizedChunk(from capture: CaptureBuffer, window: Range<Int>) async throws -> GigaAMChunk? {
            guard capture.finalizedWindow(window) != nil else { return nil }
            windows.append(window)
            started.open()
            await gate?.wait()
            if let chunkError { throw chunkError }
            // Deliberately ignore cancellation to emulate a call already inside sherpa-onnx.
            return GigaAMChunk(end: window.upperBound - 100, text: "  Первая\t часть. ")
        }

        func decodeFinalizedSeam(from capture: CaptureBuffer, window: Range<Int>) async throws -> String? {
            guard capture.finalizedWindow(window) != nil else { return nil }
            seamWindows.append(window)
            return "часть, English"
        }

        func decodeTail(of raw: [Float], from cut: Int, after prefix: [String], seams: [String]) async throws -> String {
            tail = raw[cut...]
            self.prefix = prefix
            self.seams = seams
            if let tailError { throw tailError }
            return GigaAMSeam.join(prefix + [" English\nтекст. "], heard: seams)
        }
    }

    private func captureWindow() -> CaptureBuffer {
        let capture = CaptureBuffer()
        capture.append(Array(repeating: 0.25, count: GigaAMChunker.windowSamples + 300))
        return capture
    }

    func testFinishWaitsForOnePendingChunkAndJoinsItsTextWithTheExactTail() async throws {
        let capture = captureWindow()
        let decoder = Decoder()
        let gate = DictationFakes.Gate()
        decoder.gate = gate
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        session.advance()
        await decoder.started.wait()
        session.advance()
        session.stop()
        let audio = RecordedAudio(samples: capture.takeSamples())
        let finish = Task { try await session.finish(audio: audio, decoder: decoder) }
        gate.open()

        let result = try await finish.value
        XCTAssertEqual(result, "Первая часть. English текст.")
        XCTAssertEqual(decoder.windows, [0..<GigaAMChunker.windowSamples])
        XCTAssertEqual(decoder.tail?.startIndex, GigaAMChunker.windowSamples - 100)
        XCTAssertEqual(decoder.tail?.count, 400)
        XCTAssertEqual(decoder.prefix, ["  Первая\t часть. "])
        // Only 400 samples follow the cut, so its seam is left to the tail.
        XCTAssertEqual(decoder.seams, [])
    }

    func testSeamIsDecodedDuringRecordingOnceTheAudioAfterTheCutIsThere() async throws {
        let capture = captureWindow()
        capture.append(Array(repeating: 0.25, count: GigaAMSeam.sideSamples))
        let decoder = Decoder()
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        for _ in 0..<1_000 where decoder.seamWindows.isEmpty {
            session.advance()
            await Task.yield()
        }
        session.stop()

        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: decoder)
        let cut = GigaAMChunker.windowSamples - 100
        XCTAssertEqual(decoder.seamWindows, [(cut - GigaAMSeam.sideSamples)..<(cut + GigaAMSeam.sideSamples)])
        XCTAssertEqual(decoder.seams, ["часть, English"])
        XCTAssertEqual(result, "Первая часть, English текст.")
    }

    func testJoinTakesPunctuationAndCaseAtTheSeamFromTheWindow() {
        let cases = [
            ("Открой новый файл.", "Который лежит рядом.", "новый файл, который лежит", "Открой новый файл, который лежит рядом."),
            ("Открой новый файл.", "Проверь его.", "новый файл проверь его", "Открой новый файл проверь его."),
            ("Открой новый файл", "Затем проверь.", "новый файл. Затем проверь", "Открой новый файл. Затем проверь."),
            ("Это новый файл.", "Самый важный.", "новый файл — самый важный", "Это новый файл — самый важный."),
            // Names, acronyms and Latin words keep their capital.
            ("Это сделал.", "Роман вчера.", "это сделал Роман вчера", "Это сделал Роман вчера."),
            ("Это новый.", "НДС для всех.", "это новый ндс для", "Это новый НДС для всех."),
            ("Открой новый.", "Docker образ.", "открой новый docker образ", "Открой новый Docker образ."),
            // The window never changes a word: other or repeated words leave the seam alone.
            ("Открой новый файл.", "Проверь его.", "новый фал, проверь его", "Открой новый файл. Проверь его."),
            ("Да.", "Да.", "да, да, да", "Да. Да."),
            ("Открой «новый файл».", "Проверь его.", "новый файл проверь его", "Открой «новый файл». Проверь его.")
        ]
        for (left, right, heard, expected) in cases {
            XCTAssertEqual(GigaAMSeam.join([left, right], heard: [heard]), expected)
        }
        XCTAssertEqual(GigaAMSeam.join(["Один файл.", "", "И другой."], heard: ["один файл и другой", ""]),
                       "Один файл. И другой.")
    }

    func testJoinLowercasesAFunctionWordThatContinuesTheSentence() {
        let cases = [
            (["Открой файл", "И посмотри."], "Открой файл и посмотри."),
            (["Открой файл,", "", "Который лежит рядом."], "Открой файл, который лежит рядом."),
            (["Это пришло", "Из-за ошибки."], "Это пришло из-за ошибки."),
            (["Открой файл.", "И посмотри."], "Открой файл. И посмотри."),
            (["Он сказал: «Готово.»", "И ушёл."], "Он сказал: «Готово.» И ушёл."),
            (["Это сделал", "Роман вчера."], "Это сделал Роман вчера."),
            (["Проверь", "ИП и НА."], "Проверь ИП и НА."),
            (["Проверь", "НА."], "Проверь НА."),
            (["Проверь", "Docker."], "Проверь Docker."),
            (["", "И посмотри."], "И посмотри.")
        ]
        for (chunks, expected) in cases {
            XCTAssertEqual(GigaAMSeam.join(chunks), expected)
        }
        XCTAssertEqual(GigaAMSeam.join(["Мы летели на", "Ту-154 в Москву"]), "Мы летели на Ту-154 в Москву")
    }

    func testReleaseAtExactlyTwentySecondsUsesTheFullDecodePath() async throws {
        let capture = CaptureBuffer()
        capture.append(Array(repeating: 0.25, count: GigaAMChunker.windowSamples))
        let decoder = Decoder()
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        session.advance()
        session.stop()

        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: decoder)
        XCTAssertNil(result)
        XCTAssertTrue(decoder.windows.isEmpty)
        XCTAssertNil(decoder.tail)
    }

    func testCancelDiscardsTheResultOfAnUninterruptibleBackgroundDecode() async throws {
        let capture = captureWindow()
        let decoder = Decoder()
        let gate = DictationFakes.Gate()
        decoder.gate = gate
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        session.advance()
        await decoder.started.wait()
        session.cancel()
        gate.open()

        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: decoder)
        XCTAssertNil(result)
        XCTAssertNil(decoder.tail)
    }

    func testSampleRateChangeDiscardsBackgroundWork() async throws {
        let capture = captureWindow()
        let decoder = Decoder()
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        session.advance()
        await decoder.started.wait()
        capture.append([0.5], sourceRate: 48_000)
        session.stop()

        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: decoder)
        XCTAssertNil(result)
        XCTAssertNil(decoder.tail)
    }

    func testEngineReplacementDiscardsBackgroundWork() async throws {
        let capture = captureWindow()
        let decoder = Decoder()
        let replacement = Decoder()
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        session.advance()
        await decoder.started.wait()
        session.stop()

        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: replacement)
        XCTAssertNil(result)
        XCTAssertNil(decoder.tail)
        XCTAssertNil(replacement.tail)
    }

    func testEveryChunkAsksTheEngineCacheAndAReplacedEngineDiscardsThePrefix() async throws {
        let capture = CaptureBuffer()
        capture.append(Array(repeating: 0.25, count: 2 * GigaAMChunker.windowSamples + 300))
        let decoder = Decoder()
        let replacement = Decoder()
        var requests = 0
        let session = GigaAMRecordingSession(capture: capture) {
            requests += 1
            return requests == 1 ? decoder : replacement
        }
        for _ in 0..<1_000 where requests < 2 {
            session.advance()
            await Task.yield()
        }
        for _ in 0..<100 { await Task.yield() }
        session.stop()

        XCTAssertEqual(requests, 2)
        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: replacement)
        XCTAssertNil(result)
        XCTAssertEqual(decoder.windows.count, 1)
        XCTAssertTrue(replacement.windows.isEmpty)
        XCTAssertNil(replacement.tail)
    }

    func testBackgroundErrorUsesTheFullDecodePath() async throws {
        let capture = captureWindow()
        let decoder = Decoder()
        decoder.chunkError = SlovoError("chunk failed")
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        session.advance()
        await decoder.started.wait()
        session.stop()

        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: decoder)
        XCTAssertNil(result)
        XCTAssertNil(decoder.tail)
    }

    func testTailErrorUsesTheFullDecodePath() async throws {
        let capture = captureWindow()
        let decoder = Decoder()
        decoder.tailError = SlovoError("tail failed")
        let session = GigaAMRecordingSession(capture: capture) { decoder }
        session.advance()
        await decoder.started.wait()
        session.stop()

        let result = try await session.finish(audio: RecordedAudio(samples: capture.takeSamples()), decoder: decoder)
        XCTAssertNil(result)
        XCTAssertNotNil(decoder.tail)
    }
}
