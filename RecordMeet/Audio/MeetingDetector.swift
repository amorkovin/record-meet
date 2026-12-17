import CoreAudio
import Foundation

struct Meeting: Equatable {
    /// Title of the "record it?" question.
    var title: String
    /// Goes into the recording's file name.
    var shortName: String
    /// Bundle identifier prefixes of the browser the meeting runs in; empty for the Teams, Zoom and Slack apps.
    var browserPrefixes: [String] = []
}

struct Browser {
    let name: String
    let bundleID: String
    /// Bundle identifier prefixes of the processes that capture and play its audio.
    let audioPrefixes: [String]
    /// Whether it answers "what are the URLs of your tabs" over Apple Events.
    var scriptable = true
}

/// The apps meetings happen in.
enum MeetingApps {
    static let zoomPrefix = "us.zoom"
    /// The Slack app and its helpers, one of which holds the microphone during a huddle.
    static let slackPrefix = "com.tinyspeck.slackmacgap"

    static let browsers = [
        Browser(name: "Google Chrome", bundleID: "com.google.Chrome", audioPrefixes: ["com.google.Chrome"]),
        // Safari's audio is handled by a shared WebKit process.
        Browser(name: "Safari", bundleID: "com.apple.Safari", audioPrefixes: ["com.apple.Safari", "com.apple.WebKit"]),
        Browser(name: "Microsoft Edge", bundleID: "com.microsoft.edgemac", audioPrefixes: ["com.microsoft.edgemac"]),
        Browser(name: "Arc", bundleID: "company.thebrowser.Browser", audioPrefixes: ["company.thebrowser.Browser"]),
        Browser(name: "Brave", bundleID: "com.brave.Browser", audioPrefixes: ["com.brave.Browser"]),
        Browser(name: "Vivaldi", bundleID: "com.vivaldi.Vivaldi", audioPrefixes: ["com.vivaldi.Vivaldi"]),
        Browser(name: "Opera", bundleID: "com.operasoftware.Opera", audioPrefixes: ["com.operasoftware.Opera"]),
        Browser(name: "Firefox", bundleID: "org.mozilla.firefox", audioPrefixes: ["org.mozilla.firefox"], scriptable: false),
    ]

