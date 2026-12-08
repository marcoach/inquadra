import AppKit
import CoreGraphics

public enum EditorTool: String, CaseIterable {
    case select, arrow, rectangle, ellipse, line, text, highlight, blur, step, crop

    public var title: String {
        switch self {
        case .select: return "Selezione"
        case .arrow: return "Freccia"
        case .rectangle: return "Rettangolo"
        case .ellipse: return "Ellisse"
        case .line: return "Linea"
        case .text: return "Testo"
        case .highlight: return "Evidenziatore"
        case .blur: return "Sfocatura"
        case .step: return "Passo numerato"
        case .crop: return "Ritaglio"
        }
    }
    public var key: String {
        switch self {
        case .select: return "v"
        case .arrow: return "a"
        case .rectangle: return "r"
        case .ellipse: return "o"
        case .line: return "l"
        case .text: return "t"
        case .highlight: return "h"
        case .blur: return "b"
        case .step: return "n"
        case .crop: return "c"
        }
    }
    public var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .text: return "textformat"
        case .highlight: return "highlighter"
        case .blur: return "drop.halffull"
        case .step: return "1.circle"
        case .crop: return "crop"
        }
    }
    public static func forKey(_ k: String) -> EditorTool? { allCases.first { $0.key == k.lowercased() } }
}

public struct ToolSettings {
    public var color: RGBAColor = .red
    public var strokeWidth: CGFloat = 4
    public var fontSize: CGFloat = 28
    /// Fill for rectangle/ellipse, background box for text.
    public var fill = false
    public var blurMode: BlurMode = .pixelate
    /// Highlighter: freehand brush (true) or rectangle (false).
    public var highlightFreehand = true
    public init() {}
}

enum EditorCommand { case save, copy, zoomIn, zoomOut, fit, actualSize }

/// Interactive canvas. Draws through `drawDocument`, the same code the exporter uses.
final class CanvasView: NSView, NSTextViewDelegate {
    let original: CGImage
    let session: EditorSession
    var settings = ToolSettings()
    var onChange: (() -> Void)?
    var onSelectionChange: ((Annotation?) -> Void)?
    var onToolRequest: ((EditorTool) -> Void)?
    var onCommand: ((EditorCommand) -> Void)?

    private let blurCache = BlurCache()
    private(set) var zoom: CGFloat = 1
    var tool: EditorTool = .select {
        didSet {
            guard tool != oldValue else { return }
            commitEditing()
            if tool == .crop { cropDraft = session.document.cropRect } else if oldValue == .crop { cropDraft = nil }
            if tool != .select { /* keep selection visible for inspector edits */ }
            refreshLayout()
        }
    }
    private(set) var selectedID: UUID? { didSet { onSelectionChange?(selectedAnnotation); needsDisplay = true } }
    private var cropDraft: CGRect? { didSet { needsDisplay = true } }

    private enum Drag {
        case none
        case creating(UUID)
        case moving(UUID, CGPoint, Bool)
        case resizing(UUID, Handle, Bool)
        case cropNew(CGPoint)
        case cropResize(Handle)
    }
    private var drag = Drag.none

    // In-place text editing
    private var editor: NSTextView?
    private var editingID: UUID?
    private var editingIsNew = false
    private var editingOriginalText = ""

