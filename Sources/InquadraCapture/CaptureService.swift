import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import InquadraCore

@MainActor
public final class ScreenCaptureService: CaptureService {
    let stitcher: ImageStitching
    static let maxScrollFrames = 90
    // Capture often so consecutive frames overlap heavily: small per-step shifts stitch most reliably.
    static let scrollInterval: Duration = .milliseconds(150)

    public init(stitcher: ImageStitching) { self.stitcher = stitcher }

    public func capture(mode: CaptureMode) async throws -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            throw CaptureError.permissionDenied
        }
        switch mode {
        case .fullScreen: return try await captureFullScreen()
        case .area: return try await captureArea()
        case .window: return try await captureWindow()
        case .scrolling: return try await captureScrolling()
        }
    }

    // MARK: Helpers

    private func shareableContent() async throws -> SCShareableContent {
        do { return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { throw CaptureError.failed("Impossibile leggere i contenuti dello schermo: \(error.localizedDescription)") }
    }

    private func displayID(of screen: NSScreen) -> CGDirectDisplayID? {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }

    private func scDisplay(for screen: NSScreen, in content: SCShareableContent) throws -> SCDisplay {
        if let id = displayID(of: screen), let d = content.displays.first(where: { $0.displayID == id }) { return d }
        guard let d = content.displays.first else { throw CaptureError.noDisplay }
        return d
    }

    private func ownApps(_ content: SCShareableContent) -> [SCRunningApplication] {
        let pid = ProcessInfo.processInfo.processIdentifier
        return content.applications.filter { $0.processID == pid }
    }

    private func grab(filter: SCContentFilter, pixelWidth: Int, pixelHeight: Int, sourceRect: CGRect?) async throws -> CGImage {
        let cfg = SCStreamConfiguration()
        cfg.width = pixelWidth
        cfg.height = pixelHeight
        cfg.showsCursor = false
        cfg.captureResolution = .best
        if let r = sourceRect { cfg.sourceRect = r }
        do { return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: cfg) }
        catch { throw CaptureError.failed("Cattura non riuscita: \(error.localizedDescription)") }
    }

    private func screenUnderMouse() -> NSScreen? {
        let p = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// Lets the window server remove the overlay before capturing.
    private func settle() async { try? await Task.sleep(for: .milliseconds(150)) }

    // MARK: Modes

    private func captureFullScreen() async throws -> CGImage? {
        guard let screen = screenUnderMouse() else { throw CaptureError.noDisplay }
        let content = try await shareableContent()
        let display = try scDisplay(for: screen, in: content)
        let filter = SCContentFilter(display: display, excludingApplications: ownApps(content), exceptingWindows: [])
        let s = screen.backingScaleFactor
        return try await grab(filter: filter, pixelWidth: Int((screen.frame.width * s).rounded()),
                              pixelHeight: Int((screen.frame.height * s).rounded()), sourceRect: nil)
    }

    /// Smart selection overlay (hover suggestions, click or drag). Returns the AppKit global rect and its screen.
    private func selectArea() async -> (screen: NSScreen, globalRect: CGRect)? {
        let content = try? await shareableContent()
        let windows = content.map { c in
            orderedWindows(c).map { SmartWindow(id: $0.windowID, pid: $0.owningApplication?.processID ?? 0,
                                                frame: CaptureGeometry.appKitRect(fromQuartz: $0.frame, primaryScreenHeight: primaryHeight())) }
        } ?? []
        let ctx = SmartContext(windows: windows, axTrusted: AccessibilityAccess.checkPromptingOnce(),
                               primaryHeight: primaryHeight())
        // Freeze each display once so the magnifier can sample pixels smoothly during selection.
        let backgrounds = content != nil ? await backgroundSnapshots(content: content!) : [:]
        guard let r = await SmartSelectionSession(context: ctx, backgrounds: backgrounds).run() else { return nil }
        return (r.screen, r.rect)
    }

    /// Full-screen snapshot per display (own windows excluded), keyed by display ID, for the magnifier loupe.
    private func backgroundSnapshots(content: SCShareableContent) async -> [CGDirectDisplayID: CGImage] {
        var result: [CGDirectDisplayID: CGImage] = [:]
        for screen in NSScreen.screens {
            guard let id = displayID(of: screen),
                  let display = content.displays.first(where: { $0.displayID == id }) else { continue }
            let scale = screen.backingScaleFactor
            let filter = SCContentFilter(display: display, excludingApplications: ownApps(content), exceptingWindows: [])
            if let img = try? await grab(filter: filter,
                                         pixelWidth: Int((screen.frame.width * scale).rounded()),
                                         pixelHeight: Int((screen.frame.height * scale).rounded()),
                                         sourceRect: nil) {
                result[id] = img
            }
        }
        return result
    }

    private func primaryHeight() -> CGFloat { AXCoordinates.primaryHeight(screenFrames: NSScreen.screens.map(\.frame)) }

    /// On-screen normal-layer windows of other apps, front to back.
    private func orderedWindows(_ content: SCShareableContent) -> [SCWindow] {
        let pid = ProcessInfo.processInfo.processIdentifier
        let order: [CGWindowID: Int] = {
            let info = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
            var m: [CGWindowID: Int] = [:]
            for (i, d) in info.enumerated() { if let n = d[kCGWindowNumber as String] as? NSNumber { m[n.uint32Value] = i } }
            return m
        }()
        return content.windows
            .filter { $0.isOnScreen && $0.windowLayer == 0 && $0.owningApplication?.processID != pid
                      && $0.frame.width > 20 && $0.frame.height > 20 }
            .sorted { (order[$0.windowID] ?? Int.max) < (order[$1.windowID] ?? Int.max) }
    }

    private func areaFilter(screen: NSScreen, globalRect: CGRect) async throws
        -> (filter: SCContentFilter, pixel: CGRect, scale: CGFloat, sourceRect: CGRect) {
        let content = try await shareableContent()
        let display = try scDisplay(for: screen, in: content)
        let scale = screen.backingScaleFactor
        guard let px = CaptureGeometry.pixelRect(globalAppKitRect: globalRect, screenFrame: screen.frame, scale: scale)
        else { throw CaptureError.failed("Area di selezione non valida.") }
        let src = CGRect(x: px.minX / scale, y: px.minY / scale, width: px.width / scale, height: px.height / scale)
        let filter = SCContentFilter(display: display, excludingApplications: ownApps(content), exceptingWindows: [])
        return (filter, px, scale, src)
    }

    private func captureArea() async throws -> CGImage? { try await regionSession(autoScroll: false) }

    /// Selects a region (smart overlay) and captures a single still frame — used by the OCR flow.
    public func captureStillRegion() async throws -> CGImage? {
        guard CGPreflightScreenCaptureAccess() else {
            _ = CGRequestScreenCaptureAccess()
            throw CaptureError.permissionDenied
        }
        guard let sel = await selectArea() else { return nil }
        let a = try await areaFilter(screen: sel.screen, globalRect: sel.globalRect)
        await settle()
        return try await grab(filter: a.filter, pixelWidth: Int(a.pixel.width),
                              pixelHeight: Int(a.pixel.height), sourceRect: a.sourceRect)
    }

    private func captureWindow() async throws -> CGImage? {
        let content = try await shareableContent()
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        let wins = orderedWindows(content)
        let candidates = wins.map {
            WindowCandidate(id: $0.windowID,
                            frame: CaptureGeometry.appKitRect(fromQuartz: $0.frame, primaryScreenHeight: primaryH))
        }
        let result = await SelectionSession().run(windowCandidates: candidates)
        guard case .window(let idx) = result else { return nil }
        await settle()
        let win = wins[idx]
        let cand = candidates[idx]
        let screen = NSScreen.screens.max {
            $0.frame.intersection(cand.frame).width * $0.frame.intersection(cand.frame).height
              < $1.frame.intersection(cand.frame).width * $1.frame.intersection(cand.frame).height
        } ?? NSScreen.main
        let s = screen?.backingScaleFactor ?? 2
        let cfgFilter = SCContentFilter(desktopIndependentWindow: win)
        let cfg = SCStreamConfiguration()
        cfg.width = Int((win.frame.width * s).rounded())
        cfg.height = Int((win.frame.height * s).rounded())
        cfg.showsCursor = false
        cfg.captureResolution = .best
        cfg.ignoreShadowsSingleWindow = true
        do { return try await SCScreenshotManager.captureImage(contentFilter: cfgFilter, configuration: cfg) }
        catch { throw CaptureError.failed("Cattura non riuscita: \(error.localizedDescription)") }
    }

    private func captureScrolling() async throws -> CGImage? { try await regionSession(autoScroll: true) }

    /// Small copy of a frame for the live preview (cheap to stitch).
    nonisolated static func downscale(_ img: CGImage, toWidth w: Int) -> CGImage? {
        guard img.width > 0, img.height > 0 else { return nil }
        let width = min(w, img.width)
        let height = max(1, Int((Double(img.height) * Double(width) / Double(img.width)).rounded()))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }

    /// Select a region (smart overlay) and take a fixed capture: OK keeps it, Scroll (or `autoScroll`, the
    /// dedicated "Cattura Scorrimento" command) captures frames while the user scrolls until STOP / Return.
    private func regionSession(autoScroll: Bool) async throws -> CGImage? {
        guard let sel = await selectArea() else { return nil }
        let a = try await areaFilter(screen: sel.screen, globalRect: sel.globalRect)
        let panel = ScrollPanel(avoiding: sel.globalRect, on: sel.screen)
        let border = RegionBorderWindow(region: sel.globalRect)
        border.orderFrontRegardless()
        var hotKeys: [UInt32] = []
        if let id = HotKeyCenter.shared.registerHotKey(keyCode: UInt32(kVK_Return), modifiers: 0, handler: { panel.defaultAction() }) { hotKeys.append(id) }
        if let id = HotKeyCenter.shared.registerHotKey(keyCode: UInt32(kVK_Escape), modifiers: 0, handler: { panel.finish(.cancel) }) { hotKeys.append(id) }
        defer {
            for id in hotKeys { HotKeyCenter.shared.unregister(id: id) }
            panel.close()
            border.orderOut(nil); border.close()
        }
        await settle()

        var frames: [CGImage] = []
        var smallFrames: [CGImage] = []
        var lastSig: [UInt8]?
        var previewBusy = false
        let stitcher = self.stitcher
        func refreshPreview() {
            panel.update(preview: nil, frames: frames.count)
            guard !previewBusy, !smallFrames.isEmpty else { return }
            previewBusy = true
            let snapshot = smallFrames
            Task { @MainActor in
                let img: CGImage? = snapshot.count == 1 ? snapshot[0]
                    : await Task.detached(priority: .utility) { stitcher.stitch(snapshot) }.value
                previewBusy = false
                if panel.outcome == nil { panel.update(preview: img, frames: frames.count) }
            }
        }
        func add(_ img: CGImage) {
            let sig = FrameDedupe.signature(of: img)
            if let sig, let last = lastSig, FrameDedupe.areIdentical(sig, last) { return }
            frames.append(img); lastSig = sig
            if let small = Self.downscale(img, toWidth: 120) { smallFrames.append(small) }
            refreshPreview()
        }
        func grabFrame() async throws -> CGImage {
            try await grab(filter: a.filter, pixelWidth: Int(a.pixel.width), pixelHeight: Int(a.pixel.height), sourceRect: a.sourceRect)
        }
        // 1) Fixed capture first: the result unless the user asks to scroll. It also becomes the first
        //    frame of a scroll (the initial view, then scrolled content appended).
        add(try await grabFrame())
        if autoScroll { panel.startScrolling() }

        // 2) Wait on the fixed shot: OK keeps it, Scroll starts scrolling, Annulla/Esc cancels.
        while panel.outcome == nil && !panel.scrollRequested {
            try? await Task.sleep(for: .milliseconds(40))
        }
        if panel.outcome == .cancel { return nil }
        if panel.outcome == .ok { return frames.first }

        // 3) Scrolling: keep grabbing until STOP (Return) or cancel (Esc).
        while panel.outcome == nil {
            add(try await grabFrame())
            if frames.count >= Self.maxScrollFrames { panel.finish(.done) }
            if panel.outcome != nil { break }
            try? await Task.sleep(for: Self.scrollInterval)
        }
        guard panel.outcome == .done else { return nil }
        panel.showFinishing()
        // One last frame right when STOP was pressed.
        if frames.count < Self.maxScrollFrames, let last = try? await grabFrame() { add(last) }
        guard !frames.isEmpty else { return nil }
        if frames.count == 1 { return frames[0] }
        let captured = frames
        return await Task.detached { stitcher.stitch(captured) }.value
    }
}

