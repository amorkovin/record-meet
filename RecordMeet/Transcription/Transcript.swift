import AVFoundation

struct TranscriptSegment {
    var start: TimeInterval
    var text: String
    var speaker: String?
}

enum TranscriptionEngine: String, CaseIterable {
    case apple    // built into macOS 26+, on this Mac
    case whisper  // WhisperKit, on this Mac, needs a downloaded model
    case openai   // cloud, needs an API key
    case google   // cloud, needs an API key

    var title: String {
        switch self {
        case .apple: return "Apple built-in speech recognition"
        case .whisper: return "Whisper (local model)"
        case .openai: return "OpenAI (cloud)"
        case .google: return "Google Gemini (cloud)"
        }
    }

    var unavailableReason: String {
        switch self {
        case .apple: return "requires macOS 26"
        case .whisper: return "the model is not downloaded"
        case .openai, .google: return "an API key is required"
        }
    }

    var cloudProvider: CloudProvider? {
        switch self {
        case .openai: return .openai
        case .google: return .google
        case .apple, .whisper: return nil
        }
    }
}

enum TranscriptionLanguage: String, CaseIterable {
    case english = "en"
    case russian = "ru"
    case auto

    var title: String {
        switch self {
        case .english: return "English"
        case .russian: return "Russian"
        case .auto: return "Detect automatically"
        }
    }

    /// The Apple engine needs one fixed language: "auto" falls back to the system language.
    var fixed: TranscriptionLanguage {
        guard self == .auto else { return self }
        return Locale.preferredLanguages.first?.hasPrefix("ru") == true ? .russian : .english
    }

    var locale: Locale {
        Locale(identifier: fixed == .russian ? "ru-RU" : "en-US")
    }
}

enum TranscriptionError: LocalizedError {
    case engineUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .engineUnavailable(let reason): return reason
        }
    }
}

enum Transcriber {
    static var isAppleEngineAvailable: Bool {
        if #available(macOS 26.0, *) { return true }
        return false
    }

    static func isUsable(_ engine: TranscriptionEngine) -> Bool {
        switch engine {
        case .apple: return isAppleEngineAvailable
        case .whisper: return WhisperModel.shared.isDownloaded
        case .openai, .google: return engine.cloudProvider?.hasAPIKey == true
        }
    }

    /// Transcribes each track on its own and merges the results on the shared timeline, so the
    /// speaker label comes from the track ("Me" / "Participants") and needs no diarization.
    static func run(
        tracks: [(url: URL, speaker: String?)], engine: TranscriptionEngine, language: TranscriptionLanguage,
        control: TranscriptionControl
    ) async throws -> [TranscriptSegment] {
        var all: [TranscriptSegment] = []
        // Also when the transcription fails or is cancelled: the model takes 1–2 GB.
        defer { WhisperModel.shared.unload() }
        for track in tracks {
            try await control.waitWhilePaused()
            guard let file = try? AVAudioFile(forReading: track.url), file.length > 0 else { continue }
            var segments: [TranscriptSegment]
            switch engine {
            case .apple:
                guard #available(macOS 26.0, *) else {
                    throw TranscriptionError.engineUnavailable("Apple's built-in speech recognition requires macOS 26 or later")
                }
                // The system engine cannot wait halfway through a track: a pause starts the track over.
                let fixed = language.fixed
                segments = try await control.restartingOnPause {
                    try await AppleTranscriber.transcribe(track.url, language: fixed)
                }
            case .whisper:
                segments = try await WhisperModel.shared.transcribe(track.url, language: language, control: control)
            case .openai, .google:
                segments = try await CloudTranscriber.transcribe(
                    track.url, provider: engine.cloudProvider!, language: language, control: control)
            }
            for index in segments.indices { segments[index].speaker = track.speaker }
            all += segments
        }
        return all.sorted { $0.start < $1.start }
    }
}

enum Transcript {
    /// One paragraph per speaker turn: `[12:34] Participants: text`.
    static func render(_ segments: [TranscriptSegment]) -> String {
        var paragraphs: [TranscriptSegment] = []
        var previousStart = 0.0
        for segment in segments {
            let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            // A new paragraph on a speaker change, after a long stretch, or after a pause.
            if let last = paragraphs.last, last.speaker == segment.speaker, last.text.count < 400,
               segment.start - last.start < 60, segment.start - previousStart < 12 {
                paragraphs[paragraphs.count - 1].text += " " + text
            } else {
                paragraphs.append(TranscriptSegment(start: segment.start, text: text, speaker: segment.speaker))
            }
            previousStart = segment.start
        }
        guard !paragraphs.isEmpty else { return "(no speech recognized)\n" }
        return paragraphs.map { paragraph in
            let seconds = Int(paragraph.start)
            let time = seconds >= 3600
                ? String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
                : String(format: "%02d:%02d", seconds / 60, seconds % 60)
            let speaker = paragraph.speaker.map { " \($0):" } ?? ""
            return "[\(time)]\(speaker) \(paragraph.text)"
        }.joined(separator: "\n\n") + "\n"
    }
}
