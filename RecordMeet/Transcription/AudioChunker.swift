import AVFoundation

/// A stretch of speech cut out of a track: 16 kHz mono samples and where it starts in the track.
struct AudioChunk {
    let start: TimeInterval
    let samples: [Float]
}

/// Prepares a track for the cloud engines: finds the speech, drops the silence and cuts the rest
/// into short pieces at pauses.
///
/// The cloud models differ in whether they return timestamps at all, so the timing comes from
/// here: every piece is sent on its own and its text is stamped with the piece's start time.
/// Dropping silence also means silence is not paid for.
enum AudioChunker {
    static let sampleRate = 16_000.0
    private static let frame = 480  // 30 ms

    static func load(_ url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let input = file.processingFormat
        guard let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false),
              let converter = AVAudioConverter(from: input, to: output),
              let inputBuffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: 32_768),
              let outputBuffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: 16_384)
        else {
            throw TranscriptionError.engineUnavailable("Не удалось прочитать аудиофайл \(url.lastPathComponent)")
        }
        if input.channelCount > 1 { converter.downmix = true }

        var samples: [Float] = []
        samples.reserveCapacity(Int(Double(file.length) * sampleRate / input.sampleRate) + 1024)
        while true {
            var conversionError: NSError?
            let status = converter.convert(to: outputBuffer, error: &conversionError) { _, inputStatus in
                guard file.framePosition < file.length, (try? file.read(into: inputBuffer)) != nil,
                      inputBuffer.frameLength > 0 else {
                    inputStatus.pointee = .endOfStream
                    return nil
                }
                inputStatus.pointee = .haveData
                return inputBuffer
            }
            if let conversionError { throw conversionError }
            let produced = Int(outputBuffer.frameLength)
            if produced > 0 {
                samples.append(contentsOf: UnsafeBufferPointer(start: outputBuffer.floatChannelData![0], count: produced))
            }
            if status == .endOfStream || status == .error || produced == 0 { break }
        }
        return samples
    }

    static func chunks(_ samples: [Float], maxSeconds: Double = 30) -> [AudioChunk] {
        let frameCount = samples.count / frame
        guard frameCount > 0 else { return [] }

        // Loudness per 30 ms frame.
        var loudness = [Float](repeating: 0, count: frameCount)
        samples.withUnsafeBufferPointer { pointer in
            for index in 0..<frameCount {
                var sum: Float = 0
                for sample in pointer[(index * frame)..<((index + 1) * frame)] { sum += sample * sample }
                loudness[index] = (sum / Float(frame)).squareRoot()
            }
        }
        // Speech is whatever stands clearly above the track's own noise floor.
        let noiseFloor = loudness.sorted()[frameCount / 10]
        let threshold = min(max(0.003, noiseFloor * 3), 0.02)

        // Runs of speech; pauses shorter than 0.6 s stay inside a run.
        var regions: [(start: Int, end: Int, voiced: Int)] = []
        for index in 0..<frameCount where loudness[index] > threshold {
            if let last = regions.last, index - last.end < 20 {
                regions[regions.count - 1].end = index + 1
                regions[regions.count - 1].voiced += 1
            } else {
                regions.append((index, index + 1, 1))
            }
        }

        // Join neighbouring runs into pieces of at most `maxSeconds`, breaking at pauses.
        let maxFrames = Int(maxSeconds * sampleRate) / frame
        var pieces: [(start: Int, end: Int)] = []
        for region in regions where region.voiced >= 5 {  // ignore clicks under 0.15 s
            let start = max(0, region.start - 7)           // 0.2 s of lead-in and tail
            let end = min(frameCount, region.end + 7)
            if let last = pieces.last, end - last.start <= maxFrames, start - last.end < 100 {
                pieces[pieces.count - 1].end = max(last.end, end)
            } else {
                pieces.append((start, end))
            }
        }

        var result: [AudioChunk] = []
        for piece in pieces {
            // A monologue without pauses is cut by length.
            var start = piece.start
            while start < piece.end {
                let end = min(piece.end, start + maxFrames)
                result.append(AudioChunk(
                    start: Double(start * frame) / sampleRate,
                    samples: Array(samples[(start * frame)..<(end * frame)])))
                start = end
            }
        }
        return result
    }

    /// 16-bit PCM WAV, the one format every speech API accepts.
    static func wav(_ samples: [Float]) -> Data {
        let dataSize = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + Int(dataSize))
        func append<T: FixedWidthInteger>(_ value: T) {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: Array("RIFF".utf8))
        append(36 + dataSize)
        data.append(contentsOf: Array("WAVEfmt ".utf8))
        append(UInt32(16))                    // format chunk size
        append(UInt16(1))                     // PCM
        append(UInt16(1))                     // mono
        append(UInt32(sampleRate))
        append(UInt32(sampleRate) * 2)        // bytes per second
        append(UInt16(2))                     // block align
        append(UInt16(16))                    // bits per sample
        data.append(contentsOf: Array("data".utf8))
        append(dataSize)
        for sample in samples {
            append(Int16(max(-1, min(1, sample)) * 32767))
        }
        return data
    }
}
