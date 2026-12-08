import AppKit
import ApplicationServices
import QuartzCore

struct SmartWindow {
    let id: CGWindowID
    let pid: pid_t
    let frame: CGRect       // AppKit global, front-to-back order in the array
}

struct SmartContext {
    var windows: [SmartWindow]
    var axTrusted: Bool
    var primaryHeight: CGFloat
}

enum AccessibilityAccess {
    nonisolated(unsafe) private static var prompted = false
    /// Returns current trust. Asks the system prompt at most once per app run, never blocks.
    @MainActor static func checkPromptingOnce() -> Bool {
        if AXIsProcessTrusted() { return true }
        if !prompted {
            prompted = true
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }
}

/// Reads container frames from the Accessibility tree of a specific application.
@MainActor
final class AXProbe {
    private var apps: [pid_t: AXUIElement] = [:]

    func elements(pid: pid_t, appKitPoint p: CGPoint, primaryHeight: CGFloat) -> [RawElementFrame] {
        let app: AXUIElement
        if let a = apps[pid] { app = a } else {
            app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.15)
            apps[pid] = app
        }
        let tl = AXCoordinates.topLeftPoint(fromAppKit: p, primaryHeight: primaryHeight)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(tl.x), Float(tl.y), &hit) == .success, var cur = hit else { return [] }
        var out: [RawElementFrame] = []
        for _ in 0..<16 {
            let role = attr(cur, kAXRoleAttribute).flatMap { $0 as? String }
            if role == "AXWindow" || role == "AXApplication" { break }
            if let role, SuggestionBuilder.usefulRoles.contains(role), let f = frame(of: cur) {
                out.append(RawElementFrame(role: role, rect: AXCoordinates.appKitRect(fromTopLeft: f, primaryHeight: primaryHeight)))
            }
            guard let parent = attr(cur, kAXParentAttribute), CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            cur = unsafeDowncast(parent, to: AXUIElement.self)
        }
        return out
    }

    private func attr(_ e: AXUIElement, _ name: String) -> CFTypeRef? {
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private func frame(of e: AXUIElement) -> CGRect? {
        guard let pv = attr(e, kAXPositionAttribute), CFGetTypeID(pv) == AXValueGetTypeID(),
              let sv = attr(e, kAXSizeAttribute), CFGetTypeID(sv) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(unsafeDowncast(pv, to: AXValue.self), .cgPoint, &pt),
              AXValueGetValue(unsafeDowncast(sv, to: AXValue.self), .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }
}

final class SmartSelectionView: NSView {
    let screen: NSScreen
    unowned let session: SmartSelectionSession
    private var dragStart: CGPoint?
    private var dragging = false
    private var selection: CGRect?
    private var scrollAccum: CGFloat = 0

    init(screen: NSScreen, session: SmartSelectionSession) {
        self.screen = screen
        self.session = session
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: session.finish(nil)
        case 126: session.step(up: true)
        case 125: session.step(up: false)
        default: super.keyDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 8 : 0.5
        scrollAccum += event.scrollingDeltaY
        while abs(scrollAccum) >= unit {
            session.step(up: scrollAccum > 0)
            scrollAccum -= scrollAccum > 0 ? unit : -unit
        }
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        session.pointerMoved()
    }

    override func mouseDown(with event: NSEvent) {
        dragStart = convert(event.locationInWindow, from: nil)
        dragging = false
        selection = nil
        session.pointerMoved(force: true)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let s = dragStart else { return }
        let p = convert(event.locationInWindow, from: nil)
        if !dragging {
            if ClickDrag.isClick(from: s, to: p) { return }
            dragging = true
        }
        selection = CaptureGeometry.normalizedRect(from: s, to: p).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let s = dragStart else { return }
        dragStart = nil
        let p = convert(event.locationInWindow, from: nil)
        if dragging {
            dragging = false
            guard let sel = selection, sel.width >= 3, sel.height >= 3 else { selection = nil; needsDisplay = true; return }
            session.finish((sel.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), screen))
        } else if ClickDrag.isClick(from: s, to: p), let sug = session.current {
            let r = sug.rect.intersection(screen.frame)
            if !r.isNull, r.width > 0, r.height > 0 { session.finish((r, screen)) }
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        var hole: CGRect?
        var suggestion: RegionSuggestion?
        if dragging, let sel = selection { hole = sel }
        else if let s = session.current {
            let f = s.rect
            let local = CGRect(x: f.minX - screen.frame.minX, y: f.minY - screen.frame.minY, width: f.width, height: f.height)
                .intersection(bounds)
            if !local.isNull { hole = local; suggestion = s }
        }
        let path = NSBezierPath(rect: bounds)
        if let h = hole { path.append(NSBezierPath(rect: h)) }
        path.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.35).setFill()
        path.fill()
        guard let h = hole, !h.isNull else { return }
        // Near-invisible fill so the hole is never alpha 0 (keeps mouse events on the overlay).
        NSColor.black.withAlphaComponent(0.004).setFill()
        NSBezierPath(rect: h).fill()

        let text: String
        if let s = suggestion {
            NSColor.systemOrange.setStroke()
            let b = NSBezierPath(rect: h.insetBy(dx: 1, dy: 1)); b.lineWidth = 2; b.stroke()
            var t = s.label(scale: screen.backingScaleFactor)
            if session.suggestionCount > 1 { t += "  (\(session.level + 1)/\(session.suggestionCount) · ↑↓)" }
            text = t
        } else {
            NSColor.white.setStroke()
            let b = NSBezierPath(rect: h); b.lineWidth = 1; b.stroke()
            text = CaptureGeometry.sizeLabel(pointSize: h.size, scale: screen.backingScaleFactor)
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                                                    .foregroundColor: NSColor.white]
        let str = NSAttributedString(string: text, attributes: attrs)
        let sz = str.size()
        let above = h.maxY + 4 + sz.height + 6 < bounds.maxY
        let box = CGRect(x: min(h.minX, max(bounds.maxX - sz.width - 10, 0)),
                         y: above ? h.maxY + 4 : max(h.minY - sz.height - 10, 0),
                         width: sz.width + 10, height: sz.height + 4)
        (suggestion != nil ? NSColor.systemOrange.withAlphaComponent(0.9) : NSColor.black.withAlphaComponent(0.75)).setFill()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        str.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2))
    }
}

