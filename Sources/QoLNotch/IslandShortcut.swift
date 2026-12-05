import AppKit
import Carbon.HIToolbox

/// The saved system-wide shortcut and the island tab it opens.
struct IslandShortcut: Equatable {
    static let enabledKey = "islandShortcutEnabled"
    static let keyCodeKey = "islandShortcutKeyCode"
    static let modifiersKey = "islandShortcutModifiers"
    static let labelKey = "islandShortcutLabel"
    static let tabKey = "islandShortcutTab"

    var enabled: Bool
    var keyCode: UInt32
    var modifiers: UInt32
    var label: String
    var tab: IslandTab

    static let `default` = IslandShortcut(
        enabled: true,
        keyCode: UInt32(kVK_Space),
        modifiers: UInt32(controlKey | optionKey),
        label: "Space",
        tab: .home
    )

    init(enabled: Bool, keyCode: UInt32, modifiers: UInt32, label: String, tab: IslandTab) {
        self.enabled = enabled
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.label = label
        self.tab = tab
    }

    init(defaults: UserDefaults = .standard) {
        let savedCode = defaults.object(forKey: Self.keyCodeKey) as? Int
        let savedModifiers = defaults.object(forKey: Self.modifiersKey) as? Int
        let savedTab = defaults.string(forKey: Self.tabKey).flatMap(IslandTab.init(rawValue:))
        self.init(
            enabled: defaults.object(forKey: Self.enabledKey) as? Bool ?? Self.default.enabled,
            keyCode: savedCode.map(UInt32.init) ?? Self.default.keyCode,
            modifiers: savedModifiers.map(UInt32.init) ?? Self.default.modifiers,
            label: defaults.string(forKey: Self.labelKey) ?? Self.default.label,
            tab: savedTab ?? Self.default.tab
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: Self.enabledKey)
        defaults.set(Int(keyCode), forKey: Self.keyCodeKey)
        defaults.set(Int(modifiers), forKey: Self.modifiersKey)
        defaults.set(label, forKey: Self.labelKey)
        defaults.set(tab.rawValue, forKey: Self.tabKey)
    }

    var display: String {
        var parts: [String] = []
        if modifiers & UInt32(controlKey) != 0 { parts.append("⌃") }
        if modifiers & UInt32(optionKey) != 0 { parts.append("⌥") }
        if modifiers & UInt32(shiftKey) != 0 { parts.append("⇧") }
        if modifiers & UInt32(cmdKey) != 0 { parts.append("⌘") }
        parts.append(label)
        return parts.joined()
    }

    /// A global hotkey needs a real modifier so ordinary typing is never captured.
    var hasRequiredModifier: Bool {
        modifiers & (UInt32(cmdKey) | UInt32(controlKey) | UInt32(optionKey)) != 0
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var carbon: UInt32 = 0
        if flags.contains(.control) { carbon |= UInt32(controlKey) }
        if flags.contains(.option) { carbon |= UInt32(optionKey) }
        if flags.contains(.shift) { carbon |= UInt32(shiftKey) }
        if flags.contains(.command) { carbon |= UInt32(cmdKey) }
        return carbon
    }

    static func keyLabel(for event: NSEvent) -> String {
        switch event.keyCode {
        case UInt16(kVK_Space): return "Space"
        case UInt16(kVK_Return): return "Return"
        case UInt16(kVK_Tab): return "Tab"
        case UInt16(kVK_LeftArrow): return "←"
        case UInt16(kVK_RightArrow): return "→"
        case UInt16(kVK_UpArrow): return "↑"
        case UInt16(kVK_DownArrow): return "↓"
        case UInt16(kVK_F1): return "F1"
        case UInt16(kVK_F2): return "F2"
        case UInt16(kVK_F3): return "F3"
        case UInt16(kVK_F4): return "F4"
        case UInt16(kVK_F5): return "F5"
        case UInt16(kVK_F6): return "F6"
        case UInt16(kVK_F7): return "F7"
        case UInt16(kVK_F8): return "F8"
        case UInt16(kVK_F9): return "F9"
        case UInt16(kVK_F10): return "F10"
        case UInt16(kVK_F11): return "F11"
        case UInt16(kVK_F12): return "F12"
        default:
            let characters = event.charactersIgnoringModifiers?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return characters.isEmpty ? "Key \(event.keyCode)" : characters.uppercased()
        }
    }
}

/// Registers one Carbon hotkey. Carbon captures the combination outside this app without
/// requiring Accessibility permission or adding a third-party dependency.
final class GlobalIslandShortcut: NSObject, ObservableObject {
    static let shared = GlobalIslandShortcut()

    @Published private(set) var errorMessage: String?
    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    func start() {
        installEventHandlerIfNeeded()
        reload()
    }

    func reload() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }

        let shortcut = IslandShortcut()
        guard shortcut.enabled, shortcut.hasRequiredModifier else {
            errorMessage = nil
            return
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x514F4C48), id: 1) // "QOLH"
        let status = RegisterEventHotKey(
            shortcut.keyCode,
            shortcut.modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status == noErr {
            errorMessage = nil
        } else {
            hotKeyRef = nil
            errorMessage = "macOS could not register this shortcut (error \(status)). Choose another combination."
        }
    }

    fileprivate func openConfiguredTab() {
        let tab = IslandShortcut().tab
        DispatchQueue.main.async { IslandState.shared.open(tab) }
    }

    private func installEventHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )
        let handler: EventHandlerUPP = { _, _, _ in
            GlobalIslandShortcut.shared.openConfiguredTab()
            return noErr
        }
        InstallEventHandler(
            GetApplicationEventTarget(),
            handler,
            1,
            &eventType,
            nil,
            &handlerRef
        )
    }
}
