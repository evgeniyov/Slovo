import Foundation
import os

/// Sber GigaAM v3 with punctuation, run through sherpa-onnx.
///
/// Both variants are the end-to-end models: they write punctuation and spell
/// English terms in Latin script.
public final class GigaAMEngine: TranscriptionEngine {
    public enum Variant: String, Sendable {
        case transducer
        case ctc
        case transducerV4
    }

    /// ONNX Runtime threads per decode. On an M4 (4 performance cores) 4 was fastest
    /// for both variants: 6 spills onto efficiency cores and is about 10% slower,
    /// 2 is about 20% slower and 1 about twice as slow.
    static let threads = 4

    public let id: String
    private let variant: Variant
    private let modelsDirectory: URL
    /// Decoding holds a thread for seconds, so it runs here instead of on the Swift
    /// concurrency pool. Being serial, the queue is also what keeps concurrent calls
    /// from using the recognizer at the same time.
    private let queue = DispatchQueue(label: "SlovoCore.GigaAMEngine", qos: .utility)
    /// Accessed only on `queue`.
    private var recognizer: GigaAMRecognizer?

    public init(id: String, variant: Variant,
                modelsDirectory: URL = ModelStore.root.appendingPathComponent("gigaam-v3", isDirectory: true)) {
        self.id = id
        self.variant = variant
        self.modelsDirectory = modelsDirectory
    }

    public func prepare() async throws {
        try await onQueue { _ in _ = try self.loadedRecognizer() }
    }

    public func transcribe(fileURL: URL) async throws -> String {
        try await onQueue { checkCancellation in
            let recognizer = try self.loadedRecognizer()
            try checkCancellation()
            let samples = try AudioLoader.samples(from: fileURL)
            return try Self.decode(samples, recognizer: recognizer, checkCancellation: checkCancellation)
        }
    }

    /// Lookahead is copied from capture on the utility queue. Cut and inference then
    /// run without holding the capture lock.
    func decodeFinalizedChunk(from capture: CaptureBuffer, window: Range<Int>) async throws -> GigaAMChunk? {
        try await onQueue(qos: .utility) { checkCancellation in
            guard let raw = capture.finalizedWindow(window) else { return nil }
            let samples = try Self.dictationSamples(raw)
            let cut = GigaAMChunker.cut(in: samples, window: samples.indices)
            let recognizer = try self.loadedRecognizer()
            try checkCancellation()
            let text = try recognizer.recognize(samples[..<cut])
            return GigaAMChunk(end: window.lowerBound + cut, text: text)
        }
    }

    func decodeFinalizedSeam(from capture: CaptureBuffer, window: Range<Int>) async throws -> String? {
        try await onQueue(qos: .utility) { checkCancellation in
            guard let raw = capture.finalizedWindow(window) else { return nil }
            let samples = try Self.dictationSamples(raw)
            let recognizer = try self.loadedRecognizer()
            try checkCancellation()
            return try recognizer.recognize(samples[...])
        }
    }

    func decodeTail(of raw: [Float], from cut: Int, after prefix: [String], seams: [String]) async throws -> String {
        try await onQueue { checkCancellation in
            // The last seam may still need the audio just before the cut.
            let first = GigaAMSeam.window(at: cut).lowerBound
            let samples = try Self.dictationSamples(Array(raw[first...]))
            let recognizer = try self.loadedRecognizer()
            return try Self.decode(samples, from: cut - first, after: prefix, seams: seams,
                                   recognizer: recognizer, checkCancellation: checkCancellation)
        }
    }

    /// Use the same PCM16 quantization as the file consumed by the offline path.
    private static func dictationSamples(_ raw: [Float]) throws -> [Float] {
        let audio = RecordedAudio(samples: raw, sampleRate: AudioLoader.sampleRate)
        guard let pcm = WAVFile.decode(WAVFile.encode(audio)) else {
            throw TranscriptionError("Could not normalize dictation audio")
        }
        return pcm.samples
    }

