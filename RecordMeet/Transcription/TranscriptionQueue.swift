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
    enum Outcome {
        case saved(URL)
        case failed(Error)
        /// The user took it off the queue: no transcript, and nothing to report.
        case cancelled
    }

    struct Job {
        let id = UUID()
        var tracks: [(url: URL, speaker: String?)]
        var output: URL
        var engine: TranscriptionEngine
        var language: TranscriptionLanguage
        /// Called on the main thread when the job is over.
        var completion: (Outcome) -> Void

        /// The recording's name, as the menu shows it.
        var title: String { output.deletingPathExtension().lastPathComponent }
    }

    let control = TranscriptionControl()
    /// Called on the main thread whenever something the menu shows has changed.
    var onChange: () -> Void = {}

    private(set) var waiting: [Job] = []
    private var running: (job: Job, task: Task<Void, Never>)?
    /// A cancelled job is forgotten at once, but its engine may need a moment to stop; the next
    /// job waits for that, because the engines do not run side by side.
    private var isStopping = false

    /// The job being transcribed, unless it has been cancelled.
    var current: Job? { isStopping ? nil : running?.job }

    var isBusy: Bool { current != nil || !waiting.isEmpty }
    var isPaused: Bool { control.isPaused }

    /// Whether the job that is running slows down for a meeting; only the local Whisper model can.
    var isSlowedDown: Bool { control.isGentle && current?.engine == .whisper }

    func add(_ job: Job) {
        waiting.append(job)
        if running != nil {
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

    /// Takes a job off the queue, whether it is waiting or being transcribed.
    func cancel(_ id: UUID) {
        if let index = waiting.firstIndex(where: { $0.id == id }) {
            let job = waiting.remove(at: index)
            Log.write("Transcription cancelled: \(job.output.lastPathComponent)")
            startNext()
            job.completion(.cancelled)
        } else if let running, running.job.id == id, !isStopping {
            Log.write("Transcription cancelled: \(running.job.output.lastPathComponent)")
            isStopping = true
            running.task.cancel()
            startNext()
            running.job.completion(.cancelled)
        }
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
        guard running == nil, !control.isPaused, !waiting.isEmpty else {
            onChange()
            return
        }
        let job = waiting.removeFirst()
        let started = Date()
        Log.write("Transcription started: \(job.output.lastPathComponent) (engine: \(job.engine.rawValue), "
            + "language: \(job.language.rawValue)\(control.isGentle ? ", slowed down for the meeting" : ""))")
        let control = self.control
        // Background work: below what the user is doing, whatever the engine.
        let task = Task(priority: .utility) {
            var outcome: Outcome
            do {
                let segments = try await Transcriber.run(
                    tracks: job.tracks, engine: job.engine, language: job.language, control: control)
                // Cancelled at the very end: the user no longer wants the file.
                try Task.checkCancellation()
                try Transcript.render(segments).write(to: job.output, atomically: true, encoding: .utf8)
                Log.write(String(format: "Transcript saved in %.1f s (%d segments): %@",
                                 Date().timeIntervalSince(started), segments.count, job.output.path))
                outcome = .saved(job.output)
            } catch {
                if !Task.isCancelled { Log.write("Transcription failed: \(error)") }
                outcome = .failed(error)
            }
            let result = outcome
            await MainActor.run {
                let wasCancelled = self.isStopping
                self.running = nil
                self.isStopping = false
                // The next one first: the completion may put up an alert.
                self.startNext()
                // A cancelled job has reported already.
                if !wasCancelled { job.completion(result) }
            }
        }
        running = (job, task)
        onChange()
    }
}
