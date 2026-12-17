import AVFoundation

/// One recording: a participants track and (optionally) a microphone track, mixed on stop.
final class RecordingSession {
    static let folderKey = "recordingsFolder"

    /// Where recordings go: the folder chosen in the settings, else "Record Meet" in Music.
    static var folder: URL {
        if let path = UserDefaults.standard.string(forKey: folderKey), !path.isEmpty {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.urls(for: .musicDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Record Meet", isDirectory: true)
    }

    private let clock = RecordingClock()
    /// Set when the microphone could not be started; the session then records participants only.
    private(set) var microphoneError: Error?

    private let base: URL
    private let systemTrack: URL
    private let micTrack: URL
    private let system: SystemAudioRecorder
    private var mic: MicRecorder?

    /// `name` goes into the file names: "Teams", "Zoom", "Slack", "Google Meet", or "Meeting" when unknown.
    init(source: SystemAudioRecorder.Source, name: String, useMicrophone: Bool) throws {
        try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        base = Self.folder.appendingPathComponent(formatter.string(from: Date()) + " " + name)
        systemTrack = URL(fileURLWithPath: base.path + " - participants.caf")
        micTrack = URL(fileURLWithPath: base.path + " - microphone.caf")

        system = SystemAudioRecorder(source: source, writer: try TrackWriter(url: systemTrack, clock: clock))
        try system.start()

        guard useMicrophone else { return }
        do {
            let recorder = MicRecorder(writer: try TrackWriter(url: micTrack, clock: clock))
            try recorder.start()
            mic = recorder
        } catch {
            microphoneError = error
            Log.write("Microphone unavailable: \(error.localizedDescription)")
        }
    }

    var hasMicrophone: Bool { mic != nil }

    /// While paused nothing is written to either track, and the pause leaves no gap in the recording.
    var isPaused: Bool {
        get { clock.isPaused }
        set { clock.isPaused = newValue }
    }

    /// Recorded time in seconds, pauses excluded.
    var elapsed: Int { Int(clock.elapsed) }

    func refreshRecordedApps() { system.refreshProcesses() }

    var isMicrophoneMuted: Bool {
        get { mic?.isMuted ?? true }
        set { mic?.isMuted = newValue }
    }

    /// The raw tracks with the speaker each one carries.
    var tracks: [(url: URL, speaker: String?)] {
        [(systemTrack, "Participants"), (micTrack, "Me")]
    }

    /// Where the transcript of this recording goes.
    var transcriptURL: URL { base.appendingPathExtension("txt") }

    /// Stops capturing and mixes the tracks in the background; `completion` runs on the main queue.
    /// The raw tracks stay on disk until `removeTracks()`.
    func stop(completion: @escaping (Result<URL, Error>) -> Void) {
        system.stop()
        mic?.stop()
        let urls = tracks.map(\.url)
        let base = self.base
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Exporter.mix(tracks: urls, base: base) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    func removeTracks() {
        tracks.forEach { try? FileManager.default.removeItem(at: $0.url) }
    }
}
