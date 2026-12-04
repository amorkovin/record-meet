import AppKit
import SwiftUI

/// The parts of the settings that live in the app rather than in the preferences file.
final class SettingsModel: ObservableObject {
    /// Non-nil while the Whisper model is being downloaded or prepared.
    @Published var whisperStatus: String?
    @Published var whisperDownloaded = false
    @Published var isTranscribing = false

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
        if window == nil {
            let tabs = SettingsTabs()
            tabs.tabStyle = .toolbar
            tabs.add("Основные", "gearshape", GeneralSettings())
            tabs.add("Запись", "waveform", RecordingSettings())
            tabs.add("Расшифровка", "text.bubble", TranscriptionSettings(model: model))
            tabs.add("Облачные сервисы", "cloud", CloudSettings())
            let window = NSWindow(contentViewController: tabs)
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.toolbarStyle = .preference
            window.isReleasedWhenClosed = false
            self.window = window
            self.tabs = tabs
            tabs.fitWindow(animated: false)
            window.center()
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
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

// MARK: - Основные

private struct GeneralSettings: View {
    @AppStorage(RecordingSession.folderKey) private var folder = ""
    @AppStorage("skipMeetingPrompt") private var skipMeetingPrompt = false

    var body: some View {
        Form {
            Section("Папка записей") {
                HStack {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: RecordingSession.folder.path))
                        .resizable().frame(width: 20, height: 20)
                    Text(displayPath).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Изменить…", action: chooseFolder)
                }
                if !folder.isEmpty {
                    Button("Вернуть стандартную папку") { folder = "" }
                }
            }

            Section {
                Toggle("Предлагать запись, когда начинается митинг", isOn: Binding(get: { !skipMeetingPrompt }, set: { skipMeetingPrompt = !$0 }))
                Text("Record Meet замечает звонки в Microsoft Teams, Zoom и Google Meet и спрашивает, записать ли их.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section("Сочетания клавиш") {
                ForEach(ShortcutAction.allCases, id: \.rawValue) { action in
                    LabeledContent(action.title) { ShortcutField(action: action) }
                }
                Text("Работают из любого приложения. Нажмите на сочетание, чтобы задать новое; Esc отменяет ввод.")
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
        panel.prompt = "Выбрать"
        panel.message = "Папка, в которую сохраняются записи и расшифровки"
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
                Text(isListening ? "Нажмите сочетание…" : shortcut?.display ?? "Не задано")
                    .frame(minWidth: 130)
            }
            Button(action: { save(nil) }) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless)
                .help("Убрать сочетание")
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

// MARK: - Запись

private struct RecordingSettings: View {
    @AppStorage("source") private var source = SystemAudioRecorder.Source.teams.rawValue
    @AppStorage("keepTracks") private var keepTracks = false

    var body: some View {
        Form {
            Section {
                Picker("Что записывать", selection: $source) {
                    Text("Только приложение митинга").tag(SystemAudioRecorder.Source.teams.rawValue)
                    Text("Весь звук компьютера").tag(SystemAudioRecorder.Source.allSystem.rawValue)
                }
                .pickerStyle(.radioGroup)
                Text("«Только приложение митинга» — звук Microsoft Teams, Zoom и браузера, в котором идёт митинг; музыка и уведомления других программ в запись не попадают. Изменение действует со следующей записи.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                Toggle("Сохранять отдельные дорожки", isOn: $keepTracks)
                Text("Рядом с записью остаются два файла: голоса участников и ваш микрофон.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Расшифровка

private struct TranscriptionSettings: View {
    @ObservedObject var model: SettingsModel
    @AppStorage("transcriptionEngine") private var engine = TranscriptionEngine.apple.rawValue
    @AppStorage("transcriptionLanguage") private var language = TranscriptionLanguage.auto.fixed.rawValue
    @AppStorage("skipTranscription") private var skipTranscription = false

    var body: some View {
        Form {
            Section {
                Toggle("Расшифровывать после записи", isOn: Binding(get: { !skipTranscription }, set: { skipTranscription = !$0 }))
                Picker("Движок", selection: $engine) {
                    ForEach(TranscriptionEngine.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
                if let selected = TranscriptionEngine(rawValue: engine), !isUsable(selected) {
                    Text("Сейчас недоступен: \(selected.unavailableReason). Пока это так, используется другой доступный движок.")
                        .font(.caption).foregroundStyle(.orange)
                }
                Picker("Язык митинга", selection: $language) {
                    ForEach(languages, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                }
            }
            // Apple's engine needs one fixed language: with it, "auto" is not offered.
            .onChange(of: engine) { _ in dropAutoLanguageForApple() }
            .onAppear(perform: dropAutoLanguageForApple)

            Section("Модель Whisper") {
                HStack {
                    if let status = model.whisperStatus {
                        ProgressView().controlSize(.small)
                        Text("Загрузка: \(status)")
                    } else if model.whisperDownloaded {
                        Label("Скачана", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Text("Не скачана (\(WhisperModel.sizeDescription))")
                    }
                    Spacer()
                    if model.whisperStatus == nil {
                        if model.whisperDownloaded {
                            Button("Удалить", action: model.deleteWhisper).disabled(model.isTranscribing)
                        } else {
                            Button("Скачать", action: model.downloadWhisper)
                        }
                    }
                }
                Text("Расшифровка на этом Mac без отправки записи в интернет; лучше встроенной для русского языка.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    Text(model.isTranscribing ? "Идёт расшифровка…" : "Расшифровать готовую запись")
                    Spacer()
                    Button("Выбрать аудиофайл…", action: model.transcribeFile).disabled(model.isTranscribing)
                }
            }
        }
        .formStyle(.grouped)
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
        engine == .whisper ? model.whisperDownloaded : Transcriber.isUsable(engine)
    }
}

// MARK: - Облачные сервисы

private struct CloudSettings: View {
    @State private var clickMonitor: Any?

    var body: some View {
        Form {
            ForEach(CloudProvider.allCases, id: \.rawValue) { provider in
                CloudProviderSection(provider: provider)
            }
            Section {
                Text("Запись отправляется на серверы выбранного сервиса и оплачивается по вашему ключу. Ключи хранятся в «Связке ключей». Claude в этом списке нет: его API принимает текст, изображения и PDF, но не звук.")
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
}

private struct CloudProviderSection: View {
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
    @State private var apiKey = ""
    /// The key as it is in the keychain; differs from `apiKey` while the field is being edited.
    @State private var savedKey = ""
    @State private var status = KeyStatus.none
    @State private var isRevealed = false
    @State private var loaded = false
    @State private var isLoading = false
    @FocusState private var isFocused: Bool
    @AppStorage private var model: String

    init(provider: CloudProvider) {
        self.provider = provider
        _model = AppStorage(wrappedValue: provider.defaultModel, provider.modelDefaultsKey)
    }

    var body: some View {
        Section(provider.title) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Ключ API")
                HStack(spacing: 8) {
                    Group {
                        if isRevealed {
                            TextField("Ключ API", text: $apiKey, prompt: Text("Вставьте ключ"))
                        } else {
                            SecureField("Ключ API", text: $apiKey, prompt: Text("Вставьте ключ"))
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
                    .help(isRevealed ? "Скрыть ключ" : "Показать ключ")
                }
                statusLine
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Модель")
                HStack(spacing: 8) {
                    // Free text on purpose: any model name works, the menu only saves typing.
                    TextField("Модель", text: $model, prompt: Text(provider.defaultModel))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                    Menu("Выбрать") {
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
        // The keychain is read when this tab is first shown, not when the window opens:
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
    }

    @ViewBuilder
    private var statusLine: some View {
        let edited = apiKey.trimmingCharacters(in: .whitespacesAndNewlines) != savedKey
        HStack(spacing: 5) {
            if edited {
                Image(systemName: "pencil.circle").foregroundStyle(.secondary)
                Text("Не сохранено — нажмите Enter или кликните вне поля").foregroundStyle(.secondary)
            } else {
                switch status {
                case .none:
                    Text("Ключ не задан").foregroundStyle(.secondary)
                case .saved:
                    Image(systemName: "checkmark.circle").foregroundStyle(.secondary)
                    Text("Ключ сохранён").foregroundStyle(.secondary)
                case .loading:
                    ProgressView().controlSize(.mini)
                    Text("Читаю ключ из «Связки ключей»…").foregroundStyle(.secondary)
                case .unreadable:
                    Image(systemName: "lock.fill").foregroundStyle(.orange)
                    Text("Ключ сохранён, но «Связка ключей» не дала его прочитать. Введите ключ заново или откройте вкладку ещё раз.").foregroundStyle(.orange)
                case .checking:
                    ProgressView().controlSize(.mini)
                    Text("Ключ сохранён, проверяю…").foregroundStyle(.secondary)
                case .valid:
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Ключ сохранён и принят сервисом").foregroundStyle(.green)
                case .invalid(let reason):
                    Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                    Text("Ключ сохранён, но \(provider.title) его не принимает: \(reason)").foregroundStyle(.red)
                case .unverified(let reason):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text("Ключ сохранён; проверить не удалось: \(reason)").foregroundStyle(.orange)
                case .removed:
                    Image(systemName: "trash").foregroundStyle(.secondary)
                    Text("Ключ удалён").foregroundStyle(.secondary)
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
    static func skipKeychain() { CloudProviderSection.skipKeychain = true }
}
