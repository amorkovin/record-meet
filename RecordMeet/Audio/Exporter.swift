import AVFoundation
import CLame

/// Mixes the recorded tracks into one MP3 file. macOS has no built-in MP3 encoder, so the app
/// embeds libmp3lame (Vendor/lame, built by scripts/build-lame.sh).
enum Exporter {
    static let bitrateKbps: Int32 = 96

    /// - Parameter base: the output path without an extension.
    /// - Returns: the URL of the mixed file.
    static func mix(tracks: [URL], base: URL) throws -> URL {
        let files = try tracks
            .filter { FileManager.default.fileExists(atPath: $0.path) }
            .map { try AVAudioFile(forReading: $0) }
            .filter { $0.length > 0 }
        guard let format = files.first?.processingFormat else {
            throw NSError(domain: "RecordMeet", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "The recording is empty: no audio was captured",
            ])
        }

        let chunk: AVAudioFrameCount = 48_000
        guard let mixed = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk),
              let scratch = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)
        else { throw NSError(domain: "RecordMeet", code: 4) }

        let encoder = try MP3Encoder(output: base.appendingPathExtension("mp3"), sampleRate: format.sampleRate)

        while true {
            let out = mixed.floatChannelData![0]
            memset(out, 0, Int(chunk) * MemoryLayout<Float>.size)
            var frames = 0
            for file in files {
                let remaining = file.length - file.framePosition
                guard remaining > 0 else { continue }
                try file.read(into: scratch, frameCount: AVAudioFrameCount(min(AVAudioFramePosition(chunk), remaining)))
                let got = Int(scratch.frameLength)
                let samples = scratch.floatChannelData![0]
                for index in 0..<got { out[index] += samples[index] }
                frames = max(frames, got)
            }
            guard frames > 0 else { break }
            for index in 0..<frames { out[index] = max(-1, min(1, out[index])) }
            mixed.frameLength = AVAudioFrameCount(frames)
            try encoder.write(mixed)
        }
        return try encoder.finish()
    }
}

/// Mono constant-bitrate MP3 writer on top of libmp3lame.
private final class MP3Encoder {
    private let lame: OpaquePointer
    private let handle: FileHandle
    private let output: URL
    private var mp3 = [UInt8](repeating: 0, count: 0)

    init(output: URL, sampleRate: Double) throws {
        guard let lame = lame_init() else { throw Self.error("Couldn't create the MP3 encoder") }
        self.lame = lame
        self.output = output
        lame_set_num_channels(lame, 1)
        lame_set_in_samplerate(lame, Int32(sampleRate))
        lame_set_mode(lame, MONO)
        lame_set_brate(lame, Exporter.bitrateKbps)
        lame_set_quality(lame, 5)
        guard lame_init_params(lame) >= 0 else {
            lame_close(lame)
            throw Self.error("The MP3 encoder rejected the recording parameters")
        }
        FileManager.default.createFile(atPath: output.path, contents: nil)
        do {
            handle = try FileHandle(forWritingTo: output)
        } catch {
            lame_close(lame)
            throw error
        }
    }

    deinit {
        lame_close(lame)
        try? handle.close()
    }

    func write(_ buffer: AVAudioPCMBuffer) throws {
        let frames = Int(buffer.frameLength)
        let samples = buffer.floatChannelData![0]
        // Worst-case output size recommended by LAME: 1.25 * samples + 7200 bytes.
        let capacity = frames + frames / 4 + 7200
        if mp3.count < capacity { mp3 = [UInt8](repeating: 0, count: capacity) }
        let written = lame_encode_buffer_ieee_float(lame, samples, samples, Int32(frames), &mp3, Int32(mp3.count))
        guard written >= 0 else { throw Self.error("MP3 encoding error (\(written))") }
        try handle.write(contentsOf: Data(mp3[0..<Int(written)]))
    }

    func finish() throws -> URL {
        if mp3.count < 7200 { mp3 = [UInt8](repeating: 0, count: 7200) }
        let flushed = lame_encode_flush(lame, &mp3, Int32(mp3.count))
        guard flushed >= 0 else { throw Self.error("MP3 finalization error (\(flushed))") }
        try handle.write(contentsOf: Data(mp3[0..<Int(flushed)]))

        // LAME reserves the first frame for an info tag (exact length, seeking); fill it in now.
        let tagSize = lame_get_lametag_frame(lame, &mp3, mp3.count)
        if tagSize > 0, tagSize <= mp3.count {
            try handle.seek(toOffset: 0)
            try handle.write(contentsOf: Data(mp3[0..<tagSize]))
        }
        try handle.close()
        return output
    }

    private static func error(_ message: String) -> NSError {
        NSError(domain: "RecordMeet", code: 5, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
