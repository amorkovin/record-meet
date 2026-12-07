import Foundation

/// Cloud speech-to-text services. Unlike the local engines, these send the audio to the
/// provider's servers and need the user's own API key.
enum CloudProvider: String, CaseIterable {
    case openai
    case google

    var title: String {
        switch self {
        case .openai: return "OpenAI"
        case .google: return "Google Gemini"
        }
    }

    /// Suggestions only: the model field is free text, so a model released later works too.
    var presetModels: [String] {
        switch self {
        case .openai: return ["gpt-transcribe", "gpt-4o-transcribe", "gpt-4o-mini-transcribe", "whisper-1"]
        case .google: return ["gemini-4-hydrogen", "gemini-3.8-flash", "gemini-3.6-flash"]
        }
    }

    var defaultModel: String { presetModels[0] }
    var modelDefaultsKey: String { "\(rawValue)Model" }
    var keychainAccount: String { "\(rawValue)-api-key" }

    var model: String {
        let saved = UserDefaults.standard.string(forKey: modelDefaultsKey)?.trimmingCharacters(in: .whitespaces) ?? ""
        return saved.isEmpty ? defaultModel : saved
    }

    /// Reading the key can make macOS ask for the keychain password (after an app update, for
    /// one), so it is read only when a request is about to be sent or the settings are opened.
    var apiKey: String? { Keychain.get(keychainAccount) }

    /// Whether a key was saved, without touching the keychain: safe to call while a menu is open,
    /// where a password dialog could not be typed into.
    var hasAPIKey: Bool { UserDefaults.standard.bool(forKey: "\(rawValue)HasKey") }

    func setAPIKey(_ value: String) {
        Keychain.set(value, for: keychainAccount)
        UserDefaults.standard.set(!value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, forKey: "\(rawValue)HasKey")
    }
}

/// What the service said about an API key.
enum KeyCheck {
    case valid
    case invalid(String)
    /// The service could not be asked or gave no clear answer (no network, a restricted key).
    case unknown(String)
}

extension CloudProvider {
    /// Asks the service whether it accepts the key, with a free request that lists its models.
    func verify(apiKey: String) async -> KeyCheck {
        var request: URLRequest
        switch self {
        case .openai:
            request = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        case .google:
            request = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=1")!)
            request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        }
        request.timeoutInterval = 15
        do {
            let (data, response) = try await URLSession(configuration: .ephemeral).data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let message = (json?["error"] as? [String: Any])?["message"] as? String
            switch (self, status) {
            case (_, 200): return .valid
            case (_, 401), (.google, 400), (.google, 403): return .invalid(message ?? "HTTP error \(status)")
            // OpenAI keys with restricted permissions may not list models and still transcribe.
            case (.openai, 403): return .unknown("the key has restricted permissions and can't list models")
            default: return .unknown(message ?? "HTTP error \(status)")
            }
        } catch {
            return .unknown(error.localizedDescription)
        }
    }
}