    /// Decodes from `start` on, continuing the chunk and seam texts already decoded before it.
    private static func decode(_ samples: [Float], from start: Int = 0, after prefix: [String] = [], seams: [String] = [],
                               recognizer: GigaAMRecognizer, checkCancellation: () throws -> Void) throws -> String {
        var texts = prefix
        var seams = seams
        for range in GigaAMChunker.ranges(for: start == 0 ? samples : Array(samples[start...])) {
            let cut = start + range.lowerBound
            if seams.count < texts.count {
                try checkCancellation()
                seams.append(try recognizer.recognize(samples[GigaAMSeam.window(at: cut).clamped(to: samples.indices)]))
            }
            try checkCancellation()
            texts.append(try recognizer.recognize(samples[cut..<(start + range.upperBound)]))
        }
        return GigaAMSeam.join(texts, heard: seams)
    }

    private func onQueue<T>(qos: DispatchQoS = .userInitiated,
                            _ work: @escaping (() throws -> Void) throws -> T) async throws -> T {
        try Task.checkCancellation()
        let cancelled = OSAllocatedUnfairLock(initialState: false)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async(qos: qos, flags: .enforceQoS) {
                    continuation.resume(with: Result {
                        let checkCancellation = {
                            if cancelled.withLock({ $0 }) { throw CancellationError() }
                        }
                        try checkCancellation()
                        let result = try work(checkCancellation)
                        try checkCancellation()
                        return result
                    })
                }
            }
        } onCancel: {
            cancelled.withLock { $0 = true }
        }
    }

    /// Creates the recognizer on first use. Call only on `queue`.
    private func loadedRecognizer() throws -> GigaAMRecognizer {
        if let recognizer {
            return recognizer
        }

        let folder = modelsDirectory.appendingPathComponent(variant.folderName, isDirectory: true)
        // ONNX Runtime and sherpa-onnx abort the whole process on a truncated or damaged
        // file instead of returning an error, so every file must match the release size.
        var missing: [String] = []
        var damaged: [String] = []
        for file in variant.files {
            let path = folder.appendingPathComponent(file.name).resolvingSymlinksInPath().path
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
                  attributes[.type] as? FileAttributeType == .typeRegular else {
                missing.append(file.name)
                continue
            }
            if attributes[.size] as? Int != file.size {
                damaged.append(file.name)
            }
        }
        var problems: [String] = []
        if !missing.isEmpty {
            problems.append(CoreStrings.format("engines.gigaam.missingFiles", table: .engines,
                                               variant.rawValue, missing.joined(separator: ", ")))
        }
        if !damaged.isEmpty {
            problems.append(CoreStrings.format("engines.gigaam.damagedFiles", table: .engines,
                                               variant.rawValue, damaged.joined(separator: ", ")))
        }
        guard problems.isEmpty else {
            let expected = CoreStrings.format("engines.gigaam.expectedFolder", table: .engines, folder.path)
            throw TranscriptionError((problems + [expected]).joined(separator: " "))
        }

        let file = { (name: String) in folder.appendingPathComponent(name) }
        let model: GigaAMRecognizer.Model
        switch variant {
        case .transducer, .transducerV4:
            model = .transducer(encoder: file("encoder.int8.onnx"), decoder: file("decoder.onnx"),
                                joiner: file("joiner.onnx"))
        case .ctc:
            model = .ctc(model: file("model.int8.onnx"))
        }
        let created = try GigaAMRecognizer(model: model, tokens: file("tokens.txt"), threads: Self.threads)
        recognizer = created
        return created
    }
}

struct GigaAMChunk {
    let end: Int
    let text: String
}

protocol GigaAMChunkDecoding: AnyObject {
    func decodeFinalizedChunk(from capture: CaptureBuffer, window: Range<Int>) async throws -> GigaAMChunk?
    func decodeFinalizedSeam(from capture: CaptureBuffer, window: Range<Int>) async throws -> String?
    /// `seams` holds the window text for every cut in `prefix`, except possibly the last.
    func decodeTail(of raw: [Float], from cut: Int, after prefix: [String], seams: [String]) async throws -> String
}

extension GigaAMEngine: GigaAMChunkDecoding {}

/// One confirmed recording's decoded prefix. Only one job may be pending, and
/// no new jobs are started after the recorder stops.
@MainActor
final class GigaAMRecordingSession {
    private let capture: CaptureBuffer
    private let makeDecoder: () async throws -> (any GigaAMChunkDecoding)?
    private var decoder: (any GigaAMChunkDecoding)?
    private var task: Task<Void, Never>?
    private var cut = 0
    private var texts: [String] = []
    private var seams: [String] = []
    private var isCapturing = true

    init(capture: CaptureBuffer, makeDecoder: @escaping () async throws -> (any GigaAMChunkDecoding)?) {
        self.capture = capture
        self.makeDecoder = makeDecoder
    }

