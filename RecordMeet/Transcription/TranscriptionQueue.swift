import Foundation

/// What the engines are told while they work: wait, or go easy on the Mac. Read from the
/// engines' own tasks, set from the main thread.
final class TranscriptionControl: @unchecked Sendable {
    private let lock = NSLock()
    private var paused = false
    private var gentle = false

    var isPaused: Bool {
        get { lock.withLock { paused } }
        set { lock.withLock { paused = newValue } }
    }

    /// True while a meeting is on: the meeting app needs the Neural Engine and the GPU for the
    /// camera, so the local engine works on one piece at a time and rests between pieces.
    var isGentle: Bool {
        get { lock.withLock { gentle } }
        set { lock.withLock { gentle = newValue } }
    }

    /// Returns once the transcription may go on. The engines call it between pieces of work.
    func waitWhilePaused() async throws {
        while isPaused {
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        try Task.checkCancellation()
    }

    /// For work that cannot stop halfway: a pause cancels it, and it starts over on resume.
    func restartingOnPause<T: Sendable>(_ work: @escaping @Sendable () async throws -> T) async throws -> T {
        while true {
            try await waitWhilePaused()
            let task = Task { try await work() }
            let watcher = Task {
                while !Task.isCancelled {
                    if self.isPaused { task.cancel() }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                }
            }
            defer { watcher.cancel() }
            do {
                return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
            } catch {
                guard isPaused, !Task.isCancelled else { throw error }
            }
        }
    }
}

/// Recordings waiting to be transcribed, one at a time, in the order they were added.
/// Used from the main thread.
final class TranscriptionQueue {
    struct Job {
        var tracks: [(url: URL, speaker: String?)]
        var output: URL
        var engine: TranscriptionEngine
        var language: TranscriptionLanguage
        /// Called on the main thread with the transcript's file, or the reason there is none.
        var completion: (Result<URL, Error>) -> Void
    }

    let control = TranscriptionControl()
    /// Called on the main thread whenever something the menu shows has changed.
    var onChange: () -> Void = {}

    private var waiting: [Job] = []
    private(set) var current: Job?

    var isBusy: Bool { current != nil || !waiting.isEmpty }
    var waitingCount: Int { waiting.count }
    var isPaused: Bool { control.isPaused }

    /// Whether the job that is running slows down for a meeting; only the local Whisper model can.
    var isSlowedDown: Bool { control.isGentle && current?.engine == .whisper }

    func add(_ job: Job) {
        waiting.append(job)
        if current != nil {
            Log.write("Transcription queued: \(job.output.lastPathComponent) (\(waiting.count) waiting)")
        }
        startNext()
    }

    /// A paused job stops after the piece it is working on and keeps what it has done.
    func setPaused(_ paused: Bool) {
        guard paused != control.isPaused, isBusy else { return }
        control.isPaused = paused
        Log.write(paused ? "Transcription paused" : "Transcription resumed")
        startNext()
    }

    func setGentle(_ gentle: Bool) {
        guard gentle != control.isGentle else { return }
        control.isGentle = gentle
        if isBusy { Log.write("Transcription: \(gentle ? "slowing down for the meeting" : "back to full speed")") }
        onChange()
    }

    private func startNext() {
        // Nothing left to pause: the next recording starts right away.
        if !isBusy { control.isPaused = false }
        guard current == nil, !control.isPaused, !waiting.isEmpty else {
            onChange()
            return
        }
        let job = waiting.removeFirst()
        current = job
        onChange()
        let started = Date()
        Log.write("Transcription started: \(job.output.lastPathComponent) (engine: \(job.engine.rawValue), "
            + "language: \(job.language.rawValue)\(control.isGentle ? ", slowed down for the meeting" : ""))")
        let control = self.control
        // Background work: below what the user is doing, whatever the engine.
        Task(priority: .utility) {
            let result: Result<URL, Error>
            do {
                let segments = try await Transcriber.run(
                    tracks: job.tracks, engine: job.engine, language: job.language, control: control)
                try Transcript.render(segments).write(to: job.output, atomically: true, encoding: .utf8)
                Log.write(String(format: "Transcript saved in %.1f s (%d segments): %@",
                                 Date().timeIntervalSince(started), segments.count, job.output.path))
                result = .success(job.output)
            } catch {
                Log.write("Transcription failed: \(error)")
                result = .failure(error)
            }
            await MainActor.run {
                self.current = nil
                // The next one first: the completion may put up an alert.
                self.startNext()
                job.completion(result)
            }
        }
    }
}
