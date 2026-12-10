import AppKit
import Carbon.HIToolbox
import ServiceManagement
import InquadraCore
import InquadraCapture
import InquadraStitch
import InquadraEditor
import InquadraLibrary

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private let exporter = ImageExporter()
    private lazy var store = LibraryStore(folder: LibraryStore.defaultFolder())
    private lazy var capturer = ScreenCaptureService(stitcher: OverlapStitcher())
    private let editor = EditorPresenter()
    private var libraryWindow: LibraryWindowController?
    private let ocrWindow = OCRResultWindow()
    private var isCapturing = false

    /// Hotkeys: ⇧⌘S area, ⌃⇧2 window, ⌃⇧3 full screen, ⌃⇧4 scrolling, ⌃⇧L library.
    private let hotkeys: [(mode: CaptureMode, key: Int, label: String, carbon: UInt32, mask: NSEvent.ModifierFlags)] = [
        (.area, kVK_ANSI_S, "s", UInt32(cmdKey | shiftKey), [.command, .shift]),
        (.window, kVK_ANSI_2, "2", UInt32(controlKey | shiftKey), [.control, .shift]),
        (.fullScreen, kVK_ANSI_3, "3", UInt32(controlKey | shiftKey), [.control, .shift]),
        (.scrolling, kVK_ANSI_4, "4", UInt32(controlKey | shiftKey), [.control, .shift]),
    ]
    private let hotkeyModifiers = UInt32(controlKey | shiftKey)
    private var loginItem: NSMenuItem!

    func applicationDidFinishLaunching(_ notification: Notification) {
        setUpMainMenu()
        setUpStatusItem()
        for hk in hotkeys {
            let mode = hk.mode
            HotKeyCenter.shared.register(keyCode: UInt32(hk.key), modifiers: hk.carbon) { [weak self] in
                self?.startCapture(mode)
            }
        }
        HotKeyCenter.shared.register(keyCode: UInt32(kVK_ANSI_L), modifiers: hotkeyModifiers) { [weak self] in
            self?.showLibrary()
        }
        HotKeyCenter.shared.register(keyCode: UInt32(kVK_ANSI_5), modifiers: hotkeyModifiers) { [weak self] in
            self?.startOCR()
        }
        enableLaunchAtLoginOnFirstRun()
        if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }
    }

    // MARK: Launch at login

    private func enableLaunchAtLoginOnFirstRun() {
        let key = "didConfigureLaunchAtLogin"
        if !UserDefaults.standard.bool(forKey: key) {
            UserDefaults.standard.set(true, forKey: key)
            do { try SMAppService.mainApp.register() }
            catch { NSLog("Inquadra: avvio automatico non attivato: %@", error.localizedDescription) }
        }
        refreshLoginItem()
    }

    private func refreshLoginItem() {
        loginItem?.state = SMAppService.mainApp.status == .enabled ? .on : .off
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch { showError(error) }
        refreshLoginItem()
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotKeyCenter.shared.unregisterAll()
    }

    // MARK: Menu

    /// Standard main menu so ⌘C/⌘V/⌘X/⌘A/⌘Z/⌘W/⌘Q reach text fields and windows.
    private func setUpMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Esci da Inquadra", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu

        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Modifica")
        edit.addItem(NSMenuItem(title: "Annulla", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Ripristina", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Taglia", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copia", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Incolla", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Seleziona tutto", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit

        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Finestra")
        win.addItem(NSMenuItem(title: "Chiudi", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        win.addItem(NSMenuItem(title: "Contrai", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        winItem.submenu = win
        NSApp.windowsMenu = win

        NSApp.mainMenu = main
    }

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "viewfinder", accessibilityDescription: "Inquadra")
        let menu = NSMenu()
        for hk in hotkeys {
            let item = NSMenuItem(title: "Cattura \(hk.mode.displayName)", action: #selector(menuCapture(_:)), keyEquivalent: hk.label)
            item.keyEquivalentModifierMask = hk.mask
            item.representedObject = hk.mode.rawValue
            item.target = self
            menu.addItem(item)
        }
        let ocr = NSMenuItem(title: "Estrai testo (OCR)", action: #selector(menuOCR), keyEquivalent: "5")
        ocr.keyEquivalentModifierMask = [.control, .shift]
        ocr.target = self
        menu.addItem(ocr)
        menu.addItem(.separator())
        let lib = NSMenuItem(title: "Apri libreria", action: #selector(menuLibrary), keyEquivalent: "l")
        lib.keyEquivalentModifierMask = [.control, .shift]
        lib.target = self
        menu.addItem(lib)
        let open = NSMenuItem(title: "Apri immagine…", action: #selector(menuOpenFile), keyEquivalent: "")
        open.target = self
        menu.addItem(open)
        menu.addItem(.separator())
        loginItem = NSMenuItem(title: "Avvia all'accesso", action: #selector(toggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Esci da Inquadra", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        statusItem.menu = menu
    }

    @objc private func menuCapture(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let mode = CaptureMode(rawValue: raw) else { return }
        // Let the menu close before overlays appear.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.startCapture(mode) }
    }

    @objc private func menuLibrary() { showLibrary() }

    @objc private func menuOCR() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.startOCR() }
    }

    @objc private func menuOpenFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return }
        handleCaptured(image, mode: .area)
    }

    // MARK: Flow

    private func startCapture(_ mode: CaptureMode) {
        guard !isCapturing else { return }
        isCapturing = true
        Task { @MainActor in
            defer { isCapturing = false }
            do {
                guard let image = try await capturer.capture(mode: mode) else { return }
                // Area/scrolling end with STOP: the result goes straight to the clipboard.
                if mode == .area || mode == .scrolling { exporter.copyToPasteboard(image) }
                handleCaptured(image, mode: mode)
            } catch {
                showError(error)
            }
        }
    }

    /// Selects a region, runs on-device OCR, copies the text to the clipboard, and shows it.
    private func startOCR() {
        guard !isCapturing else { return }
        isCapturing = true
        Task { @MainActor in
            defer { isCapturing = false }
            do {
                guard let image = try await capturer.captureStillRegion() else { return }
                let text = await TextRecognizer.recognize(image)
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(text, forType: .string)
                ocrWindow.show(text: text)
            } catch {
                showError(error)
            }
        }
    }

    private func handleCaptured(_ image: CGImage, mode: CaptureMode) {
        do {
            let item = try store.add(image: image, mode: mode)
            open(item)
        } catch {
            showError(error)
        }
    }

    private func open(_ item: CaptureItem) {
        guard let original = store.originalImage(for: item) else { return }
        NSApp.activate(ignoringOtherApps: true)
        let id = item.id
        editor.openEditor(original: original,
                          annotationsData: store.annotationsData(for: item),
                          title: item.title,
                          exporter: exporter) { [weak self] rendered, data in
            do { try self?.store.saveEdit(id: id, rendered: rendered, annotationsData: data) }
            catch { self?.showError(error) }
        }
    }

    private func showLibrary() {
        if libraryWindow == nil {
            libraryWindow = LibraryWindowController(store: store, exporter: exporter) { [weak self] item in
                self?.open(item)
            }
        }
        NSApp.activate(ignoringOtherApps: true)
        libraryWindow?.show()
    }

    private func showError(_ error: Error) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Inquadra"
        alert.informativeText = error.localizedDescription
        if case CaptureError.permissionDenied = error {
            alert.informativeText += "\nConcedi il permesso in Impostazioni di Sistema › Privacy e sicurezza › Registrazione schermo, poi riavvia Inquadra."
            alert.addButton(withTitle: "Apri Impostazioni")
            alert.addButton(withTitle: "Chiudi")
            if alert.runModal() == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            }
            return
        }
        alert.runModal()
    }
}
