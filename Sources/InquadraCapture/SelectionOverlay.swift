import AppKit
import InquadraCore

/// A window candidate for `.window` mode; `frame` is in AppKit global coordinates.
struct WindowCandidate {
    let id: CGWindowID
    let frame: CGRect
}

enum SelectionResult {
    case area(rect: CGRect, screen: NSScreen)   // rect in AppKit global points
    case window(index: Int)
    case cancelled
}

final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class SelectionView: NSView {
    let screenFrame: CGRect
    let scale: CGFloat
    let windowFrames: [CGRect]?          // non-nil => window mode (AppKit global, front-to-back)
    var onArea: ((CGRect) -> Void)?      // global rect
    var onWindow: ((Int) -> Void)?
    var onCancel: (() -> Void)?

    private var dragStart: CGPoint?
    private var selection: CGRect?       // view coords
    private var hoverIndex: Int?

    init(screen: NSScreen, windowFrames: [CGRect]?) {
        screenFrame = screen.frame
        scale = screen.backingScaleFactor
        self.windowFrames = windowFrames
        super.init(frame: NSRect(origin: .zero, size: screen.frame.size))
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseMoved, .inVisibleRect],
                                       owner: self, userInfo: nil))
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    private func global(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + screenFrame.minX, y: p.y + screenFrame.minY) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { onCancel?() } else { super.keyDown(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        NSCursor.crosshair.set()
        guard let frames = windowFrames else { return }
        let idx = CaptureGeometry.firstIndex(containing: NSEvent.mouseLocation, in: frames)
        if idx != hoverIndex { hoverIndex = idx; needsDisplay = true }
    }

    override func mouseDown(with event: NSEvent) {
        if windowFrames != nil {
            if let i = CaptureGeometry.firstIndex(containing: NSEvent.mouseLocation, in: windowFrames!) { onWindow?(i) }
            return
        }
        dragStart = convert(event.locationInWindow, from: nil)
        selection = nil
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let s = dragStart else { return }
        let p = convert(event.locationInWindow, from: nil)
        selection = CaptureGeometry.normalizedRect(from: s, to: p).intersection(bounds)
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard windowFrames == nil, dragStart != nil else { return }
        dragStart = nil
        guard let sel = selection, sel.width >= 3, sel.height >= 3 else { selection = nil; needsDisplay = true; return }
        onArea?(sel.offsetBy(dx: screenFrame.minX, dy: screenFrame.minY))
    }

    override func draw(_ dirtyRect: NSRect) {
        var hole: CGRect?
        if let sel = selection { hole = sel }
        else if let i = hoverIndex, let frames = windowFrames {
            let f = frames[i]
            hole = CGRect(x: f.minX - screenFrame.minX, y: f.minY - screenFrame.minY, width: f.width, height: f.height)
                .intersection(bounds)
        }
        let path = NSBezierPath(rect: bounds)
        if let h = hole { path.append(NSBezierPath(rect: h)) }
        path.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.35).setFill()
        path.fill()
        guard let h = hole, !h.isNull else { return }
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: h); border.lineWidth = 1; border.stroke()

        let text = CaptureGeometry.sizeLabel(pointSize: h.size, scale: scale)
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
                                                    .foregroundColor: NSColor.white]
        let str = NSAttributedString(string: text, attributes: attrs)
        let sz = str.size()
        let box = CGRect(x: h.minX, y: h.maxY + 4 + sz.height + 6 < bounds.maxY ? h.maxY + 4 : max(h.minY - sz.height - 10, 0),
                         width: sz.width + 10, height: sz.height + 4)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
        str.draw(at: CGPoint(x: box.minX + 5, y: box.minY + 2))
    }
}

/// Shows one overlay per screen and resolves once with the user's choice.
@MainActor
final class SelectionSession {
    private var windows: [OverlayWindow] = []
    private var continuation: CheckedContinuation<SelectionResult, Never>?

    func run(windowCandidates: [WindowCandidate]?) async -> SelectionResult {
        await withCheckedContinuation { (c: CheckedContinuation<SelectionResult, Never>) in
            continuation = c
            let frames = windowCandidates?.map(\.frame)
            for screen in NSScreen.screens {
                let w = OverlayWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.level = .screenSaver
                w.isOpaque = false
                w.backgroundColor = .clear
                w.hasShadow = false
                w.ignoresMouseEvents = false
                w.acceptsMouseMovedEvents = true
                w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
                let v = SelectionView(screen: screen, windowFrames: frames)
                v.onArea = { [weak self] r in self?.finish(.area(rect: r, screen: screen)) }
                v.onWindow = { [weak self] i in self?.finish(.window(index: i)) }
                v.onCancel = { [weak self] in self?.finish(.cancelled) }
                w.contentView = v
                w.setFrame(screen.frame, display: true)
                windows.append(w)
            }
            NSApp.activate(ignoringOtherApps: true)
            for w in windows { w.makeKeyAndOrderFront(nil); w.makeFirstResponder(w.contentView) }
            NSCursor.crosshair.set()
        }
    }

    private func finish(_ r: SelectionResult) {
        guard let c = continuation else { return }
        continuation = nil
        for w in windows { w.orderOut(nil); w.close() }
        windows.removeAll()
        c.resume(returning: r)
    }
}
