import AVFoundation

/// Records the default microphone. While muted, buffers are dropped; the writer fills the gap
/// with silence when recording resumes.
final class MicRecorder {
    private let engine = AVAudioEngine()
    private let writer: TrackWriter
    private var configurationObserver: NSObjectProtocol?
    private let lock = NSLock()
    private var muted = false

    var isMuted: Bool {
        get { lock.lock(); defer { lock.unlock() }; return muted }
        set { lock.lock(); muted = newValue; lock.unlock() }
    }

    init(writer: TrackWriter) {
        self.writer = writer
    }

    func start() throws {
        try installTapAndStart()
        // Fired when the input device changes (AirPods connected, headset unplugged, ...).
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            do {
                try self.installTapAndStart()
                Log.write("Microphone: restarted after a device change")
            } catch {
                Log.write("Microphone: restart failed: \(error.localizedDescription)")
            }
        }
    }

    func stop() {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
        configurationObserver = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        writer.close()
    }

    private func installTapAndStart() throws {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "RecordMeet", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "No microphone found",
            ])
        }
        Log.write("Microphone: format \(format)")
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { [weak self] buffer, time in
            guard let self, !self.isMuted else { return }
            let hostTime = time.isHostTimeValid ? time.hostTime : mach_absolute_time()
            self.writer.append(buffer, hostTime: hostTime)
        }
        engine.prepare()
        try engine.start()
    }
}