enum CloudTranscriber {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 120
        return URLSession(configuration: configuration)
    }()

    static func transcribe(_ url: URL, provider: CloudProvider, language: TranscriptionLanguage, control: TranscriptionControl
    ) async throws -> [TranscriptSegment] {
        guard let apiKey = provider.apiKey else {
            throw TranscriptionError.engineUnavailable("Couldn't read the API key for \(provider.title) from Keychain")
        }
        let model = provider.model
        let chunks = AudioChunker.chunks(try AudioChunker.load(url))
        Log.write("\(provider.title): \(chunks.count) fragment(s) of \(url.lastPathComponent), model \(model)")

        // A few requests at a time: fast enough for an hour-long meeting, gentle on rate limits.
        var texts = [String](repeating: "", count: chunks.count)
        try await withThrowingTaskGroup(of: (Int, String).self) { group in
            var next = 0
            var running = 0
            while next < chunks.count || running > 0 {
                // A pause lets the requests on their way finish and sends no new ones.
                if next < chunks.count { try await control.waitWhilePaused() }
                while running < 4, next < chunks.count {
                    let index = next
                    let audio = AudioChunker.wav(chunks[index].samples)
                    group.addTask {
                        (index, try await send(audio, provider: provider, model: model, apiKey: apiKey, language: language))
                    }
                    next += 1
                    running += 1
                }
                if let (index, text) = try await group.next() {
                    texts[index] = text
                    running -= 1
                }
            }
        }
        return zip(chunks, texts).map { TranscriptSegment(start: $0.start, text: $1) }
    }

    // MARK: - Requests

    private static func send(
        _ audio: Data, provider: CloudProvider, model: String, apiKey: String, language: TranscriptionLanguage
    ) async throws -> String {
        let request: URLRequest
        switch provider {
        case .openai: request = openAIRequest(audio, model: model, apiKey: apiKey, language: language)
        case .google: request = try googleRequest(audio, model: model, apiKey: apiKey, language: language)
        }

        var attempt = 0
        while true {
            attempt += 1
            do {
                let (data, response) = try await session.data(for: request)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                if status == 200 {
                    return provider == .openai ? try openAIText(data) : try googleText(data)
                }
                // Rate limits and server hiccups are worth another try; anything else is not.
                guard attempt < 4, status == 429 || status >= 500 else {
                    throw TranscriptionError.engineUnavailable("\(provider.title): \(errorMessage(data) ?? "HTTP error \(status)")")
                }
            } catch let error as URLError where attempt < 4 {
                Log.write("\(provider.title): \(error.localizedDescription), retrying")
            }
            try await Task.sleep(nanoseconds: UInt64(attempt) * 2_000_000_000)
        }
    }

    private static func errorMessage(_ data: Data) -> String? {
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (json?["error"] as? [String: Any])?["message"] as? String
    }

    // MARK: OpenAI

    private static func openAIRequest(_ audio: Data, model: String, apiKey: String, language: TranscriptionLanguage) -> URLRequest {
        let boundary = "recordmeet-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("model", model)
        if language != .auto {
            // The older models take one `language` hint; gpt-transcribe and later take a list.
            let legacy = model.hasPrefix("gpt-4o") || model.hasPrefix("whisper")
            field(legacy ? "language" : "languages[]", language.rawValue)
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: URL(string: "https://api.openai.com/v1/audio/transcriptions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return request
    }

    private static func openAIText(_ data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any], let text = json["text"] as? String else {
            throw TranscriptionError.engineUnavailable("OpenAI: unexpected response format")
        }
        return text
    }

    // MARK: Google Gemini

    private static let noSpeechMarker = "[no speech]"

    private static func googleRequest(_ audio: Data, model: String, apiKey: String, language: TranscriptionLanguage) throws -> URLRequest {
        let languageHint: String
        switch language {
        case .english: languageHint = " The speech is in English."
        case .russian: languageHint = " The speech is in Russian."
        case .auto: languageHint = ""
        }
        // Gemini is a general model, not a speech recognizer: without firm instructions it
        // summarizes, translates or describes the audio instead of transcribing it.
        let prompt = "Transcribe the speech in this audio recording verbatim, in the language it is spoken in.\(languageHint) "
            + "Output only the transcript with normal punctuation: no timestamps, no speaker labels, no comments. "
            + "If there is no intelligible speech, output exactly \(noSpeechMarker)"
        let body: [String: Any] = [
            "contents": [[
                "parts": [
                    ["text": prompt],
                    ["inline_data": ["mime_type": "audio/wav", "data": audio.base64EncodedString()]],
                ],
            ]],
        ]
        guard let encoded = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encoded):generateContent") else {
            throw TranscriptionError.engineUnavailable("Google Gemini: invalid model name “\(model)”")
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private static func googleText(_ data: Data) throws -> String {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let candidates = json["candidates"] as? [[String: Any]] else {
            throw TranscriptionError.engineUnavailable("Google Gemini: unexpected response format")
        }
        let parts = (candidates.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]] ?? []
        let text = parts.compactMap { $0["text"] as? String }.joined()
        return text.contains(noSpeechMarker) ? "" : text
    }
}
