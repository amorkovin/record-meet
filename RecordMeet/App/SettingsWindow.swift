import AppKit
import SwiftUI

/// The parts of the settings that live in the app rather than in the preferences file.
final class SettingsModel: ObservableObject {
    /// Non-nil while the Whisper model is being downloaded or prepared.
    @Published var whisperStatus: String?
    @Published var whisperDownloaded = false
    @Published var isTranscribing = false
    /// Why a cloud service cannot be chosen as the engine ("no API key", "key rejected"), by
    /// provider; no entry when its key is saved and the service has not rejected it.
    @Published var cloudProblems: [String: String] = Dictionary(
        uniqueKeysWithValues: CloudProvider.allCases.filter { !$0.hasAPIKey }.map { ($0.rawValue, "no API key") })

    var downloadWhisper: () -> Void = {}
    var deleteWhisper: () -> Void = {}
    var transcribeFile: () -> Void = {}
}

/// A standard macOS settings window: a toolbar of tabs, the window sized to the tab.
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private(set) var window: NSWindow?
    private var tabs: SettingsTabs?

    func show(_ model: SettingsModel) {
        prepare(model)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// Builds the window without putting it on screen.
    func prepare(_ model: SettingsModel) {
        guard window == nil else { return }
        let tabs = SettingsTabs()
        tabs.tabStyle = .toolbar
        tabs.add("General", "gearshape", GeneralSettings())
        tabs.add("Recording", "waveform", RecordingSettings())
        tabs.add("Transcription", "text.bubble", TranscriptionSettings(model: model))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        self.window = window
        self.tabs = tabs
        tabs.fitWindow(animated: false)
        window.center()
    }

    /// macOS takes the focus away for its keychain password dialog and does not give it back to
    /// an app without a Dock icon: the window ends up behind everything else.
    func bringToFront() {
        guard let window, window.isVisible else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    /// Development aid: switch to a tab by index.
    func select(tab index: Int) {
        tabs?.selectedTabViewItemIndex = index
        tabs?.fitWindow(animated: false)
    }
}

private final class SettingsTabs: NSTabViewController {
    func add<Content: View>(_ title: String, _ symbol: String, _ content: Content) {
        let controller = NSHostingController(rootView: content.frame(width: 540).fixedSize(horizontal: false, vertical: true))
        // The window takes its title from the selected tab's controller.
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        addTabViewItem(item)
    }

    override func tabView(_ tabView: NSTabView, didSelect tabViewItem: NSTabViewItem?) {
        super.tabView(tabView, didSelect: tabViewItem)
        fitWindow(animated: true)
    }

    /// Resizes the window to the selected tab, keeping its top edge in place.
    func fitWindow(animated: Bool) {
        guard let window = view.window, selectedTabViewItemIndex >= 0 else { return }
        let item = tabViewItems[selectedTabViewItemIndex]
        guard let content = item.view else { return }
        window.title = item.label
        let size = content.fittingSize
        var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true, animate: animated)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @AppStorage(RecordingSession.folderKey) private var folder = ""
    @AppStorage("skipMeetingPrompt") private var skipMeetingPrompt = false

    var body: some View {
        Form {
            Section("Recordings Folder") {
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: RecordingSession.folder.path))
                        .resizable().frame(width: 20, height: 20)
                    Text(displayPath).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Change…", action: chooseFolder)
                }
                if !folder.isEmpty {
                    Button("Restore Default Folder") { folder = "" }
                }
            }

            Section {
                Toggle("Offer to record when a meeting starts", isOn: Binding(get: { !skipMeetingPrompt }, set: { skipMeetingPrompt = !$0 }))
                Text("Record Meet notices calls in Microsoft Teams, Zoom, Slack, and Google Meet and asks whether to record them.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Keyboard Shortcuts") {
                ForEach(ShortcutAction.allCases, id: \.rawValue) { action in
                    LabeledContent(action.title) { ShortcutField(action: action) }
                }
                Text("They work from any app. Click a shortcut to set a new one; Esc cancels.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var displayPath: String {
        // `folder` is read so the row follows the setting.
        _ = folder
        return (RecordingSession.folder.path as NSString).abbreviatingWithTildeInPath
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = RecordingSession.folder
        panel.prompt = "Choose"
        panel.message = "The folder where recordings and transcripts are saved"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folder = url.path
    }
}

/// Shows a shortcut; a click starts listening for a new one.
private struct ShortcutField: View {
    let action: ShortcutAction
    @State private var shortcut: Shortcut?
    @State private var isListening = false
    @State private var monitor: Any?

    init(action: ShortcutAction) {
        self.action = action
        _shortcut = State(initialValue: action.shortcut)
    }

    var body: some View {
        HStack(spacing: 6) {
            Button(action: { isListening ? stop() : listen() }) {
                Text(isListening ? "Press a shortcut…" : shortcut?.display ?? "Not set")
                    .frame(minWidth: 130)
            }
            Button(action: { save(nil) }) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .help("Remove shortcut")
                .opacity(shortcut == nil || isListening ? 0 : 1)
        }
        .onDisappear { if isListening { stop() } }
        .onReceive(NotificationCenter.default.publisher(for: .shortcutsChanged)) { _ in shortcut = action.shortcut }
    }

    private func listen() {
        isListening = true
        // The current shortcuts must not fire while a new one is being pressed.
        HotKeys.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {  // Esc
                stop()
            } else if let pressed = Shortcut(event: event) {
                save(pressed)
            } else {
                NSSound.beep()
            }
            return nil
        }
    }

    private func save(_ value: Shortcut?) {
        // One shortcut cannot do two things: the other action loses it.
        if let value {
            for other in ShortcutAction.allCases where other != action && other.shortcut == value { other.shortcut = nil }
        }
        action.shortcut = value
        stop()
        NotificationCenter.default.post(name: .shortcutsChanged, object: nil)
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isListening = false
        HotKeys.shared.reload()
    }
}

extension Notification.Name {
    static let shortcutsChanged = Notification.Name("RecordMeetShortcutsChanged")
}

// MARK: - Recording

private struct RecordingSettings: View {
    @AppStorage("source") private var source = SystemAudioRecorder.Source.teams.rawValue
    @AppStorage("keepTracks") private var keepTracks = false

    var body: some View {
        Form {
            Section {
                Picker("What to record", selection: $source) {
                    Text("Meeting app only").tag(SystemAudioRecorder.Source.teams.rawValue)
                    Text("All computer audio").tag(SystemAudioRecorder.Source.allSystem.rawValue)
                }
                .pickerStyle(.radioGroup)
                Text("“Meeting app only” captures audio from Microsoft Teams, Zoom, Slack, and the browser running the meeting; music and notifications from other apps stay out of the recording. The change takes effect with the next recording.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Keep separate tracks", isOn: $keepTracks)
                Text("Two extra files are kept next to the recording: the participants' voices and your microphone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Transcription

private struct TranscriptionSettings: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("transcriptionEngine") private var engine = TranscriptionEngine.apple.rawValue
    @AppStorage("transcriptionLanguage") private var language = TranscriptionLanguage.auto.fixed.rawValue
    @AppStorage("skipTranscription") private var skipTranscription = false
    @State private var clickMonitor: Any?

    var body: some View {
        Form {
            Section {
                Toggle("Transcribe after recording", isOn: Binding(get: { !skipTranscription }, set: { skipTranscription = !$0 }))
                Picker("Engine", selection: $engine) {
                    ForEach(TranscriptionEngine.allCases, id: \.rawValue) { option in
                        // A cloud service without a working key cannot be chosen; the item says why.
                        let problem = option.cloudProvider.flatMap { model.cloudProblems[$0.rawValue] }
                        Text(problem.map { "\(option.title) — \($0)" } ?? option.title)
                            .tag(option.rawValue)
                            .disabled(problem != nil && option.rawValue != engine)
                    }
                }
                if let selected = TranscriptionEngine(rawValue: engine), !isUsable(selected) {
                    Text("Currently unavailable: \(selected.unavailableReason). Until that changes, another available engine is used.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Picker("Meeting language", selection: $language) {
                    ForEach(languages, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
            }
            // Apple's engine needs one fixed language: with it, "auto" is not offered.
            .onChange(of: engine) { _ in dropAutoLanguageForApple() }
            .onAppear(perform: dropAutoLanguageForApple)

            Section("Whisper Model") {
                HStack {
                    if let status = model.whisperStatus {
                        ProgressView().controlSize(.small)
                        Text(status.prefix(1).uppercased() + status.dropFirst())
                    } else if model.whisperDownloaded {
                        Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Text("Not downloaded (\(WhisperModel.sizeDescription))")
                    }
                    Spacer()
                    if model.whisperStatus == nil {
                        if model.whisperDownloaded {
                            Button("Delete", action: model.deleteWhisper).disabled(model.isTranscribing)
                        } else {
                            Button("Download", action: model.downloadWhisper)
                        }
                    }
                }
                Text("Transcription on this Mac without sending the recording to the internet; better than the built-in engine for Russian.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text(model.isTranscribing ? "Transcribing…" : "Transcribe an existing recording")
                    Spacer()
                    // Another file joins the queue behind the one being transcribed.
                    Button("Choose Audio File…", action: model.transcribeFile)
                }
            }

            Section("Cloud Services") {
                ForEach(CloudProvider.allCases, id: \.rawValue) { provider in
                    CloudProviderRows(provider: provider) { model.cloudProblems[provider.rawValue] = $0 }
                }
                Text("The recording is sent to the selected service's servers and billed to your key. Keys are stored in Keychain. Claude is not on this list: its API accepts text, images, and PDFs, but not audio.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            // A click anywhere outside a text field ends editing, which saves the key.
            guard clickMonitor == nil else { return }
            clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                if let window = event.window, window === SettingsWindowController.shared.window,
                   window.firstResponder is NSTextView {
                    let hit = window.contentView?.superview?.hitTest(event.locationInWindow)
                    if !(hit is NSTextView), !(hit is NSTextField) { window.makeFirstResponder(nil) }
                }
                return event
            }
        }
        .onDisappear {
            if let clickMonitor { NSEvent.removeMonitor(clickMonitor) }
            clickMonitor = nil
        }
    }

    private var languages: [TranscriptionLanguage] {
        engine == TranscriptionEngine.apple.rawValue ? TranscriptionLanguage.allCases.filter { $0 != .auto } : TranscriptionLanguage.allCases
    }

    private func dropAutoLanguageForApple() {
        if engine == TranscriptionEngine.apple.rawValue, language == TranscriptionLanguage.auto.rawValue {
            language = TranscriptionLanguage.auto.fixed.rawValue
        }
    }

    private func isUsable(_ engine: TranscriptionEngine) -> Bool {
        // The model is read so the warning follows a download or a deletion.
        if let provider = engine.cloudProvider { return model.cloudProblems[provider.rawValue] == nil }
        return engine == .whisper ? model.whisperDownloaded : Transcriber.isUsable(engine)
    }
}

// MARK: - Cloud services, a section of the Transcription tab

/// One service: its name, the API key and the model, as one row of the section.
private struct CloudProviderRows: View {
    /// Development aid: draw the tab without reading the keychain.
    static var skipKeychain = false

    private enum KeyStatus {
        case none
        case saved
        case loading
        case unreadable
        case checking
        case valid
        case invalid(String)
        case unverified(String)
        case removed
    }

    let provider: CloudProvider
    /// Told why the service cannot be used as the engine, or nil when it can.
    let onProblem: (String?) -> Void
    @State private var apiKey = ""
    /// The key as it is in the keychain; differs from `apiKey` while the field is being edited.
    @State private var savedKey = ""
    @State private var status = KeyStatus.none
    @State private var isRevealed = false
    @State private var loaded = false
    @State private var isLoading = false
    @FocusState private var isFocused: Bool
    @AppStorage private var model: String

    init(provider: CloudProvider, onProblem: @escaping (String?) -> Void) {
        self.provider = provider
        self.onProblem = onProblem
        _model = AppStorage(wrappedValue: provider.defaultModel, provider.modelDefaultsKey)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(provider.title).font(.headline)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("API Key").frame(width: 60, alignment: .leading)
                    Group {
                        if isRevealed {
                            TextField("API Key", text: $apiKey, prompt: Text("Paste the key"))
                        } else {
                            SecureField("API Key", text: $apiKey, prompt: Text("Paste the key"))
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .font(.body.monospaced())
                    .focused($isFocused)
                    .onSubmit {
                        commit()
                        isFocused = false
                    }
                    .disabled(isLoading)
                    Button(action: { isRevealed.toggle() }) {
                        Image(systemName: isRevealed ? "eye.slash" : "eye").frame(width: 22, height: 18)
                    }
                    .buttonStyle(.borderless)
                    .help(isRevealed ? "Hide key" : "Show key")
                }
                statusLine.padding(.leading, 68)
            }
            HStack(spacing: 8) {
                Text("Model").frame(width: 60, alignment: .leading)
                Group {
                    // Free text on purpose: any model name works, the menu only saves typing.
                    TextField("Model", text: $model, prompt: Text(provider.defaultModel))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                    Menu("Choose") {
                        ForEach(provider.presetModels, id: \.self) { name in
                            Button(name) { model = name }
                        }
                    }
                    .fixedSize()
                }
            }
        }
        .onChange(of: isFocused) { focused in
            if focused {
                selectAll()
            } else {
                commit()
            }
        }
        // The keychain is read when the Transcription tab is first shown, not when the window opens:
        // macOS may ask for a password at that moment.
        .onAppear {
            guard !loaded else { return }
            loaded = true
            guard provider.hasAPIKey else { return }
            status = .saved
            guard !Self.skipKeychain else { return }
            // Off the main thread: macOS may show a password dialog here, and the window must
            // stay alive behind it instead of freezing in the middle of a tab switch.
            status = .loading
            isLoading = true
            let started = Date()
            let provider = self.provider
            DispatchQueue.global(qos: .userInitiated).async {
                let key = provider.apiKey
                DispatchQueue.main.async {
                    isLoading = false
                    // A slow answer means the password dialog was up and took the focus with it.
                    if Date().timeIntervalSince(started) > 0.5 { SettingsWindowController.shared.bringToFront() }
                    guard let key else {
                        status = .unreadable
                        return
                    }
                    apiKey = key
                    savedKey = key
                    verify(key)
                }
            }
        }
        .onDisappear(perform: commit)
        .onChange(of: problem, perform: onProblem)
    }

    private var problem: String? {
        switch status {
        case .none, .removed: return "no API key"
        case .invalid: return "key rejected"
        default: return nil
        }
    }

    @ViewBuilder
    private var statusLine: some View {
        let edited = apiKey.trimmingCharacters(in: .whitespacesAndNewlines) != savedKey
        HStack(spacing: 5) {
            if edited {
                Image(systemName: "pencil.circle").foregroundStyle(.secondary)
                Text("Not saved — press Enter or click outside the field").foregroundStyle(.secondary)
            } else {
                switch status {
                case .none:
                    Text("No key set").foregroundStyle(.secondary)
                case .saved:
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                    Text("Key saved").foregroundStyle(.secondary)
                case .loading:
                    ProgressView().controlSize(.mini)
                    Text("Reading the key from Keychain…").foregroundStyle(.secondary)
                case .unreadable:
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    Text("The key is saved, but Keychain wouldn't let it be read. Enter the key again or reopen this tab.").foregroundStyle(.orange)
                case .checking:
                    ProgressView().controlSize(.mini)
                    Text("Key saved, checking…").foregroundStyle(.secondary)
                case .valid:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Key saved and accepted by the service").foregroundStyle(.green)
                case .invalid(let reason):
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    Text("Key saved, but \(provider.title) rejects it: \(reason)").foregroundStyle(.red)
                case .unverified(let reason):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Key saved; couldn't verify it: \(reason)").foregroundStyle(.orange)
                case .removed:
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text("Key removed").foregroundStyle(.secondary)
                }
            }
        }
        .font(.caption)
        .lineLimit(2)
        .frame(minHeight: 16, alignment: .leading)
    }

    /// Saves the field if it changed since the last save, then asks the service about the key.
    private func commit() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard loaded, !isLoading, key != savedKey else { return }
        provider.setAPIKey(key)
        savedKey = key
        apiKey = key
        if key.isEmpty {
            status = .removed
        } else {
            verify(key)
        }
    }

    private func verify(_ key: String) {
        status = .checking
        Task { @MainActor in
            let result = await provider.verify(apiKey: key)
            // The key may have been edited again while the request was on its way.
            guard key == savedKey else { return }
            switch result {
            case .valid: status = .valid
            case .invalid(let reason): status = .invalid(reason)
            case .unknown(let reason): status = .unverified(reason)
            }
        }
    }

    /// A click into the field selects the whole key, so typing or Delete replaces all of it.
    private func selectAll() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard isFocused, let editor = SettingsWindowController.shared.window?.firstResponder as? NSTextView else { return }
            editor.selectAll(nil)
        }
    }
}

/// Development aid for the settings preview.
enum SettingsPreview {
    static func skipKeychain() { CloudProviderRows.skipKeychain = true }
}
