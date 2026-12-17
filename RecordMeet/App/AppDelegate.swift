import AppKit
import AVFoundation
import Carbon.HIToolbox

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private enum DefaultsKey {
        static let source = "source"
        static let keepTracks = "keepTracks"
        static let skipTranscription = "skipTranscription"
        static let engine = "transcriptionEngine"
        static let language = "transcriptionLanguage"
        static let skipMeetingPrompt = "skipMeetingPrompt"
    }

    private var statusItem: NSStatusItem!
    private var session: RecordingSession?
    private var isStarting = false
    private var isExporting = false
    private let transcriptions = TranscriptionQueue()
    private var isTranscribing: Bool { transcriptions.isBusy }
    /// Non-nil while the Whisper model is being downloaded or prepared; shown next to the icon.
    private var whisperDownloadStatus: String?
    private var timer: Timer?
    private var lastRecording: URL?
    private var lastTranscript: URL?
    private var quitWhenIdle = false
    private var testDuration: Double?
    private var meetingDetector: MeetingDetector?
    private let controls = RecordingControls()
    private let settings = SettingsModel()
    /// True when the current recording overlapped a detected meeting, so its end is worth a question.
    private var recordingSawMeeting = false
    private var isCheckingForUpdates = false

    // MARK: - Settings

    private var source: SystemAudioRecorder.Source {
        get { SystemAudioRecorder.Source(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.source) ?? "") ?? .teams }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: DefaultsKey.source) }
    }

    private var keepTracks: Bool {
        get { UserDefaults.standard.bool(forKey: DefaultsKey.keepTracks) }
        set { UserDefaults.standard.set(newValue, forKey: DefaultsKey.keepTracks) }
    }

    private var promptOnMeeting: Bool {
        get { !UserDefaults.standard.bool(forKey: DefaultsKey.skipMeetingPrompt) }
        set { UserDefaults.standard.set(!newValue, forKey: DefaultsKey.skipMeetingPrompt) }
    }

    private var transcribeAfterRecording: Bool {
        get { !UserDefaults.standard.bool(forKey: DefaultsKey.skipTranscription) }
        set { UserDefaults.standard.set(!newValue, forKey: DefaultsKey.skipTranscription) }
    }

    private var preferredEngine: TranscriptionEngine {
        get { TranscriptionEngine(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.engine) ?? "") ?? .apple }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: DefaultsKey.engine) }
    }

    private var language: TranscriptionLanguage {
        get {
            TranscriptionLanguage(rawValue: UserDefaults.standard.string(forKey: DefaultsKey.language) ?? "")
                ?? TranscriptionLanguage.auto.fixed
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: DefaultsKey.language) }
    }

    /// The engine that will actually run: the preferred one when usable, else the other one.
    private var activeEngine: TranscriptionEngine? {
        if Transcriber.isUsable(preferredEngine) { return preferredEngine }
        return [.apple, .whisper].first(where: Transcriber.isUsable)
    }

    // MARK: - Launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
        refreshStatusItem()

        HotKeys.shared.setHandler(for: .record) { [weak self] in self?.toggleRecording() }
        HotKeys.shared.setHandler(for: .microphone) { [weak self] in self?.toggleMicrophone() }
        HotKeys.shared.setHandler(for: .pause) { [weak self] in self?.togglePause() }
        HotKeys.shared.reload()
        settings.downloadWhisper = { [weak self] in self?.downloadWhisper() }
        settings.deleteWhisper = { [weak self] in self?.deleteWhisper() }
        settings.transcribeFile = { [weak self] in self?.transcribeFile() }
        controls.onPause = { [weak self] in self?.togglePause() }
        controls.onMicrophone = { [weak self] in self?.toggleMicrophone() }
        controls.onStop = { [weak self] in self?.stopRecording() }
        transcriptions.onChange = { [weak self] in self?.refreshStatusItem() }

        runDevelopmentCommand()
        // One-shot development runs must not pop up questions.
        if !quitWhenIdle { startMeetingDetector() }
    }

    private func startMeetingDetector() {
        // `--detect-bundle <prefix>` watches another app instead of Teams, to test without a call.
        let arguments = CommandLine.arguments
        var testPrefix: String?
        if let index = arguments.firstIndex(of: "--detect-bundle"), index + 1 < arguments.count {
            testPrefix = arguments[index + 1]
        }
        let detector = MeetingDetector(testPrefix: testPrefix)
        detector.onChange = { [weak self] meeting in self?.meetingChanged(meeting) }
        detector.start()
        meetingDetector = detector
    }

    private func meetingChanged(_ meeting: Meeting?) {
        PromptPanel.shared.dismiss()
        // A transcription in progress slows down for the meeting, or speeds up after it.
        refreshStatusItem()
        // The recorder needs to know which browser to capture, whether or not questions are on.
        // A recording in progress keeps its browser when the meeting seems to end.
        if let meeting {
            MeetingApps.recordingBrowserPrefixes = meeting.browserPrefixes
            session?.refreshRecordedApps()
        } else if session == nil {
            MeetingApps.recordingBrowserPrefixes = []
        }
        guard promptOnMeeting else { return }
        if let meeting {
            if session != nil {
                recordingSawMeeting = true
            } else if !isStarting, !isExporting {
                PromptPanel.shared.show(
                    title: meeting.title, message: "Record it?",
                    confirm: "Record", cancel: "Not Now", timeout: 30
                ) { [weak self] in
                    guard let self else { return }
                    self.startRecording(source: self.source)
                }
            }
        } else if session != nil, recordingSawMeeting {
            // Only a question: stopping by mistake would lose the rest of a meeting.
            PromptPanel.shared.show(
                title: "The meeting has ended", message: "Stop recording?",
                confirm: "Stop", cancel: "Continue", timeout: 60
            ) { [weak self] in self?.stopRecording() }
        }
    }

    /// Development aids; each one does its job and quits.
    ///   --test-record <seconds> [--teams]      record, export (and transcribe if enabled)
    ///   --transcribe <audio file> [<file>…]    write <file>.txt next to each, one after another
    ///   --transcribe <file> --gentle           the same at the pace used during a meeting
    ///   --transcribe <file> --pause-test       pauses the transcription from second 3 to 8
    ///   --transcribe <file>… --cancel-test     cancels the last file after 0.2 s, the current one after 0.5 s
    ///   --download-whisper                     download and prepare the Whisper model
    ///   --chunks <audio file>                  log how the file is cut for the cloud engines
    ///   --test-record <seconds> --pause-test   pauses seconds 3 to 6 of the test recording
    ///   --readme-screenshots <folder>          draw the README pictures, off screen
    ///   --check-update                         log what the update check finds
    /// `--engine apple|whisper` and `--lang en|ru|auto` override the saved settings for the run.
    private func runDevelopmentCommand() {
        let arguments = CommandLine.arguments
        func value(_ flag: String) -> String? {
            guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
            return arguments[index + 1]
        }
        let engine = value("--engine").flatMap(TranscriptionEngine.init(rawValue:))
        let language = value("--lang").flatMap(TranscriptionLanguage.init(rawValue:))

        if let seconds = value("--test-record").flatMap(Double.init) {
            quitWhenIdle = true
            testDuration = seconds
            startRecording(source: arguments.contains("--teams") ? .teams : .allSystem)
        } else if let first = arguments.firstIndex(of: "--transcribe") {
            quitWhenIdle = true
            // Several files go through the queue one after another.
            for path in arguments[(first + 1)...].prefix(while: { !$0.hasPrefix("-") }) {
                let url = URL(fileURLWithPath: path)
                transcribe(tracks: [(url, nil)], to: url.deletingPathExtension().appendingPathExtension("txt"),
                           engine: engine, language: language) { _ in }
            }
            // --cancel-test: drops the last file from the queue after 0.2 s and the current one after 0.5 s.
            if arguments.contains("--cancel-test") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                    guard let self, let last = self.transcriptions.waiting.last else { return }
                    self.transcriptions.cancel(last.id)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    guard let self, let job = self.transcriptions.current else { return }
                    self.transcriptions.cancel(job.id)
                }
            }
            if arguments.contains("--pause-test") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.toggleTranscriptionPause() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in self?.toggleTranscriptionPause() }
            }
        } else if let path = value("--chunks") {
            // Shows how a file would be cut for the cloud engines; sends nothing anywhere.
            do {
                let samples = try AudioChunker.load(URL(fileURLWithPath: path))
                let chunks = AudioChunker.chunks(samples)
                let total = chunks.reduce(0.0) { $0 + Double($1.samples.count) / AudioChunker.sampleRate }
                Log.write(String(format: "Chunks for %@: %.1f s of audio -> %d fragment(s), %.1f s of speech",
                                 path, Double(samples.count) / AudioChunker.sampleRate, chunks.count, total))
                for chunk in chunks {
                    Log.write(String(format: "  %.2f s + %.2f s, wav %d bytes", chunk.start,
                                     Double(chunk.samples.count) / AudioChunker.sampleRate, AudioChunker.wav(chunk.samples).count))
                }
            } catch {
                Log.write("Chunks failed: \(error)")
            }
            quitWhenIdle = true
            quitIfRequested()
        } else if let bundleID = value("--tabs") {
            // What the meeting-tab check says about a browser, e.g. --tabs com.google.Chrome
            quitWhenIdle = true
            DispatchQueue.global().async {
                Log.write("Tabs of \(bundleID): \(MeetingDetector.describeTabCheck(bundleID: bundleID))")
                DispatchQueue.main.async { self.quitIfRequested() }
            }
        } else if let folder = value("--preview") {
            // Renders the menu bar icons and the recording window into PNG files.
            quitWhenIdle = true
            Preview.write(to: URL(fileURLWithPath: folder))
            quitIfRequested()
        } else if let folder = value("--settings-preview") {
            // Opens the settings and saves a picture of each tab; the keychain is not read.
            quitWhenIdle = true
            SettingsPreview.skipKeychain()
            SettingsWindowController.shared.show(settings)
            for index in 0..<3 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(index) * 1.2) {
                    SettingsWindowController.shared.select(tab: index)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.4 + Double(index) * 1.2) {
                    guard let window = SettingsWindowController.shared.window else { return }
                    Preview.capture(window, to: URL(fileURLWithPath: folder).appendingPathComponent("settings-\(index).png"))
                    if index == 2 { self.quitIfRequested() }
                }
            }
        } else if let folder = value("--readme-screenshots") {
            // Draws the README pictures (light and dark) without showing a window.
            quitWhenIdle = true
            ReadmeScreenshots.write(to: URL(fileURLWithPath: folder), settings: settings) { self.quitIfRequested() }
        } else if let name = value("--verify-key"), let provider = CloudProvider(rawValue: name) {
            // --verify-key openai|google --key <key>: what the service says about a key.
            quitWhenIdle = true
            let key = value("--key") ?? ""
            Task { @MainActor in
                Log.write("Key check for \(provider.title): \(await provider.verify(apiKey: key))")
                self.quitIfRequested()
            }
        } else if arguments.contains("--check-update") {
            // What the update check finds; shows no window.
            quitWhenIdle = true
            Task { @MainActor in
                do {
                    switch try await UpdateChecker.check() {
                    case .upToDate: Log.write("Update check: \(UpdateChecker.currentVersion) is up to date")
                    case .available(let version, let page):
                        Log.write("Update check: \(version) is available at \(page.absoluteString), this is \(UpdateChecker.currentVersion)")
                    }
                } catch {
                    Log.write("Update check failed: \(error.localizedDescription)")
                }
                self.quitIfRequested()
            }
        } else if arguments.contains("--settings") {
            SettingsWindowController.shared.show(settings)
        } else if arguments.contains("--download-whisper") {
            quitWhenIdle = true
            downloadWhisper()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Never lose a recording to Quit: stop, export, then terminate. Transcriptions in
        // progress or waiting are abandoned; the raw tracks stay on disk in that case.
        guard session != nil || isExporting else { return .terminateNow }
        quitWhenIdle = true
        if session != nil { stopRecording() }
        return .terminateCancel
    }

    private func quitIfRequested() {
        guard quitWhenIdle, session == nil, !isExporting, !isTranscribing, whisperDownloadStatus == nil else { return }
        quitWhenIdle = false
        // Let the log queue flush.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
    }

    // MARK: - Menu

    /// Only what is needed during a meeting; everything else is in the settings window.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        if let session {
            menu.addItem(item(session.isPaused ? "Resume recording" : "Pause", #selector(togglePause), shortcut: .pause))
            menu.addItem(item("Stop recording", #selector(toggleRecording), shortcut: .record))
            if session.hasMicrophone {
                let mic = item("Record My Microphone", #selector(toggleMicrophone), shortcut: .microphone)
                mic.state = session.isMicrophoneMuted ? .off : .on
                menu.addItem(mic)
            } else {
                menu.addItem(disabled("Microphone unavailable, recording participants only"))
            }
        } else if isExporting {
            menu.addItem(disabled("Saving recording…"))
        } else {
            menu.addItem(item("Start Recording", #selector(toggleRecording), shortcut: .record))
        }
        if let whisperDownloadStatus {
            menu.addItem(disabled("Whisper model: \(whisperDownloadStatus)"))
        }

        addTranscriptionItems(to: menu)
        menu.addItem(.separator())
        menu.addItem(item("Open Recordings Folder", #selector(openFolder)))
        let preferences = item("Settings…", #selector(openSettings))
        preferences.keyEquivalent = ","
        preferences.keyEquivalentModifierMask = [.command]
        menu.addItem(preferences)
        menu.addItem(.separator())
        menu.addItem(aboutItem())
        menu.addItem(NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    /// The transcription queue, one row per recording, and the way to add any audio file to it.
    /// A row's submenu pauses or cancels it.
    private func addTranscriptionItems(to menu: NSMenu) {
        menu.addItem(.separator())
        if isTranscribing {
            menu.addItem(.sectionHeader(title: transcriptions.isPaused ? "Transcription (paused)" : "Transcription"))
            if let job = transcriptions.current {
                let state = transcriptions.isPaused ? "paused"
                    : transcriptions.isSlowedDown ? "transcribing slowly during the meeting" : "transcribing"
                menu.addItem(queueRow(job, state: state, isCurrent: true))
            }
            for job in transcriptions.waiting {
                menu.addItem(queueRow(job, state: "waiting", isCurrent: false))
            }
            if transcriptions.waiting.count + (transcriptions.current == nil ? 0 : 1) > 1 {
                menu.addItem(item("Cancel All", #selector(cancelAllTranscriptions)))
            }
        }
        menu.addItem(item("Transcribe Audio File…", #selector(transcribeFile)))
    }

    private func queueRow(_ job: TranscriptionQueue.Job, state: String, isCurrent: Bool) -> NSMenuItem {
        let row = NSMenuItem(title: "\(job.title) — \(state)", action: nil, keyEquivalent: "")
        row.image = NSImage(systemSymbolName: !isCurrent ? "clock" : transcriptions.isPaused ? "pause.circle" : "waveform",
                            accessibilityDescription: state)
        // macOS 27 hides menu item images unless the item asks for them. The property is not in the
        // macOS 26 SDK this builds with, hence the key; 1 is `.visible`.
        if row.responds(to: NSSelectorFromString("setPreferredImageVisibility:")) {
            row.setValue(1, forKey: "preferredImageVisibility")
        }
        let actions = NSMenu()
        // The pause holds the whole queue: the engines do not run side by side.
        actions.addItem(item(transcriptions.isPaused ? "Resume" : "Pause", #selector(toggleTranscriptionPause)))
        let cancel = item("Cancel", #selector(cancelTranscription(_:)))
        cancel.representedObject = job.id
        actions.addItem(cancel)
        row.submenu = actions
        return row
    }

    /// The app's name and version, the update check and the way to its page, in a submenu.
    private func aboutItem() -> NSMenuItem {
        let about = NSMenuItem(title: "About Record Meet", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        submenu.addItem(disabled("Record Meet \(UpdateChecker.currentVersion)"))
        submenu.addItem(isCheckingForUpdates
            ? disabled("Checking for Updates…")
            : item("Check for Updates…", #selector(checkForUpdates)))
        submenu.addItem(.separator())
        submenu.addItem(item("Record Meet on GitHub", #selector(openRepository)))
        about.submenu = submenu
        return about
    }

    private func item(_ title: String, _ action: Selector, shortcut: ShortcutAction? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        // Shown next to the item; keys without a single character (F5, arrows) are left out.
        if let shortcut = shortcut?.shortcut, shortcut.label.count == 1, shortcut.label != "␣" {
            item.keyEquivalent = shortcut.label.lowercased()
            item.keyEquivalentModifierMask = shortcut.menuModifiers
        }
        return item
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: - Actions

    @objc private func toggleRecording() {
        if session != nil {
            stopRecording()
        } else {
            startRecording(source: source)
        }
    }

    @objc private func togglePause() {
        guard let session else { return }
        session.isPaused.toggle()
        Log.write(session.isPaused ? "Recording paused" : "Recording resumed")
        refreshStatusItem()
    }

    @objc private func toggleMicrophone() {
        guard let session, session.hasMicrophone else { return }
        session.isMicrophoneMuted.toggle()
        refreshStatusItem()
    }

    @objc private func toggleTranscriptionPause() {
        transcriptions.setPaused(!transcriptions.isPaused)
    }

    @objc private func cancelTranscription(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        transcriptions.cancel(id)
    }

    @objc private func cancelAllTranscriptions() {
        // Waiting ones first, so that none of them starts when the current one goes.
        for job in transcriptions.waiting.reversed() { transcriptions.cancel(job.id) }
        if let job = transcriptions.current { transcriptions.cancel(job.id) }
    }

    @objc private func openLastTranscript() {
        guard let lastTranscript else { return }
        NSWorkspace.shared.open(lastTranscript)
    }

    @objc private func openFolder() {
        try? FileManager.default.createDirectory(at: RecordingSession.folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(RecordingSession.folder)
    }

    @objc private func openSettings() {
        SettingsWindowController.shared.show(settings)
    }

    @objc private func openRepository() {
        NSWorkspace.shared.open(UpdateChecker.repository)
    }

    @objc private func checkForUpdates() {
        guard !isCheckingForUpdates else { return }
        isCheckingForUpdates = true
        Task { @MainActor in
            defer { self.isCheckingForUpdates = false }
            do {
                let outcome = try await UpdateChecker.check()
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                switch outcome {
                case .upToDate:
                    alert.messageText = "Record Meet is up to date"
                    alert.informativeText = "Version \(UpdateChecker.currentVersion) is the latest one."
                    alert.runModal()
                case .available(let version, let page):
                    alert.messageText = "Record Meet \(version) is available"
                    alert.informativeText = "You have version \(UpdateChecker.currentVersion). The new one is on the releases page on GitHub."
                    alert.addButton(withTitle: "Open Download Page")
                    alert.addButton(withTitle: "Later")
                    if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(page) }
                }
            } catch {
                Log.write("Update check failed: \(error.localizedDescription)")
                self.showError("Couldn't check for updates", error)
            }
        }
    }

    @objc private func transcribeFile() {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio, .movie]
        panel.directoryURL = RecordingSession.folder
        panel.allowsMultipleSelection = true
        panel.message = "Choose recordings to transcribe"
        guard panel.runModal() == .OK else { return }
        guard activeEngine != nil else {
            showError("No transcription engine is available", TranscriptionError.engineUnavailable(
                "Download the Whisper model or add an API key in Settings → Transcription."))
            return
        }
        for url in panel.urls {
            transcribe(tracks: [(url, nil)], to: url.deletingPathExtension().appendingPathExtension("txt")) { [weak self] outcome in
                if case .saved = outcome { self?.openLastTranscript() }
            }
        }
    }

    // MARK: - Whisper model

    @objc private func downloadWhisper() {
        guard whisperDownloadStatus == nil, !WhisperModel.shared.isDownloaded else {
            quitIfRequested()
            return
        }
        whisperDownloadStatus = "downloading 0%"
        refreshStatusItem()
        Log.write("Whisper: downloading \(WhisperModel.variant)")
        Task { @MainActor in
            do {
                try await WhisperModel.shared.download { fraction in
                    DispatchQueue.main.async {
                        self.whisperDownloadStatus = fraction.map { "downloading \(Int($0 * 100))%" } ?? "preparing…"
                        self.refreshStatusItem()
                    }
                }
                Log.write("Whisper: model is ready")
                // The user asked for Whisper by downloading it: switch to it.
                self.preferredEngine = .whisper
            } catch {
                Log.write("Whisper: download failed: \(error.localizedDescription)")
                if !self.quitWhenIdle { self.showError("Couldn't download the Whisper model", error) }
            }
            // Progress callbacks hop through the main queue; clear the status after the last one.
            DispatchQueue.main.async {
                self.whisperDownloadStatus = nil
                self.refreshStatusItem()
                self.quitIfRequested()
            }
        }
    }

    @objc private func deleteWhisper() {
        WhisperModel.shared.delete()
        Log.write("Whisper: model deleted")
        refreshStatusItem()
    }

    // MARK: - Recording

    private func startRecording(source: SystemAudioRecorder.Source) {
        guard session == nil, !isStarting, !isExporting else { return }
        isStarting = true
        PromptPanel.shared.dismiss()
        let meeting = meetingDetector?.current
        recordingSawMeeting = meeting != nil
        let name = meeting?.shortName ?? "Meeting"
        // Shows the system microphone prompt on first use.
        AVCaptureDevice.requestAccess(for: .audio) { granted in
            DispatchQueue.main.async {
                self.isStarting = false
                do {
                    let session = try RecordingSession(source: source, name: name, useMicrophone: granted)
                    self.session = session
                    self.refreshStatusItem()
                    RecordingPanel.shared.show(self.controls)
                    Log.write("Recording started (source: \(source.rawValue), microphone: \(session.hasMicrophone))")
                    self.timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                        self?.refreshStatusItem()
                    }
                    if CommandLine.arguments.contains("--pause-test") {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.togglePause() }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in self?.togglePause() }
                    }
                    if let testDuration = self.testDuration {
                        DispatchQueue.main.asyncAfter(deadline: .now() + testDuration) { [weak self] in self?.stopRecording() }
                    }
                } catch {
                    Log.write("Recording failed to start: \(error.localizedDescription)")
                    self.showError("Couldn't start recording", error)
                }
                self.refreshStatusItem()
            }
        }
    }

    private func stopRecording() {
        guard let session else { return }
        self.session = nil
        PromptPanel.shared.dismiss()
        RecordingPanel.shared.close()
        if meetingDetector?.current == nil { MeetingApps.recordingBrowserPrefixes = [] }
        timer?.invalidate()
        timer = nil
        isExporting = true
        refreshStatusItem()
        let keepTracks = self.keepTracks || testDuration != nil
        session.stop { result in
            self.isExporting = false
            switch result {
            case .success(let url):
                self.lastRecording = url
                Log.write("Recording saved: \(url.path)")
                // Quit was requested mid-recording: leave at once, the tracks stay for later.
                if self.transcribeAfterRecording, self.activeEngine != nil, !(self.quitWhenIdle && self.testDuration == nil) {
                    self.transcribe(tracks: session.tracks, to: session.transcriptURL) { outcome in
                        // Keep the raw tracks if the transcription failed: it can be redone from them.
                        // A cancelled one is forgotten: the MP3 is saved, the tracks have no more use.
                        if case .failed = outcome { return }
                        if !keepTracks { session.removeTracks() }
                    }
                } else if !keepTracks, !self.transcribeAfterRecording {
                    session.removeTracks()
                }
            case .failure(let error):
                // The raw tracks are the only copy of the recording now: they stay.
                Log.write("Export failed: \(error.localizedDescription)")
                if !self.quitWhenIdle { self.showError("Couldn't save the recording", error) }
            }
            self.refreshStatusItem()
            self.quitIfRequested()
        }
    }

    // MARK: - Transcription

    /// Adds a recording to the transcription queue; `completion` gets how it ended.
    private func transcribe(
        tracks: [(url: URL, speaker: String?)], to output: URL,
        engine: TranscriptionEngine? = nil, language: TranscriptionLanguage? = nil,
        completion: @escaping (TranscriptionQueue.Outcome) -> Void
    ) {
        guard let engine = engine ?? activeEngine else {
            completion(.failed(TranscriptionError.engineUnavailable("No transcription engine is available")))
            quitIfRequested()
            return
        }
        transcriptions.add(.init(tracks: tracks, output: output, engine: engine, language: language ?? self.language) { [weak self] result in
            guard let self else { return }
            if case .saved(let url) = result { self.lastTranscript = url }
            completion(result)
            switch result {
            case .saved, .cancelled:
                break
            case .failed(let error):
                if !self.quitWhenIdle { self.showError("Couldn't transcribe \(output.deletingPathExtension().lastPathComponent)", error) }
            }
            self.refreshStatusItem()
            self.quitIfRequested()
        })
    }

    // MARK: - Status item

    private func refreshStatusItem() {
        guard let button = statusItem.button else { return }
        // The icon itself never changes shape: recording turns it red, background work adds a badge.
        var symbol = "record.circle"
        var tint: NSColor?
        var title = ""
        if let session {
            let muted = session.hasMicrophone && session.isMicrophoneMuted
            symbol = session.isPaused ? "pause.circle.fill" : muted ? "mic.slash.circle.fill" : "record.circle.fill"
            tint = session.isPaused ? .systemOrange : .systemRed
            controls.elapsed = session.elapsed
            controls.isPaused = session.isPaused
            controls.hasMicrophone = session.hasMicrophone
            controls.isMicrophoneMuted = session.isMicrophoneMuted
            title = " " + controls.time
        } else if let whisperDownloadStatus {
            title = " Whisper: \(whisperDownloadStatus)"
        }
        // While a meeting is on (or being recorded) the meeting app needs the Mac for the camera.
        transcriptions.setGentle(session != nil || meetingDetector?.current != nil
            || CommandLine.arguments.contains("--gentle"))

        var badge: StatusIcon.Badge?
        if isTranscribing {
            badge = transcriptions.isPaused ? .transcriptionPaused : .transcribing
        } else if isExporting || whisperDownloadStatus != nil {
            badge = .saving
        }

        // The settings window follows the same state.
        if settings.whisperStatus != whisperDownloadStatus { settings.whisperStatus = whisperDownloadStatus }
        let downloaded = WhisperModel.shared.isDownloaded
        if settings.whisperDownloaded != downloaded { settings.whisperDownloaded = downloaded }
        if settings.isTranscribing != isTranscribing { settings.isTranscribing = isTranscribing }

        button.image = StatusIcon.image(symbol: symbol, tint: tint, badge: badge)
        button.imagePosition = .imageLeading
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.title = title
    }

    private func showError(_ title: String, _ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }
}
