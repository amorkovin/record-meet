import CoreAudio
import Darwin
import Foundation

struct CoreAudioError: LocalizedError {
    let what: String
    let status: OSStatus
    var errorDescription: String? { "\(what) (Core Audio error \(status))" }
}

func check(_ status: OSStatus, _ what: String) throws {
    guard status == noErr else { throw CoreAudioError(what: what, status: status) }
}

let systemAudioObject = AudioObjectID(kAudioObjectSystemObject)

func propertyAddress(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(
        mSelector: selector,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain)
}

func audioProperty<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, initial: T) throws -> T {
    var address = propertyAddress(selector)
    var size = UInt32(MemoryLayout<T>.size)
    var value = initial
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
    }
    try check(status, "Reading audio property \(selector)")
    return value
}

func audioPropertyArray<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> [T] {
    var address = propertyAddress(selector)
    var size: UInt32 = 0
    try check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size), "Sizing audio property \(selector)")
    let capacity = Int(size) / MemoryLayout<T>.stride
    guard capacity > 0 else { return [] }
    let buffer = UnsafeMutablePointer<T>.allocate(capacity: capacity)
    defer { buffer.deallocate() }
    try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, buffer), "Reading audio property \(selector)")
    return Array(UnsafeBufferPointer(start: buffer, count: Int(size) / MemoryLayout<T>.stride))
}

func audioPropertyString(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
    var address = propertyAddress(selector)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var value: Unmanaged<CFString>?
    let status = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
    }
    try check(status, "Reading audio property \(selector)")
    return (value?.takeRetainedValue() as String?) ?? ""
}

/// Core Audio process objects that belong to Microsoft Teams (the main app and its helpers:
/// the call audio is played by a helper process, not by the app itself).
func teamsAudioProcesses() -> [AudioObjectID] {
    let all: [AudioObjectID] = (try? audioPropertyArray(systemAudioObject, kAudioHardwarePropertyProcessObjectList)) ?? []
    return all.filter { object in
        let bundleID = (try? audioPropertyString(object, kAudioProcessPropertyBundleID)) ?? ""
        if bundleID.lowercased().hasPrefix("com.microsoft.teams") { return true }
        let pid = (try? audioProperty(object, kAudioProcessPropertyPID, initial: pid_t(-1))) ?? -1
        guard pid > 0 else { return false }
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(pid, &path, UInt32(path.count)) > 0 else { return false }
        return String(cString: path).contains("/Microsoft Teams")
    }.sorted()
}