    deinit { task?.cancel() }

    func advance() {
        guard isCapturing else { return }
        guard capture.allowsIncrementalDecode else {
            cancel()
            return
        }
        guard task == nil else { return }
        // The seam at the last cut comes before the next chunk, so releasing the key rarely
        // has to wait for it.
        let isSeam = seams.count < texts.count
        let window = isSeam ? GigaAMSeam.window(at: cut) : cut..<(cut + GigaAMChunker.windowSamples)
        guard capture.hasFinalizedWindow(window) else { return }
        task = Task(priority: .utility) { [weak self, capture, decoder, makeDecoder] in
            defer { self?.task = nil }
            do {
                // Asking the engine cache for every chunk keeps a long dictation from
                // reaching the idle unload, and shows when the cache replaced the engine.
                let activeDecoder = try await makeDecoder()
                try Task.checkCancellation()
                guard let activeDecoder, decoder == nil || decoder === activeDecoder else {
                    self?.cancel()
                    return
                }
                if isSeam {
                    guard let text = try await activeDecoder.decodeFinalizedSeam(from: capture, window: window),
                          !Task.isCancelled, let self else { return }
                    self.seams.append(text)
                    return
                }
                guard let chunk = try await activeDecoder.decodeFinalizedChunk(from: capture, window: window),
                      !Task.isCancelled, let self else { return }
                self.cut = chunk.end
                self.texts.append(chunk.text)
                self.decoder = activeDecoder
            } catch {
                self?.cancel()
            }
        }
    }

    func stop() {
        isCapturing = false
    }

    func cancel() {
        stop()
        task?.cancel()
        task = nil
        decoder = nil
        cut = 0
        texts = []
        seams = []
    }

    /// Nil selects the ordinary file transcription, including for short clips.
    func finish(audio: RecordedAudio, decoder releaseDecoder: any GigaAMChunkDecoding) async throws -> String? {
        guard capture.allowsIncrementalDecode, audio.sampleRate == AudioLoader.sampleRate,
              decoder == nil || decoder === releaseDecoder else {
            cancel()
            return nil
        }
        let pending = task
        await withTaskCancellationHandler {
            await pending?.value
        } onCancel: {
            pending?.cancel()
        }
        try Task.checkCancellation()
        guard decoder === releaseDecoder, capture.allowsIncrementalDecode, cut > 0, cut < audio.samples.count else {
            return nil
        }
        do {
            return try await releaseDecoder.decodeTail(of: audio.samples, from: cut, after: texts, seams: seams)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            try Task.checkCancellation()
            return nil
        }
    }
}

// Internal rather than private: EngineID, ModelManager, ModelDownloader and EngineManager
// read the single variant table instead of repeating per-variant switches.
extension GigaAMEngine.Variant {
    var parentFolder: String {
        switch self {
        case .transducer, .ctc: return "gigaam-v3"
        case .transducerV4: return "gigaam-v4"
        }
    }

    var folderName: String {
        switch self {
        case .transducer: return "sherpa-onnx-nemo-transducer-punct-giga-am-v3-russian-2025-12-16"
        case .ctc: return "sherpa-onnx-nemo-ctc-punct-giga-am-v3-russian-2025-12-16"
        case .transducerV4: return "sherpa-onnx-nemo-transducer-punct-giga-am-v4-ru-en-2026-11-28"
        }
    }

    var modelFolder: String {
        "\(parentFolder)/\(folderName)"
    }

    /// Exact sum of the release files in bytes.
    var totalBytes: Int64 {
        files.reduce(into: Int64(0)) { $0 += Int64($1.size) }
    }

    /// Every file the recognizer reads, with its size in bytes in the release `folderName` names.
    var files: [(name: String, size: Int)] {
        switch self {
        case .transducer:
            return [("encoder.int8.onnx", 224_570_820), ("decoder.onnx", 4_600_132),
                    ("joiner.onnx", 2_712_896), ("tokens.txt", 13_354)]
        case .ctc:
            return [("model.int8.onnx", 224_893_661), ("tokens.txt", 2_007)]
        case .transducerV4:
            return [("encoder.int8.onnx", 240_077_125), ("decoder.onnx", 4_600_143),
                    ("joiner.onnx", 2_712_927), ("tokens.txt", 9_982)]
        }
    }
}
