import AppKit
import Carbon.HIToolbox

/// A key with modifiers, as the user set it in the settings.
struct Shortcut: Equatable {
    var keyCode: Int
    /// Carbon modifier flags (`cmdKey | optionKey | controlKey | shiftKey`).
    var modifiers: Int
    /// How the key itself is shown: "R", "F5", "␣".
    var label: String

    /// "⌃⌥⌘R", in the order macOS uses.
    var display: String {
        var text = ""
        if modifiers & controlKey != 0 { text += "⌃" }
        if modifiers & optionKey != 0 { text += "⌥" }
        if modifiers & shiftKey != 0 { text += "⇧" }
        if modifiers & cmdKey != 0 { text += "⌘" }
        return text + label
    }

    var menuModifiers: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers & controlKey != 0 { flags.insert(.control) }
        if modifiers & optionKey != 0 { flags.insert(.option) }
        if modifiers & shiftKey != 0 { flags.insert(.shift) }
        if modifiers & cmdKey != 0 { flags.insert(.command) }
        return flags
    }

    private static let specialKeys: [Int: String] = [
        kVK_Space: "␣", kVK_Return: "↩", kVK_Tab: "⇥",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
    ]

    init(keyCode: Int, modifiers: Int, label: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
    }

    /// From a key press; nil unless it has ⌘, ⌃ or ⌥ (a global shortcut on a bare key would
    /// swallow ordinary typing), function keys excepted.
    init?(event: NSEvent) {
        let flags = event.modifierFlags
        var modifiers = 0
        if flags.contains(.control) { modifiers |= controlKey }
        if flags.contains(.option) { modifiers |= optionKey }
        if flags.contains(.shift) { modifiers |= shiftKey }
        if flags.contains(.command) { modifiers |= cmdKey }
        let keyCode = Int(event.keyCode)
        let special = Self.specialKeys[keyCode]
        let isFunctionKey = special?.hasPrefix("F") == true
        guard modifiers & (cmdKey | controlKey | optionKey) != 0 || isFunctionKey else { return nil }
        guard let label = special ?? event.charactersIgnoringModifiers?.uppercased(), !label.isEmpty else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers, label: label)
    }
}

/// What a global shortcut can do.
enum ShortcutAction: String, CaseIterable {
    case record
    case pause
    case microphone

    var title: String {
        switch self {
        case .record: return "Начать и остановить запись"
        case .pause: return "Пауза и продолжение"
        case .microphone: return "Мой микрофон в записи"
        }
    }

    private var standard: Shortcut {
        let modifiers = controlKey | optionKey | cmdKey
        switch self {
        case .record: return Shortcut(keyCode: kVK_ANSI_R, modifiers: modifiers, label: "R")
        case .pause: return Shortcut(keyCode: kVK_ANSI_P, modifiers: modifiers, label: "P")
        case .microphone: return Shortcut(keyCode: kVK_ANSI_M, modifiers: modifiers, label: "M")
        }
    }

    private var defaultsKey: String { "shortcut.\(rawValue)" }

    /// nil when the user removed the shortcut.
    var shortcut: Shortcut? {
        get {
            guard let saved = UserDefaults.standard.dictionary(forKey: defaultsKey) else { return standard }
            guard let keyCode = saved["keyCode"] as? Int, let modifiers = saved["modifiers"] as? Int,
                  let label = saved["label"] as? String else { return nil }
            return Shortcut(keyCode: keyCode, modifiers: modifiers, label: label)
        }
        nonmutating set {
            let saved: [String: Any] = newValue.map { ["keyCode": $0.keyCode, "modifiers": $0.modifiers, "label": $0.label] } ?? [:]
            UserDefaults.standard.set(saved, forKey: defaultsKey)
        }
    }
}

/// Global hotkeys through the Carbon hotkey API (needs no Accessibility permission).
final class HotKeys {
    static let shared = HotKeys()

    private var handlers: [ShortcutAction: () -> Void] = [:]
    private var registered: [UInt32: ShortcutAction] = [:]
    private var references: [EventHotKeyRef] = []

    private init() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var hotKeyID = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &hotKeyID)
            let hotKeys = HotKeys.shared
            if let action = hotKeys.registered[hotKeyID.id] { hotKeys.handlers[action]?() }
            return noErr
        }, 1, &spec, nil, nil)
    }

    func setHandler(for action: ShortcutAction, _ handler: @escaping () -> Void) {
        handlers[action] = handler
    }

    /// Turns every shortcut off, e.g. while the user is pressing a new one in the settings.
    func suspend() {
        references.forEach { UnregisterEventHotKey($0) }
        references = []
        registered = [:]
    }

    /// Registers the shortcuts as currently saved.
    func reload() {
        suspend()
        for (index, action) in ShortcutAction.allCases.enumerated() {
            guard let shortcut = action.shortcut else { continue }
            let id = UInt32(index + 1)
            var reference: EventHotKeyRef?
            let status = RegisterEventHotKey(
                UInt32(shortcut.keyCode), UInt32(shortcut.modifiers), EventHotKeyID(signature: 0x524D_4554, id: id),
                GetApplicationEventTarget(), 0, &reference)
            guard status == noErr, let reference else {
                Log.write("Shortcut \(shortcut.display) is taken by another app (status \(status))")
                continue
            }
            registered[id] = action
            references.append(reference)
        }
    }
}
