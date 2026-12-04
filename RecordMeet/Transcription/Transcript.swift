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
        case .apple: return "Встроенное распознавание Apple"
        case .whisper: return "Whisper (локальная модель)"
        case .openai: return "OpenAI (облако)"
        case .google: return "Google Gemini (облако)"
        }
    }

    var unavailableReason: String {
        switch self {
        case .apple: return "нужна macOS 26"
        case .whisper: return "модель не скачана"
        case .openai, .google: return "нужен ключ API"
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
        case .english: return "Английский"
        case .russian: return "Русский"
        case .auto: return "Определять автоматически"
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
    /// speaker label comes from the track ("Я" / "Участники") and needs no diarization.
    static func run(
        tracks: [(url: URL, speaker: String?)], engine: TranscriptionEngine, language: TranscriptionLanguage
    ) async throws -> [TranscriptSegment] {
        var all: [TranscriptSegment] = []
        for track in tracks {
            guard let file = try? AVAudioFile(forReading: track.url), file.length > 0 else { continue }
            var segments: [TranscriptSegment]
            switch engine {
            case .apple:
                guard #available(macOS 26.0, *) else {
                    throw TranscriptionError.engineUnavailable("Встроенное распознавание Apple требует macOS 26 или новее")
                }
                segments = try await AppleTranscriber.transcribe(track.url, language: language.fixed)
            case .whisper:
                segments = try await WhisperModel.shared.transcribe(track.url, language: language)
            case .openai, .google:
                segments = try await CloudTranscriber.transcribe(track.url, provider: engine.cloudProvider!, language: language)
            }
            for index in segments.indices { segments[index].speaker = track.speaker }
            all += segments
        }
        WhisperModel.shared.unload()
        return all.sorted { $0.start < $1.start }
    }
}

enum Transcript {
    /// One paragraph per speaker turn: `[12:34] Участники: text`.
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
        guard !paragraphs.isEmpty else { return "(речь не распознана)\n" }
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
