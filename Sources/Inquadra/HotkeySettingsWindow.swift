import AppKit
import Carbon.HIToolbox
import InquadraCore

/// "Scorciatoie…": lets the user rebind the global hotkeys. Click an action's button, then press the
/// new combination (Esc cancels). Save checks for duplicates and applies immediately via `onSave`.
@MainActor
final class HotkeySettingsWindow: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private var settings = HotkeySettings()
    private var buttons: [HotkeyAction: NSButton] = [:]
    private var recording: HotkeyAction?
    private var monitor: Any?
    private var onSave: ((HotkeySettings) -> Void)?
    private var onClose: (() -> Void)?

    var isVisible: Bool { window?.isVisible ?? false }

    /// `onSave` receives the new bindings; `onClose` runs whenever the window closes (saved or not).
    func show(current: HotkeySettings, onSave: @escaping (HotkeySettings) -> Void, onClose: @escaping () -> Void) {
        if isVisible { NSApp.activate(ignoringOtherApps: true); window?.makeKeyAndOrderFront(nil); return }
        settings = current
        self.onSave = onSave
        self.onClose = onClose
        let w = window ?? makeWindow()
        window = w
        recording = nil
        refreshButtons()
        installMonitor()
        NSApp.activate(ignoringOtherApps: true)
        w.center()
        w.makeKeyAndOrderFront(nil)
    }

    // MARK: UI

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 440, height: 320),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Scorciatoie di Inquadra"
        w.isReleasedWhenClosed = false
        w.delegate = self

        let hint = NSTextField(wrappingLabelWithString:
            "Clicca su una scorciatoia e premi la nuova combinazione (con ⌘, ⌃ o ⌥; i tasti F1–F20 anche da soli). Esc annulla. "
            + "Se il sistema rifiuta una combinazione, te lo segnalo al salvataggio.")
        hint.textColor = .secondaryLabelColor
        hint.preferredMaxLayoutWidth = 400

        let grid = NSGridView(numberOfColumns: 2, rows: 0)
        grid.rowSpacing = 6
        grid.columnSpacing = 12
        for action in HotkeyAction.allCases {
            let label = NSTextField(labelWithString: action.label)
            let b = NSButton(title: "", target: self, action: #selector(startRecording(_:)))
            b.bezelStyle = .rounded
            b.tag = HotkeyAction.allCases.firstIndex(of: action)!
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: 190).isActive = true
            buttons[action] = b
            grid.addRow(with: [label, b])
        }
        grid.column(at: 0).xPlacement = .leading
        grid.rowAlignment = .firstBaseline

        let reset = NSButton(title: "Ripristina predefiniti", target: self, action: #selector(resetDefaults))
        reset.bezelStyle = .rounded
        let cancel = NSButton(title: "Annulla", target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        let save = NSButton(title: "Salva", target: self, action: #selector(saveTapped))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [reset, spacer, cancel, save])
        bar.orientation = .horizontal

        let stack = NSStackView(views: [hint, grid, bar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 440),
            bar.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32),
        ])
        w.contentView = content
        return w
    }

    private func refreshButtons() {
        for (action, b) in buttons {
            b.title = action == recording ? "Premi la combinazione…" : settings[action].displayString
            b.highlight(action == recording)
        }
    }

    @objc private func startRecording(_ sender: NSButton) {
        recording = HotkeyAction.allCases[sender.tag]
        refreshButtons()
    }

    private func stopRecording() {
        recording = nil
        refreshButtons()
    }

    @objc private func resetDefaults() {
        settings = HotkeySettings(combos: HotkeySettings.defaults)
        stopRecording()
    }

    @objc private func cancelTapped() { window?.performClose(nil) }

    @objc private func saveTapped() {
        stopRecording()
        if let (a, b) = settings.duplicates().first {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Scorciatoie"
            alert.informativeText = "La combinazione \(settings[b].displayString) è assegnata sia a \"\(a.label)\" sia a \"\(b.label)\". Assegna combinazioni diverse."
            alert.beginSheetModal(for: window!)
            return
        }
        onSave?(settings)
        window?.performClose(nil)
    }

    // MARK: Key recording

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, let recording = self.recording, event.window === self.window else { return event }
            self.record(event, for: recording)
            return nil   // swallow, so ⌘Q / ⌘W etc. don't fire while recording
        }
    }

    private func removeMonitor() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func record(_ event: NSEvent, for action: HotkeyAction) {
        let keyCode = UInt32(event.keyCode)
        if keyCode == UInt32(kVK_Escape) { stopRecording(); return }
        let combo = HotkeyCombo(keyCode: keyCode, modifiers: Self.carbonModifiers(event.modifierFlags),
                                key: Self.keyLabel(event))
        guard combo.isValidGlobalHotkey else { NSSound.beep(); return }   // keep waiting for a valid combo
        settings[action] = combo
        stopRecording()
    }

    static func carbonModifiers(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.command) { m |= HotkeyCombo.command }
        if flags.contains(.shift) { m |= HotkeyCombo.shift }
        if flags.contains(.option) { m |= HotkeyCombo.option }
        if flags.contains(.control) { m |= HotkeyCombo.control }
        return m
    }

    private static let specialKeys: [Int: String] = [
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18",
        kVK_F19: "F19", kVK_F20: "F20",
        kVK_Space: "Spazio", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "⌤", kVK_Tab: "⇥",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Home: "↖", kVK_End: "↘",
        kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
    ]

    /// Printable label for the pressed key, using the current keyboard layout (so ⌃⇧4 shows "4", not "$").
    static func keyLabel(_ event: NSEvent) -> String {
        if let s = specialKeys[Int(event.keyCode)] { return s }
        let chars = event.characters(byApplyingModifiers: []) ?? event.charactersIgnoringModifiers ?? ""
        if let scalar = chars.unicodeScalars.first, scalar.value >= 0x21, !(0xF700...0xF8FF).contains(scalar.value) {
            return chars.uppercased()
        }
        return "Tasto \(event.keyCode)"
    }

    // MARK: NSWindowDelegate

    func windowWillClose(_ notification: Notification) {
        recording = nil
        removeMonitor()
        let close = onClose
        onSave = nil; onClose = nil
        // Run after the close completes, so a follow-up alert can reopen this window cleanly.
        DispatchQueue.main.async { close?() }
    }
}
