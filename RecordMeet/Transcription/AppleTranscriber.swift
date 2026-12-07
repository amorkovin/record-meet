import AVFoundation
import Speech

/// On-device transcription with the speech models built into macOS 26+.
///
/// `SpeechTranscriber` is the model meant for long conversations but covers fewer languages
/// (no Russian as of macOS 27); `DictationTranscriber` is the system dictation model and is the
/// fallback for the languages the first one lacks.
@available(macOS 26.0, *)
enum AppleTranscriber {
    static func transcribe(_ url: URL, language: TranscriptionLanguage) async throws -> [TranscriptSegment] {
        let file = try AVAudioFile(forReading: url)

        if let locale = await SpeechTranscriber.supportedLocale(equivalentTo: language.locale) {
            let module = SpeechTranscriber(
                locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
            return try await analyze(file, module: module) {
                var segments: [TranscriptSegment] = []
                for try await result in module.results {
                    segments += split(result.text, start: result.range.start.seconds)
                }
                return segments
            }
        }

        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: language.locale) else {
            throw TranscriptionError.engineUnavailable("Apple speech recognition doesn't support this language: \(language.title)")
        }
        let module = DictationTranscriber(
            locale: locale, contentHints: [], transcriptionOptions: [.punctuation],
            reportingOptions: [.frequentFinalization], attributeOptions: [.audioTimeRange])
        return try await analyze(file, module: module) {
            var segments: [TranscriptSegment] = []
            for try await result in module.results {
                segments += split(result.text, start: result.range.start.seconds)
            }
            return segments
        }
    }

    /// A result can cover minutes of speech. Cut it into sentences, each with its own start time
    /// (from the per-word time ranges), so the two tracks interleave properly in the transcript.
    private static func split(_ text: AttributedString, start: TimeInterval) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        var current = ""
        var currentStart: TimeInterval?
        var lastEnd = start
        func flush() {
            if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                segments.append(TranscriptSegment(start: currentStart ?? lastEnd, text: current))
            }
            current = ""
            currentStart = nil
        }
        for run in text.runs {
            let range = run.audioTimeRange
            if let range, !current.isEmpty, range.start.seconds - lastEnd > 2 { flush() }
            if currentStart == nil, let range { currentStart = range.start.seconds }
            current += String(text[run.range].characters)
            if let range { lastEnd = range.end.seconds }
            let trimmed = current.trimmingCharacters(in: .whitespaces)
            if let last = trimmed.last, ".?!…".contains(last) || trimmed.count > 300 { flush() }
        }
        flush()
        return segments
    }

    private static func analyze(
        _ file: AVAudioFile, module: any SpeechModule, collect: @escaping @Sendable () async throws -> [TranscriptSegment]
    ) async throws -> [TranscriptSegment] {
        // The system downloads the language model on first use.
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
            Log.write("Apple speech: installing the language model")
            try await request.downloadAndInstall()
        }
        let analyzer = SpeechAnalyzer(modules: [module])
        async let segments = collect()
        try await withTaskCancellationHandler {
            if let end = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: end)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } onCancel: {
            Task { await analyzer.cancelAndFinishNow() }
        }
        let result = try await segments
        // A cancelled analysis ends early without an error: its text is not the whole track.
        try Task.checkCancellation()
        return result
    }
}