/// Smart area selection: hover suggestions (UI element / window / screen), click to accept, drag for a custom rect.
@MainActor
final class SmartSelectionSession {
    typealias Result = (rect: CGRect, screen: NSScreen)

    private let context: SmartContext
    private let probe = AXProbe()
    private var windows: [OverlayWindow] = []
    private var views: [SmartSelectionView] = []
    private var continuation: CheckedContinuation<Result?, Never>?

    private(set) var suggestions: [RegionSuggestion] = []
    private(set) var level = 0
    var suggestionCount: Int { suggestions.count }
    var current: RegionSuggestion? { suggestions.indices.contains(level) ? suggestions[level] : nil }

    private var lastPoint: CGPoint?
    private var lastWindowID: CGWindowID?
    private var lastScreenFrame: CGRect?
    private var lastQueryTime: CFTimeInterval = 0
    private var pending: Task<Void, Never>?
    private static let minInterval: CFTimeInterval = 1.0 / 30.0
    private static let movedThreshold: CGFloat = 3

    init(context: SmartContext) { self.context = context }

    func run() async -> Result? {
        await withCheckedContinuation { (c: CheckedContinuation<Result?, Never>) in
            continuation = c
            for screen in NSScreen.screens {
                let w = OverlayWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.level = .screenSaver
                w.isOpaque = false
                w.backgroundColor = .clear
                w.hasShadow = false
                w.acceptsMouseMovedEvents = true
                // Explicitly false: otherwise AppKit lets clicks on fully transparent pixels
                // (the highlighted "hole") fall through to the app underneath.
                w.ignoresMouseEvents = false
                w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                let v = SmartSelectionView(screen: screen, session: self)
                w.contentView = v
                w.setFrame(screen.frame, display: true)
                windows.append(w); views.append(v)
            }
            NSApp.activate(ignoringOtherApps: true)
            for w in windows { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(w.contentView) }
            NSCursor.crosshair.set()
            pointerMoved(force: true)
        }
    }

    func step(up: Bool) {
        let n = SuggestionLevel.step(level, up: up, count: suggestions.count)
        guard n != level else { return }
        level = n
        redraw()
    }

    func finish(_ r: Result?) {
        guard let c = continuation else { return }
        continuation = nil
        pending?.cancel()
        for w in windows { w.orderOut(nil); w.close() }
        windows.removeAll(); views.removeAll()
        c.resume(returning: r)
    }

    private func redraw() { for v in views { v.needsDisplay = true } }

    func pointerMoved(force: Bool = false) {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(p) }) else { return }
        let win = context.windows.first { $0.frame.contains(p) }
        let moved = lastPoint.map { hypot($0.x - p.x, $0.y - p.y) > Self.movedThreshold } ?? true
        let changed = win?.id != lastWindowID || screen.frame != lastScreenFrame
        guard force || moved || changed else { return }
        if !force {
            let wait = Self.minInterval - (CACurrentMediaTime() - lastQueryTime)
            if wait > 0 {
                if pending == nil {
                    pending = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(Int(wait * 1000) + 1))
                        guard !Task.isCancelled else { return }
                        self?.pending = nil
                        self?.pointerMoved()
                    }
                }
                return
            }
        }
        lastQueryTime = CACurrentMediaTime()
        lastPoint = p; lastWindowID = win?.id; lastScreenFrame = screen.frame
        var elements: [RawElementFrame] = []
        if context.axTrusted, let win {
            elements = probe.elements(pid: win.pid, appKitPoint: p, primaryHeight: context.primaryHeight)
        }
        suggestions = SuggestionBuilder.build(elements: elements, window: win?.frame, screen: screen.frame)
        level = 0
        redraw()
    }
}

/// Click-through frame drawn just outside the captured region.
final class RegionBorderWindow: NSWindow {
    static let thickness: CGFloat = 3

    init(region: CGRect) {
        let t = Self.thickness
        super.init(contentRect: region.insetBy(dx: -t, dy: -t), styleMask: .borderless, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        ignoresMouseEvents = true
        level = .floating
        sharingType = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        contentView = BorderView(frame: NSRect(origin: .zero, size: frame.size), thickness: t)
    }

    private final class BorderView: NSView {
        let t: CGFloat
        init(frame: NSRect, thickness: CGFloat) { t = thickness; super.init(frame: frame) }
        required init?(coder: NSCoder) { fatalError() }
        override func draw(_ dirtyRect: NSRect) {
            let p = NSBezierPath(rect: bounds)
            p.append(NSBezierPath(rect: bounds.insetBy(dx: t, dy: t)))
            p.windingRule = .evenOdd
            NSColor.systemRed.withAlphaComponent(0.85).setFill()
            p.fill()
        }
    }
}