    /// Which meeting service is open in a browser, judging by the URLs of its tabs.
    static func meetingName(inTabs urls: String) -> String? {
        let patterns = [
            // A meeting code, so the Meet start page alone does not count.
            (#"meet\.google\.com/[a-z]{3,}-[a-z]{3,}-[a-z]{3,}"#, "Google Meet"),
            (#"zoom\.us/wc/"#, "Zoom"),
            (#"teams\.(microsoft\.com|live\.com|cloud\.microsoft)"#, "Microsoft Teams"),
            // Last: a huddle does not change the address of the Slack tab, and that tab is
            // often open next to a meeting in another service.
            (#"app\.slack\.com/"#, "Slack"),
        ]
        return patterns.first { urls.range(of: $0.0, options: .regularExpression) != nil }?.1
    }

    // The browser of the current meeting, shared with the recorder (which runs on its own queue).
    private static let lock = NSLock()
    private static var browserPrefixes: [String] = []

    static var recordingBrowserPrefixes: [String] {
        get { lock.withLock { browserPrefixes } }
        set { lock.withLock { browserPrefixes = newValue } }
    }

    /// What "record only the meeting app" captures: Teams, Zoom, Slack and the browser of the detected meeting.
    static func recordingProcesses() -> [AudioObjectID] {
        let prefixes = [zoomPrefix, slackPrefix] + recordingBrowserPrefixes
        return Array(Set(teamsAudioProcesses() + audioProcesses(bundlePrefixes: prefixes))).sorted()
    }
}

/// Core Audio process objects whose bundle identifier starts with one of `prefixes`.
func audioProcesses(bundlePrefixes prefixes: [String]) -> [AudioObjectID] {
    let all: [AudioObjectID] = (try? audioPropertyArray(systemAudioObject, kAudioHardwarePropertyProcessObjectList)) ?? []
    return all.filter { object in
        let bundleID = (try? audioPropertyString(object, kAudioProcessPropertyBundleID)) ?? ""
        return prefixes.contains { bundleID.hasPrefix($0) }
    }
}

/// Notices when a call starts and ends, by watching whether a meeting app is capturing the
/// microphone: these apps open it when joining a call and keep it open until the call ends.
/// A browser capturing the microphone counts only if a meeting page is open in one of its tabs.
final class MeetingDetector {
    /// Called on the main thread with the meeting when one starts and `nil` when it ends.
    var onChange: ((Meeting?) -> Void)?
    private(set) var current: Meeting?

    private enum TabCheck {
        case meeting(String)
        case noMeeting
        case unknown  // the browser cannot be asked, or the user did not allow asking
    }

    private struct TabState {
        var result: TabCheck?
        var checkedAt = Date.distantPast
        var inFlight = false
    }

    private let testPrefix: String?
    private var timer: Timer?
    private var pendingSince: Date?
    private var tabStates: [String: TabState] = [:]

    /// `testPrefix` makes any app with that bundle identifier prefix count as a meeting app
    /// (development aid for testing without a call).
    init(testPrefix: String? = nil) {
        self.testPrefix = testPrefix
    }

    func start() {
        guard timer == nil else { return }
        // Polling is cheap (a handful of property reads) and, unlike per-process listeners,
        // cannot miss a helper process that an app starts later.
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in self?.poll() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        poll()
    }

    private func poll() {
        let detected = detect()
        guard (detected != nil) != (current != nil) else {
            pendingSince = nil
            return
        }
        // A start is confirmed quickly; an end waits out the gaps an app leaves when it
        // switches microphones or reconnects.
        let since = pendingSince ?? Date()
        pendingSince = since
        guard Date().timeIntervalSince(since) >= (detected != nil ? 3 : 10) else { return }
        pendingSince = nil
        current = detected
        Log.write(detected.map { "Meeting detected: \($0.title)" } ?? "Meeting ended: the microphone was released")
        onChange?(detected)
    }

    private func detect() -> Meeting? {
        if let testPrefix {
            return isCapturing(audioProcesses(bundlePrefixes: [testPrefix])) ? Meeting(title: "Meeting (test)", shortName: "Meeting") : nil
        }
        if isCapturing(teamsAudioProcesses()) {
            return Meeting(title: "Meeting in Microsoft Teams", shortName: "Teams")
        }
        if isCapturing(audioProcesses(bundlePrefixes: [MeetingApps.zoomPrefix])) {
            return Meeting(title: "Meeting in Zoom", shortName: "Zoom")
        }
        if isCapturing(audioProcesses(bundlePrefixes: [MeetingApps.slackPrefix])) {
            return Meeting(title: "Huddle in Slack", shortName: "Slack")
        }
        var found: Meeting?
        for browser in MeetingApps.browsers {
            guard isCapturing(audioProcesses(bundlePrefixes: browser.audioPrefixes)) else {
                tabStates[browser.bundleID] = nil
                continue
            }
            if found == nil { found = meeting(in: browser) }
        }
        return found
    }

    private func isCapturing(_ processes: [AudioObjectID]) -> Bool {
        processes.contains { ((try? audioProperty($0, kAudioProcessPropertyIsRunningInput, initial: UInt32(0))) ?? 0) != 0 }
    }

    // MARK: - Browsers

    private func meeting(in browser: Browser) -> Meeting? {
        // Cannot tell a call from any other use of the microphone: ask anyway, a needless
        // question costs less than a missed meeting.
        let unidentified = Meeting(title: "Call in \(browser.name)", shortName: "Meeting", browserPrefixes: browser.audioPrefixes)
        guard browser.scriptable else { return unidentified }

        var state = tabStates[browser.bundleID] ?? TabState()
        // A found meeting stands until the browser lets go of the microphone; otherwise look
        // again now and then, the meeting tab may be opened later.
        var recheck = !state.inFlight && Date().timeIntervalSince(state.checkedAt) > 6
        if case .meeting = state.result { recheck = false }
        if recheck {
            state.inFlight = true
            checkTabs(of: browser)
        }
        tabStates[browser.bundleID] = state

        switch state.result {
        case .meeting(let name):
            return Meeting(title: name == "Slack" ? "Huddle in Slack" : "Meeting in \(name)", shortName: name.replacingOccurrences(of: "Microsoft ", with: ""),
                           browserPrefixes: browser.audioPrefixes)
        case .unknown: return unidentified
        case .noMeeting, nil: return nil
        }
    }

    private func checkTabs(of browser: Browser) {
        DispatchQueue.global(qos: .utility).async {
            let result = Self.tabCheck(bundleID: browser.bundleID)
            DispatchQueue.main.async {
                // Dropped if the browser released the microphone in the meantime.
                guard self.tabStates[browser.bundleID] != nil else { return }
                self.tabStates[browser.bundleID] = TabState(result: result, checkedAt: Date(), inFlight: false)
            }
        }
    }

    /// Asks the browser for the URLs of its tabs. Runs `osascript` rather than NSAppleScript,
    /// which is main-thread only and would freeze the app while macOS asks the user for consent.
    private static func tabCheck(bundleID: String) -> TabCheck {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", "tell application id \"\(bundleID)\" to get URL of tabs of windows"]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            return .unknown
        }
        let urls = String(data: output.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            Log.write("Tabs of \(bundleID): \(message.trimmingCharacters(in: .whitespacesAndNewlines))")
            // -1743: the user did not allow controlling this browser. Anything else may pass.
            return message.contains("-1743") ? .unknown : .noMeeting
        }
        return MeetingApps.meetingName(inTabs: urls).map(TabCheck.meeting) ?? .noMeeting
    }

    /// Development aid: what the tab check says about a browser right now.
    static func describeTabCheck(bundleID: String) -> String {
        switch tabCheck(bundleID: bundleID) {
        case .meeting(let name): return "meeting: \(name)"
        case .noMeeting: return "no meeting tab"
        case .unknown: return "cannot ask this browser"
        }
    }
}
