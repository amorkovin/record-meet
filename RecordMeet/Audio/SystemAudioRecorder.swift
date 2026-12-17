import AVFoundation
import CoreAudio

/// Captures what other apps play, through a Core Audio process tap (macOS 14.2+).
/// No virtual audio driver is involved and playback is not affected.
final class SystemAudioRecorder {
    enum Source: String {
        case teams      // only the meeting apps: Teams, Zoom, Slack, the browser of a detected meeting
        case allSystem  // everything the Mac plays
    }

    private let source: Source
    private let writer: TrackWriter
    private let queue = DispatchQueue(label: "recordmeet.system-audio")

    private var tapDescription: CATapDescription?
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private var processListListener: AudioObjectPropertyListenerBlock?
    private var tappedProcesses: [AudioObjectID] = []

    init(source: Source, writer: TrackWriter) {
        self.source = source
        self.writer = writer
    }

    func start() throws {
        let description: CATapDescription
        switch source {
        case .teams:
            tappedProcesses = MeetingApps.recordingProcesses()
            description = CATapDescription(stereoMixdownOfProcesses: tappedProcesses)
            Log.write("System audio: tapping \(tappedProcesses.count) meeting app process(es)")
        case .allSystem:
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            Log.write("System audio: tapping all system sound")
        }
        description.uuid = UUID()
        description.name = "RecordMeet"
        description.isPrivate = true
        description.muteBehavior = .unmuted
        tapDescription = description

        try check(AudioHardwareCreateProcessTap(description, &tapID), "Creating the audio tap")

        do {
            // An aggregate device that contains only the tap: it does not depend on the current
            // output device, so switching to headphones mid-call does not interrupt the recording.
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "RecordMeet Tap",
                kAudioAggregateDeviceUIDKey: UUID().uuidString,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[String: Any]](),
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID), "Creating the capture device")

            var streamDescription = try audioProperty(tapID, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
            guard let format = AVAudioFormat(streamDescription: &streamDescription) else {
                throw CoreAudioError(what: "Unsupported tap audio format", status: kAudioHardwareUnsupportedOperationError)
            }
            Log.write("System audio: tap format \(format)")

            let writer = self.writer
            let buffersPerPacket = format.isInterleaved ? 1 : Int(format.channelCount)
            let status = AudioDeviceCreateIOProcIDWithBlock(&ioProcID, aggregateID, queue) { _, inputData, inputTime, _, _ in
                // The tap's stream comes last if the device ever carries other input streams.
                let input = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inputData))
                guard input.count >= buffersPerPacket else { return }
                let tapOnly = AudioBufferList.allocate(maximumBuffers: buffersPerPacket)
                defer { free(tapOnly.unsafeMutablePointer) }
                for index in 0..<buffersPerPacket {
                    tapOnly[index] = input[input.count - buffersPerPacket + index]
                }
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: tapOnly.unsafePointer, deallocator: nil) else { return }
                writer.append(buffer, hostTime: inputTime.pointee.mHostTime)
            }
            try check(status, "Installing the capture callback")
            try check(AudioDeviceStart(aggregateID, ioProcID), "Starting the capture device")
        } catch {
            stop()
            throw error
        }

        if source == .teams { watchProcessList() }
    }

    func stop() {
        if let listener = processListListener {
            var address = propertyAddress(kAudioHardwarePropertyProcessObjectList)
            AudioObjectRemovePropertyListenerBlock(systemAudioObject, &address, queue, listener)
            processListListener = nil
        }
        if aggregateID != kAudioObjectUnknown {
            if let ioProcID {
                AudioDeviceStop(aggregateID, ioProcID)
                AudioDeviceDestroyIOProcID(aggregateID, ioProcID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        ioProcID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        queue.sync {}  // let an in-flight callback finish
        writer.close()
    }

    /// Call when the set of meeting apps changes, e.g. a meeting was detected in a browser
    /// after the recording started.
    func refreshProcesses() {
        guard source == .teams else { return }
        queue.async { [weak self] in self?.updateTappedProcesses() }
    }

    /// Apps start their audio helpers when a call begins, possibly after the recording did:
    /// keep the tap's process list current.
    private func watchProcessList() {
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.updateTappedProcesses()
        }
        var address = propertyAddress(kAudioHardwarePropertyProcessObjectList)
        if AudioObjectAddPropertyListenerBlock(systemAudioObject, &address, queue, listener) == noErr {
            processListListener = listener
        }
    }

    private func updateTappedProcesses() {
        guard let tapDescription, tapID != kAudioObjectUnknown else { return }
        let current = MeetingApps.recordingProcesses()
        guard current != tappedProcesses else { return }
        tappedProcesses = current
        tapDescription.processes = current
        var address = propertyAddress(kAudioTapPropertyDescription)
        var reference = tapDescription
        let status = withUnsafePointer(to: &reference) {
            AudioObjectSetPropertyData(tapID, &address, 0, nil, UInt32(MemoryLayout<CATapDescription>.size), $0)
        }
        Log.write("System audio: now tapping \(current.count) meeting app process(es), status \(status)")
    }
}