    init(original: CGImage, session: EditorSession) {
        self.original = original; self.session = session
        super.init(frame: .zero)
        refreshLayout()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var isEditingText: Bool { editor != nil }

    var selectedAnnotation: Annotation? {
        guard let id = selectedID else { return nil }
        return session.document.annotations.first { $0.id == id }
    }

    // MARK: Layout / zoom

    private var fullRect: CGRect { CGRect(x: 0, y: 0, width: original.width, height: original.height) }
    private var displayRect: CGRect { tool == .crop ? fullRect : session.document.outputRect }

    func setZoom(_ z: CGFloat) {
        commitEditing()
        zoom = max(0.05, min(16, z))
        refreshLayout()
    }

    func refreshLayout() {
        let d = displayRect
        setFrameSize(NSSize(width: ceil(d.width * zoom), height: ceil(d.height * zoom)))
        needsDisplay = true
    }

    /// Zoom that makes the displayed area fit inside `available` (never above 1 point per pixel).
    func fitZoom(in available: NSSize) -> CGFloat {
        let d = displayRect
        guard d.width > 0, d.height > 0, available.width > 0, available.height > 0 else { return 1 }
        return min(1, available.width / d.width, available.height / d.height)
    }

    private func imagePoint(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        let d = displayRect
        return CGPoint(x: p.x / zoom + d.minX, y: p.y / zoom + d.minY)
    }
    private var hitTolerance: CGFloat { 6 / zoom }
    private var handleRadius: CGFloat { 9 / zoom }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let d = displayRect
        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: -d.minX, y: -d.minY)
        ctx.clip(to: d)
        drawDocument(in: ctx, original: original, annotations: session.document.annotations,
                     blurCache: blurCache, skipID: editingID)
        drawOverlays(ctx)
        ctx.restoreGState()
    }

    private func drawOverlays(_ ctx: CGContext) {
        let px = 1 / zoom
        let blue = CGColor(srgbRed: 0.1, green: 0.5, blue: 1, alpha: 1)
        if tool == .crop {
            if let c = cropDraft {
                ctx.setFillColor(CGColor(gray: 0, alpha: 0.5))
                ctx.addRect(fullRect); ctx.addRect(c); ctx.fillPath(using: .evenOdd)
                ctx.setStrokeColor(CGColor(gray: 1, alpha: 1)); ctx.setLineWidth(px * 1.5)
                ctx.setLineDash(phase: 0, lengths: [6 * px, 4 * px]); ctx.stroke(c)
                ctx.setLineDash(phase: 0, lengths: [])
                drawHandles(ctx, handlePoints(of: c), blue)
            }
            return
        }
        guard let a = selectedAnnotation, a.id != editingID else { return }
        ctx.setStrokeColor(blue); ctx.setLineWidth(px)
        ctx.setLineDash(phase: 0, lengths: [4 * px, 3 * px])
        if !a.isLineLike { ctx.stroke(a.bounds.insetBy(dx: -3 * px, dy: -3 * px)) }
        ctx.setLineDash(phase: 0, lengths: [])
        drawHandles(ctx, a.handles, blue)
    }

    private func drawHandles(_ ctx: CGContext, _ hs: [(Handle, CGPoint)], _ stroke: CGColor) {
        let s = 8 / zoom
        ctx.setFillColor(CGColor(gray: 1, alpha: 1)); ctx.setStrokeColor(stroke); ctx.setLineWidth(1 / zoom)
        for (_, p) in hs {
            let r = CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s)
            ctx.fill(r); ctx.stroke(r)
        }
    }

    // MARK: Document helpers

    private func index(of id: UUID) -> Int? { session.document.annotations.firstIndex { $0.id == id } }

    private func update(_ id: UUID, _ f: (inout Annotation) -> Void) {
        guard let i = index(of: id) else { return }
        f(&session.document.annotations[i])
        needsDisplay = true
    }

    private func changed() { onChange?(); needsDisplay = true }

    func select(_ id: UUID?) { selectedID = id }

    func deleteSelected() {
        guard let id = selectedID, index(of: id) != nil else { return }
        commitEditing()
        session.mutate { $0.annotations.removeAll { $0.id == id } }
        selectedID = nil
        changed()
    }

    /// Applies an inspector change to the selected annotation (one undo step).
    func modifySelected(_ f: (inout Annotation) -> Void) {
        guard let id = selectedID, let i = index(of: id) else { return }
        session.checkpoint()
        f(&session.document.annotations[i])
        changed()
    }

    func undo() { commitEditing(); session.undo(); afterHistory() }
    func redo() { commitEditing(); session.redo(); afterHistory() }
    private func afterHistory() {
        if let id = selectedID, index(of: id) == nil { selectedID = nil }
        refreshLayout(); changed()
    }

    func removeCrop() {
        guard session.document.cropRect != nil else { return }
        session.mutate { $0.cropRect = nil }
        cropDraft = nil
        refreshLayout(); changed()
    }

    private func makeAnnotation(_ tool: EditorTool, at p: CGPoint) -> Annotation? {
        func base(_ k: AnnotationKind) -> Annotation {
            Annotation(kind: k, start: p, end: p, color: settings.color, strokeWidth: settings.strokeWidth,
                       filled: settings.fill, fontSize: settings.fontSize, textBackground: settings.fill,
                       blurMode: settings.blurMode, blurAmount: settings.blurMode == .pixelate ? 14 : 10)
        }
        switch tool {
        case .arrow: return base(.arrow)
        case .line: return base(.line)
        case .rectangle: return base(.rectangle)
        case .ellipse: return base(.ellipse)
        case .blur: return base(.blur)
        case .highlight:
            var a = base(.highlight)
            if settings.highlightFreehand { a.points = [p] }
            return a
        case .text: return base(.text)
        case .step:
            var a = base(.step); a.number = session.document.nextStepNumber; return a
        case .select, .crop: return nil
        }
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)   // also commits an open text editor
        let p = imagePoint(event)
        let doc = session.document
        switch tool {
        case .select:
            if let sel = selectedAnnotation,
               let h = handleHit(in: sel.handles, at: p, radius: handleRadius) {
                drag = .resizing(sel.id, h, false); return
            }
            if let i = doc.hitIndex(at: p, tolerance: hitTolerance) {
                let a = doc.annotations[i]
                selectedID = a.id
                if event.clickCount == 2, a.kind == .text { beginEditing(a.id, isNew: false); return }
                drag = .moving(a.id, p, false)
            } else { selectedID = nil }

        case .text:
            if let i = doc.hitIndex(at: p, tolerance: hitTolerance), doc.annotations[i].kind == .text {
                selectedID = doc.annotations[i].id
                beginEditing(doc.annotations[i].id, isNew: false)
            } else if var a = makeAnnotation(.text, at: p) {
                a.start = p
                session.checkpoint()
                session.document.annotations.append(a)
                selectedID = a.id
                beginEditing(a.id, isNew: true)
            }

        case .step:
            if let a = makeAnnotation(.step, at: p) {
                session.checkpoint(); session.document.annotations.append(a); selectedID = a.id; changed()
            }

        case .crop:
            if let c = cropDraft, let h = handleHit(in: handlePoints(of: c), at: p, radius: handleRadius) {
                drag = .cropResize(h)
            } else {
                cropDraft = nil
                drag = .cropNew(clamp(p))
            }

        default:
            if let a = makeAnnotation(tool, at: p) {
                session.checkpoint()
                session.document.annotations.append(a)
                selectedID = a.id
                drag = .creating(a.id)
            }
        }
    }

    private func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), CGFloat(original.width)), y: min(max(p.y, 0), CGFloat(original.height)))
    }

    override func mouseDragged(with event: NSEvent) {
        let p = imagePoint(event)
        switch drag {
        case .none: break
        case .creating(let id):
            update(id) { a in
                if a.kind == .highlight, !a.points.isEmpty {
                    a.points.append(p); a.end = p
                } else { a.end = p }
            }
        case .moving(let id, let last, let did):
            let d = CGSize(width: p.x - last.x, height: p.y - last.y)
            if !did { session.checkpoint() }
            update(id) { $0 = $0.moved(by: d) }
            drag = .moving(id, p, true)
        case .resizing(let id, let h, let did):
            if !did { session.checkpoint() }
            update(id) { $0 = $0.resized(handle: h, to: p) }
            drag = .resizing(id, h, true)
        case .cropNew(let o):
            cropDraft = rectFrom(o, clamp(p))
        case .cropResize(let h):
            if let c = cropDraft { cropDraft = resizedRect(c, handle: h, to: clamp(p)).intersection(fullRect) }
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { drag = .none }
        switch drag {
        case .creating(let id):
            guard let a = session.document.annotations.first(where: { $0.id == id }) else { return }
            let tiny = a.isFreehand ? false : (a.points.count == 1 || hypot(a.end.x - a.start.x, a.end.y - a.start.y) < 3 / zoom)
            if tiny {
                session.cancelCheckpoint()    // restores the pre-gesture document
                selectedID = nil
            }
            changed()
        case .moving(_, _, let did), .resizing(_, _, let did):
            if did { changed() }
        default: break
        }
    }

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        if mods.isEmpty {
            switch event.keyCode {
            case 51, 117: deleteSelected(); return
            case 36, 76: if tool == .crop { applyCrop() }; return
            case 53:
                if tool == .crop { cropDraft = nil; onToolRequest?(.select) } else { selectedID = nil }
                return
            default: break
            }
            if let ch = event.charactersIgnoringModifiers, let t = EditorTool.forKey(ch) {
                onToolRequest?(t); return
            }
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option]) == .command,
              let k = event.charactersIgnoringModifiers?.lowercased() else { return super.performKeyEquivalent(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        switch k {
        case "s": commitEditing(); onCommand?(.save); return true
        case "z":
            if isEditingText { return super.performKeyEquivalent(with: event) }
            if shift { redo() } else { undo() }
            return true
        case "c":
            if isEditingText { return super.performKeyEquivalent(with: event) }
            onCommand?(.copy); return true
        case "+", "=": onCommand?(.zoomIn); return true
        case "-": onCommand?(.zoomOut); return true
        case "0": onCommand?(.fit); return true
        case "1": onCommand?(.actualSize); return true
        default: return super.performKeyEquivalent(with: event)
        }
    }

    func applyCrop() {
        guard let c = cropDraft?.standardized.integral.intersection(fullRect), c.width >= 4, c.height >= 4 else { return }
        session.mutate { $0.cropRect = (c == self.fullRect) ? nil : c }
        cropDraft = nil
        onToolRequest?(.select)
        refreshLayout(); changed()
    }

    // MARK: In-place text editing

    func beginEditing(_ id: UUID, isNew: Bool) {
        commitEditing()
        guard let a = session.document.annotations.first(where: { $0.id == id }) else { return }
        if !isNew { session.checkpoint() }
        editingID = id; editingIsNew = isNew; editingOriginalText = a.text

        let tv = NSTextView(frame: .zero)
        tv.isRichText = false
        tv.allowsUndo = true
        tv.drawsBackground = true
        tv.backgroundColor = a.textBackground
            ? NSColor(cgColor: (a.color.luminance > 0.6 ? RGBAColor(r: 0, g: 0, b: 0, a: 0.75) : RGBAColor(r: 1, g: 1, b: 1, a: 0.88)).cgColor) ?? .white
            : NSColor.white.withAlphaComponent(0.25)
        tv.font = NSFont.systemFont(ofSize: a.fontSize * zoom, weight: .medium)
        tv.textColor = NSColor(cgColor: a.color.cgColor)
        tv.insertionPointColor = tv.textColor ?? .black
        tv.textContainerInset = NSSize(width: textPadding * zoom, height: textPadding * zoom)
        tv.textContainer?.lineFragmentPadding = 0
        tv.textContainer?.widthTracksTextView = false
        tv.textContainer?.containerSize = NSSize(width: 100_000, height: 100_000)
        tv.isHorizontallyResizable = false; tv.isVerticallyResizable = false
        tv.string = a.text
        tv.delegate = self
        editor = tv
        addSubview(tv)
        layoutEditor()
        window?.makeFirstResponder(tv)
        tv.setSelectedRange(NSRange(location: (a.text as NSString).length, length: 0))
        needsDisplay = true
    }

    private func layoutEditor() {
        guard let tv = editor, let id = editingID,
              let a = session.document.annotations.first(where: { $0.id == id }) else { return }
        let size = textBoxSize(text: tv.string, fontSize: a.fontSize)
        let d = displayRect
        tv.frame = NSRect(x: (a.start.x - d.minX) * zoom, y: (a.start.y - d.minY) * zoom,
                          width: max(size.width * zoom, 40), height: size.height * zoom)
    }

    func textDidChange(_ notification: Notification) { layoutEditor() }

    func textDidEndEditing(_ notification: Notification) { commitEditing() }

    func textView(_ textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { commitEditing(); return true }
        if sel == #selector(NSResponder.insertNewline(_:)),
           !(NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false) { commitEditing(); return true }
        return false
    }

    /// Ends in-place text editing and stores the result in the document.
    func commitEditing() {
        guard let tv = editor, let id = editingID else { return }
        let text = tv.string
        let wasNew = editingIsNew, original = editingOriginalText
        editor = nil; editingID = nil
        tv.delegate = nil
        let responderIsEditor = window?.firstResponder === tv
        tv.removeFromSuperview()
        if responderIsEditor { window?.makeFirstResponder(self) }

        if text.isEmpty {
            if wasNew { session.cancelCheckpoint() }           // never really existed
            else { session.document.annotations.removeAll { $0.id == id } } // checkpoint kept: undoable delete
            selectedID = nil
        } else if text == original && !wasNew {
            session.cancelCheckpoint()
        } else {
            update(id) { $0.text = text }
        }
        changed()
    }
}
