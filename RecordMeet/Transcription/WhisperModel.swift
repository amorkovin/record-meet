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

    func transcribe(_ url: URL, language: TranscriptionLanguage) async throws -> [TranscriptSegment] {
        guard let modelFolder else {
            throw TranscriptionError.engineUnavailable("The Whisper model is not downloaded")
        }
        let pipeline = try await load(folder: modelFolder)
        let options = DecodingOptions(
            task: .transcribe,
            language: language == .auto ? nil : language.rawValue,
            detectLanguage: language == .auto,
            skipSpecialTokens: true,
            // Cut on pauses instead of fixed 30 s windows: faster and far fewer invented phrases
            // on the long silences a meeting track is full of.
            chunkingStrategy: .vad)
        let results = try await pipeline.transcribe(audioPath: url.path, decodeOptions: options)
        return results.flatMap(\.segments).map {
            TranscriptSegment(start: TimeInterval($0.start), text: $0.text)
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
