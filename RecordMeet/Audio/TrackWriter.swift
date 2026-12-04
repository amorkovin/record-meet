import AVFoundation

/// The timeline all tracks of a recording share. Pausing stops it: audio captured during a
/// pause is dropped and leaves no gap, so the tracks stay aligned with each other.
final class RecordingClock {
    private let start = mach_absolute_time()
    private var pausedTotal: UInt64 = 0
    private var pausedAt: UInt64?
    private var resumedAt: UInt64 = 0
    private let lock = NSLock()

    var isPaused: Bool {
        get { lock.withLock { pausedAt != nil } }
        set {
            let now = mach_absolute_time()
            lock.withLock {
                if newValue, pausedAt == nil {
                    pausedAt = now
                } else if !newValue, let since = pausedAt {
                    pausedTotal += now - since
                    resumedAt = now
                    pausedAt = nil
                }
            }
        }
    }

    /// Position on the recording's timeline of audio captured at `hostTime`; nil if it falls into a pause.
    func seconds(at hostTime: UInt64) -> Double? {
        lock.withLock {
            if let pausedAt, hostTime >= pausedAt { return nil }
            // Captured before the last resume but delivered after it: still part of that pause.
            if pausedAt == nil, hostTime < resumedAt { return nil }
            let active = hostTime > start + pausedTotal ? hostTime - start - pausedTotal : 0
            return AVAudioTime.seconds(forHostTime: active)
        }
    }

    /// Recorded time so far, pauses excluded.
    var elapsed: Double {
        let now = mach_absolute_time()
        return lock.withLock {
            AVAudioTime.seconds(forHostTime: (pausedAt ?? now) - start - pausedTotal)
        }
    }
}

/// Writes one track (participants or microphone) as 48 kHz mono 16-bit PCM in a CAF file.
///
/// Every track of a session shares the same clock. Buffers are placed on that timeline:
/// when a buffer arrives later than the audio written so far (late start, muted microphone,
/// device switch), the gap is filled with silence, so the tracks stay aligned for the final mix.
final class TrackWriter {
    static let sampleRate = 48_000.0

    let url: URL
    private var file: AVAudioFile?
    private let format: AVAudioFormat
    private let clock: RecordingClock
    private var framesWritten: AVAudioFramePosition = 0
    private var converter: AVAudioConverter?
    private var converterInputFormat: AVAudioFormat?
    private var reportedError = false
    private let lock = NSLock()

    init(url: URL, clock: RecordingClock) throws {
        self.url = url
        self.clock = clock
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: Self.sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let file = try AVAudioFile(forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        self.file = file
        self.format = file.processingFormat
    }

    func append(_ buffer: AVAudioPCMBuffer, hostTime: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        guard let file, buffer.frameLength > 0, let elapsed = clock.seconds(at: hostTime) else { return }
        do {
            let converted = try convert(buffer)
            guard converted.frameLength > 0 else { return }

            let gap = AVAudioFramePosition(elapsed * Self.sampleRate) - framesWritten
            if gap > AVAudioFramePosition(Self.sampleRate / 10) {
                try writeSilence(gap, to: file)
            }
            try file.write(from: converted)
            framesWritten += AVAudioFramePosition(converted.frameLength)
        } catch {
            if !reportedError {
                reportedError = true
                Log.write("TrackWriter \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }

    func close() {
        lock.lock()
        file = nil  // AVAudioFile finalizes the file when released
        lock.unlock()
    }

    private func writeSilence(_ frames: AVAudioFramePosition, to file: AVAudioFile) throws {
        let chunk: AVAudioFrameCount = 48_000
        guard let silence = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return }
        var remaining = frames
        while remaining > 0 {
            silence.frameLength = AVAudioFrameCount(min(AVAudioFramePosition(chunk), remaining))
            memset(silence.floatChannelData![0], 0, Int(silence.frameLength) * MemoryLayout<Float>.size)
            try file.write(from: silence)
            remaining -= AVAudioFramePosition(silence.frameLength)
        }
        framesWritten += frames
    }

    private func convert(_ buffer: AVAudioPCMBuffer) throws -> AVAudioPCMBuffer {
        if buffer.format == format { return buffer }
        if converterInputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            if buffer.format.channelCount > 1 { converter?.downmix = true }
            converterInputFormat = buffer.format
        }
        guard let converter else {
            throw NSError(domain: "RecordMeet", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Cannot convert audio format \(buffer.format)",
            ])
        }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return buffer }
        var consumed = false
        var conversionError: NSError?
        let status = converter.convert(to: output, error: &conversionError) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return buffer
        }
        if status == .error, let conversionError { throw conversionError }
        return output
    }
}
