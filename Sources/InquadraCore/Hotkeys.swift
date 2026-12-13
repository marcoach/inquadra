import Foundation

/// Global-shortcut actions, in the same order as the Windows tray menu / settings window.
public enum HotkeyAction: String, CaseIterable, Codable, Sendable {
    case area, window, fullscreen, scrolling, ocr, library

    public var label: String {
        switch self {
        case .area: return "Cattura Area"
        case .window: return "Cattura Finestra"
        case .fullscreen: return "Cattura Schermo intero"
        case .scrolling: return "Cattura Scorrimento"
        case .ocr: return "Estrai testo (OCR)"
        case .library: return "Apri libreria"
        }
    }

    /// The capture mode triggered by this action, or nil for OCR / library.
    public var captureMode: CaptureMode? {
        switch self {
        case .area: return .area
        case .window: return .window
        case .fullscreen: return .fullScreen
        case .scrolling: return .scrolling
        case .ocr, .library: return nil
        }
    }
}

/// A global-hotkey combination stored as Carbon values (virtual key code + modifier mask), plus the
/// key's printable label captured when it was recorded (layout-dependent, so it is stored, not derived).
public struct HotkeyCombo: Codable, Hashable, Sendable {
    // Carbon modifier masks (Carbon.HIToolbox `cmdKey`, `shiftKey`, `optionKey`, `controlKey`).
    public static let command: UInt32 = 0x0100
    public static let shift: UInt32 = 0x0200
    public static let option: UInt32 = 0x0800
    public static let control: UInt32 = 0x1000
    public static let allModifiers: UInt32 = command | shift | option | control

    public var keyCode: UInt32
    public var modifiers: UInt32
    /// Printable key label, e.g. "S", "4", "F5", "Spazio".
    public var key: String

    public init(keyCode: UInt32, modifiers: UInt32, key: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers & HotkeyCombo.allModifiers
        self.key = key
    }

    /// Identity of the combination as seen by the system (label is not part of it).
    public static func == (a: HotkeyCombo, b: HotkeyCombo) -> Bool {
        a.keyCode == b.keyCode && a.modifiers == b.modifiers
    }
    public func hash(into h: inout Hasher) { h.combine(keyCode); h.combine(modifiers) }

    /// macOS-style label, modifiers in ⌃⌥⇧⌘ order, e.g. "⌃⇧4".
    public var displayString: String {
        var s = ""
        if modifiers & HotkeyCombo.control != 0 { s += "⌃" }
        if modifiers & HotkeyCombo.option != 0 { s += "⌥" }
        if modifiers & HotkeyCombo.shift != 0 { s += "⇧" }
        if modifiers & HotkeyCombo.command != 0 { s += "⌘" }
        return s + key
    }

    /// Function keys (F1–F20) may be used without modifiers.
    public static let functionKeyCodes: Set<UInt32> = [
        0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F, // F1–F12
        0x69, 0x6B, 0x71, 0x6A, 0x40, 0x4F, 0x50, 0x5A,                         // F13–F20
    ]

    /// A global hotkey needs ⌘, ⌃ or ⌥ (Shift alone or no modifier would hijack normal typing),
    /// except for function keys.
    public var isValidGlobalHotkey: Bool {
        if key.isEmpty { return false }
        if HotkeyCombo.functionKeyCodes.contains(keyCode) { return true }
        return modifiers & (HotkeyCombo.command | HotkeyCombo.control | HotkeyCombo.option) != 0
    }

    /// Single lowercase character for an NSMenuItem key equivalent ("" if the key has no simple one).
    public var menuKeyEquivalent: String {
        key.count == 1 ? key.lowercased() : ""
    }
}

/// The user's hotkey bindings: one combo per action, persisted in UserDefaults as JSON.
public struct HotkeySettings: Equatable, Sendable {
    public static let defaultsKey = "hotkeys.v1"

    public var combos: [HotkeyAction: HotkeyCombo]

    public init(combos: [HotkeyAction: HotkeyCombo] = HotkeySettings.defaults) {
        var c = combos
        for a in HotkeyAction.allCases where c[a] == nil { c[a] = HotkeySettings.defaults[a] }
        self.combos = c
    }

    /// Defaults (Carbon kVK codes): ⇧⌘S area, ⌃⇧2 window, ⌃⇧3 full screen, ⌃⇧4 scrolling, ⌃⇧5 OCR, ⌃⇧L library.
    public static let defaults: [HotkeyAction: HotkeyCombo] = {
        let cs = HotkeyCombo.control | HotkeyCombo.shift
        return [
            .area: HotkeyCombo(keyCode: 0x01, modifiers: HotkeyCombo.command | HotkeyCombo.shift, key: "S"),
            .window: HotkeyCombo(keyCode: 0x13, modifiers: cs, key: "2"),
            .fullscreen: HotkeyCombo(keyCode: 0x14, modifiers: cs, key: "3"),
            .scrolling: HotkeyCombo(keyCode: 0x15, modifiers: cs, key: "4"),
            .ocr: HotkeyCombo(keyCode: 0x17, modifiers: cs, key: "5"),
            .library: HotkeyCombo(keyCode: 0x25, modifiers: cs, key: "L"),
        ]
    }()

    public subscript(action: HotkeyAction) -> HotkeyCombo {
        get { combos[action] ?? HotkeySettings.defaults[action]! }
        set { combos[action] = newValue }
    }

    /// Pairs of actions bound to the same combination (in action order), empty if none.
    public func duplicates() -> [(HotkeyAction, HotkeyAction)] {
        var seen: [HotkeyCombo: HotkeyAction] = [:]
        var dups: [(HotkeyAction, HotkeyAction)] = []
        for a in HotkeyAction.allCases {
            let c = self[a]
            if let other = seen[c] { dups.append((other, a)) } else { seen[c] = a }
        }
        return dups
    }

    /// Action (other than `except`) already using `combo`, if any.
    public func action(using combo: HotkeyCombo, except: HotkeyAction? = nil) -> HotkeyAction? {
        HotkeyAction.allCases.first { $0 != except && self[$0] == combo }
    }

    // MARK: Persistence

    public func encoded() -> Data {
        let dict = Dictionary(uniqueKeysWithValues: combos.map { ($0.key.rawValue, $0.value) })
        let enc = JSONEncoder()
        enc.outputFormatting = .sortedKeys
        return (try? enc.encode(dict)) ?? Data()
    }

    /// Decodes stored data; unknown actions are ignored, missing/invalid ones fall back to defaults.
    public static func decode(_ data: Data?) -> HotkeySettings {
        guard let data, let dict = try? JSONDecoder().decode([String: HotkeyCombo].self, from: data) else {
            return HotkeySettings()
        }
        var combos: [HotkeyAction: HotkeyCombo] = [:]
        for (k, v) in dict {
            if let a = HotkeyAction(rawValue: k), v.isValidGlobalHotkey { combos[a] = v }
        }
        return HotkeySettings(combos: combos)
    }

    public static func load(from defaults: UserDefaults = .standard) -> HotkeySettings {
        decode(defaults.data(forKey: defaultsKey))
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(encoded(), forKey: HotkeySettings.defaultsKey)
    }

    public static func == (a: HotkeySettings, b: HotkeySettings) -> Bool {
        HotkeyAction.allCases.allSatisfy { a[$0] == b[$0] && a[$0].key == b[$0].key }
    }
}