// MARK: - Global hotkeys

@MainActor
public final class HotKeyCenter {
    public static let shared = HotKeyCenter()
    public init() {}

    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [UInt32: EventHotKeyRef] = [:]
    private var nextID: UInt32 = 1
    private var eventHandler: EventHandlerRef?

    /// keyCode: Carbon virtual key code; modifiers: Carbon modifier mask (cmdKey|shiftKey...).
    public func register(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) {
        _ = registerHotKey(keyCode: keyCode, modifiers: modifiers, handler: handler)
    }

    /// Like `register`, but returns a token usable with `unregister(id:)` (nil if registration failed).
    @discardableResult
    public func registerHotKey(keyCode: UInt32, modifiers: UInt32, handler: @escaping () -> Void) -> UInt32? {
        installHandlerIfNeeded()
        let id = nextID; nextID += 1
        var ref: EventHotKeyRef?
        let hkID = EventHotKeyID(signature: OSType(0x494E5141), id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hkID, GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref {
            refs[id] = ref; handlers[id] = handler
            NSLog("Inquadra: hotkey registrata keyCode=%u modifiers=%u", keyCode, modifiers)
            return id
        } else {
            NSLog("Inquadra: registrazione hotkey FALLITA keyCode=%u modifiers=%u status=%d", keyCode, modifiers, status)
            return nil
        }
    }

    /// Unregisters a single hotkey previously returned by `registerHotKey`.
    public func unregister(id: UInt32) {
        if let r = refs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
        handlers[id] = nil
    }

    public func unregisterAll() {
        for r in refs.values { UnregisterEventHotKey(r) }
        refs.removeAll()
        handlers.removeAll()
    }

    fileprivate func fire(_ id: UInt32) { handlers[id]?() }

    private func installHandlerIfNeeded() {
        guard eventHandler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let proc: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            var hk = EventHotKeyID()
            let st = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                       nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
            guard st == noErr else { return st }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            let id = hk.id
            DispatchQueue.main.async { MainActor.assumeIsolated { center.fire(id) } }
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), proc, 1, &spec,
                            Unmanaged.passUnretained(self).toOpaque(), &eventHandler)
    }
}
