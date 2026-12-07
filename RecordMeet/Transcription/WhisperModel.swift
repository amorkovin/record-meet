import Foundation
import WhisperKit

/// The optional Whisper engine: a Core ML model the user downloads on demand (it is far too big
/// to ship inside the app), then transcription fully on this Mac.
final class WhisperModel {
    static let shared = WhisperModel()

    /// Whisper large-v3-turbo, compressed: the best quality/size trade-off for meetings.
    static let variant = "openai_whisper-large-v3-v20240930_626MB"
    static let sizeDescription = "≈630 MB"

    private static let folderKey = "whisperModelFolder"
    private let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("RecordMeet/Whisper", isDirectory: true)
    private var pipeline: WhisperKit?

    /// Set only after a complete download, so an interrupted one does not count.
    private var modelFolder: String? {
        guard let path = UserDefaults.standard.string(forKey: Self.folderKey),
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    var isDownloaded: Bool { modelFolder != nil }

    /// Downloads the model, then loads it once: the first load compiles it for this Mac (slow)
    /// and fetches the tokenizer, so later transcriptions start fast and work offline.
    /// - Parameter progress: called with 0...1 while downloading, then `nil` while preparing.
    func download(progress: @escaping (Double?) -> Void) async throws {
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let folder = try await WhisperKit.download(variant: Self.variant, downloadBase: base) { state in
            progress(state.fractionCompleted)
        }
        progress(nil)
        _ = try await load(folder: folder.path)
        unload()
        UserDefaults.standard.set(folder.path, forKey: Self.folderKey)
    }

    func delete() {
        unload()
        UserDefaults.standard.removeObject(forKey: Self.folderKey)
        try? FileManager.default.removeItem(at: base)
    }

    /// How many pieces of a recording are decoded at once (WhisperKit's own default on a Mac).
    private static let fullSpeedWorkers = 16

    func transcribe(_ url: URL, language: TranscriptionLanguage, control: TranscriptionControl) async throws -> [TranscriptSegment] {
        guard let modelFolder else {
            throw TranscriptionError.engineUnavailable("The Whisper model is not downloaded")
        }
        let pipeline = try await load(folder: modelFolder)
        var options = DecodingOptions(
            task: .transcribe,
            language: language == .auto ? nil : language.rawValue,
            detectLanguage: language == .auto,
            skipSpecialTokens: true)

        // Cut on pauses instead of fixed 30 s windows: faster and far fewer invented phrases
        // on the long silences a meeting track is full of. WhisperKit can do the cutting itself,
        // but then the whole file is one call; batch by batch, the work can pause and slow down.
        let audio = try AudioProcessor.loadAudioAsFloatArray(fromPath: url.path)
        let chunker = VADAudioChunker(vad: pipeline.voiceActivityDetector)
        let chunks = try await chunker.chunkAll(
            audioArray: audio,
            maxChunkLength: pipeline.featureExtractor.windowSamples ?? Constants.defaultWindowSamples,
            decodeOptions: options)

        var results: [Result<[TranscriptionResult], Error>] = []
        while results.count < chunks.count {
            try await control.waitWhilePaused()
            let gentle = control.isGentle
            let workers = gentle ? 1 : Self.fullSpeedWorkers
            let batch = chunks[results.count..<min(results.count + workers, chunks.count)].map(\.audioSamples)
            options.concurrentWorkerCount = workers
            let started = Date()
            results += await Self.run(batch, on: pipeline, options: options, gentle: gentle)
            // During a meeting, leave the Neural Engine and the GPU free as long as they were busy.
            if gentle, results.count < chunks.count {
                try await Task.sleep(nanoseconds: UInt64(min(Date().timeIntervalSince(started), 5) * 1_000_000_000))
            }
        }
        // WhisperKit leaves out the pieces that failed; all of them failing is an error.
        let failures = results.compactMap { result -> Error? in
            if case .failure(let error) = result { return error }
            return nil
        }
        if let error = failures.first, failures.count == results.count { throw error }
        return chunker.updateSeekOffsetsForResults(chunkedResults: results, audioChunks: chunks)
            .flatMap(\.segments)
            .map { TranscriptSegment(start: TimeInterval($0.start), text: $0.text) }
    }

    private static func run(
        _ batch: [[Float]], on pipeline: WhisperKit, options: DecodingOptions, gentle: Bool
    ) async -> [Result<[TranscriptionResult], Error>] {
        guard gentle else {
            return await pipeline.transcribeWithResults(audioArrays: batch, decodeOptions: options)
        }
        // At background priority, which the caller's own priority must not raise: awaiting a
        // task directly would lend it the caller's priority, a continuation does not.
        return await withCheckedContinuation { continuation in
            Task.detached(priority: .background) {
                continuation.resume(returning: await pipeline.transcribeWithResults(audioArrays: batch, decodeOptions: options))
            }
        }
    }

    /// Frees the model's memory (1–2 GB) between transcriptions.
    func unload() {
        pipeline = nil
    }

    private func load(folder: String) async throws -> WhisperKit {
        if let pipeline { return pipeline }
        let loaded = try await WhisperKit(WhisperKitConfig(
            downloadBase: base, modelFolder: folder, tokenizerFolder: base,
            verbose: false, logLevel: .error, prewarm: false, load: true, download: false))
        pipeline = loaded
        return loaded
    }
}
