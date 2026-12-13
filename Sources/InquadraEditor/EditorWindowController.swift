import AppKit
import InquadraCore

@MainActor
final class EditorWindowController: NSObject, NSWindowDelegate {
    let original: CGImage
    let session: EditorSession
    let exporter: ImageExporting
    let onSave: (CGImage, Data) -> Void
    let itemTitle: String
    var onClose: (() -> Void)?

    private let window: NSWindow
    private let canvas: CanvasView
    private let scrollView = NSScrollView()
    private var toolButtons: [EditorTool: NSButton] = [:]
    private var swatches: [NSButton] = []
    private let colorWell = NSColorWell()
    private let strokeSlider = NSSlider(value: 4, minValue: 1, maxValue: 24, target: nil, action: nil)
    private let fontSlider = NSSlider(value: 28, minValue: 10, maxValue: 120, target: nil, action: nil)
    private let fillCheck = NSButton(checkboxWithTitle: "Riempimento / sfondo", target: nil, action: nil)
    private let blurPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let highlightPopup = NSPopUpButton(frame: .zero, pullsDown: false)
    private let zoomLabel = NSTextField(labelWithString: "100%")
    /// Short confirmation shown in the bottom bar (e.g. after Salva), cleared after a few seconds.
    private let statusLabel = NSTextField(labelWithString: "")
    private var statusClearWork: DispatchWorkItem?
    private let undoButton = NSButton(title: "Annulla", target: nil, action: nil)
    private let redoButton = NSButton(title: "Ripeti", target: nil, action: nil)
    private let removeCropButton = NSButton(title: "Rimuovi ritaglio", target: nil, action: nil)
    private let thumbnail = DragThumbnailView(frame: NSRect(x: 0, y: 0, width: 56, height: 36))
    private var thumbWork: DispatchWorkItem?
    private var previousColor: RGBAColor?

    init(original: CGImage, annotationsData: Data?, title: String, exporter: ImageExporting,
         onSave: @escaping (CGImage, Data) -> Void) {
        self.original = original
        self.exporter = exporter
        self.onSave = onSave
        self.itemTitle = title
        var doc = annotationsData.flatMap(Document.decode)
            ?? Document(canvasSize: CGSize(width: original.width, height: original.height))
        doc.canvasSize = CGSize(width: original.width, height: original.height)
        self.session = EditorSession(document: doc)
        self.canvas = CanvasView(original: original, session: session)
        self.window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 720),
                               styleMask: [.titled, .closable, .miniaturizable, .resizable],
                               backing: .buffered, defer: false)
        super.init()
        buildUI()
        wire()
        window.title = title
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.minSize = NSSize(width: 760, height: 480)
        window.center()
    }

    func show() {
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
        DispatchQueue.main.async { [self] in fitZoom(); refreshThumbnail() }
    }

    // MARK: UI construction

    private func buildUI() {
        // Tools row
        let toolRow = NSStackView()
        toolRow.spacing = 4
        for t in EditorTool.allCases {
            let b = NSButton(frame: .zero)
            b.setButtonType(.pushOnPushOff)
            b.bezelStyle = .texturedRounded
            if let img = NSImage(systemSymbolName: t.symbol, accessibilityDescription: t.title) {
                b.image = img
            } else { b.title = t.title }
            b.toolTip = "\(t.title) (\(t.key.uppercased()))"
            b.target = self; b.action = #selector(toolPressed(_:))
            b.identifier = NSUserInterfaceItemIdentifier(t.rawValue)
            toolButtons[t] = b
            toolRow.addArrangedSubview(b)
        }
        toolRow.addArrangedSubview(NSBox.separator())
        for (title, sel) in [("Adatta", #selector(fitPressed)), ("100%", #selector(actualPressed)),
                             ("−", #selector(zoomOutPressed)), ("+", #selector(zoomInPressed))] {
            let b = NSButton(title: title, target: self, action: sel)
            b.bezelStyle = .rounded
            toolRow.addArrangedSubview(b)
        }
        zoomLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        toolRow.addArrangedSubview(zoomLabel)

        // Options row
        let optRow = NSStackView()
        optRow.spacing = 6
        for (i, c) in RGBAColor.palette.enumerated() {
            let b = NSButton(frame: NSRect(x: 0, y: 0, width: 20, height: 20))
            b.isBordered = false; b.title = ""
            b.wantsLayer = true
            b.layer?.backgroundColor = c.cgColor
            b.layer?.cornerRadius = 10
            b.layer?.borderWidth = 1; b.layer?.borderColor = NSColor.separatorColor.cgColor
            b.tag = i; b.target = self; b.action = #selector(swatchPressed(_:))
            b.toolTip = "Colore"
            b.widthAnchor.constraint(equalToConstant: 20).isActive = true
            b.heightAnchor.constraint(equalToConstant: 20).isActive = true
            swatches.append(b); optRow.addArrangedSubview(b)
        }
        colorWell.color = NSColor(cgColor: RGBAColor.red.cgColor) ?? .red
        colorWell.target = self; colorWell.action = #selector(colorWellChanged(_:))
        colorWell.widthAnchor.constraint(equalToConstant: 36).isActive = true
        optRow.addArrangedSubview(colorWell)
        optRow.addArrangedSubview(NSTextField(labelWithString: "Spessore"))
        strokeSlider.widthAnchor.constraint(equalToConstant: 100).isActive = true
        strokeSlider.isContinuous = false
        strokeSlider.target = self; strokeSlider.action = #selector(strokeChanged)
        optRow.addArrangedSubview(strokeSlider)
        optRow.addArrangedSubview(NSTextField(labelWithString: "Testo"))
        fontSlider.widthAnchor.constraint(equalToConstant: 100).isActive = true
        fontSlider.isContinuous = false
        fontSlider.target = self; fontSlider.action = #selector(fontChanged)
        optRow.addArrangedSubview(fontSlider)
        fillCheck.target = self; fillCheck.action = #selector(fillChanged)
        optRow.addArrangedSubview(fillCheck)
        blurPopup.addItems(withTitles: BlurMode.allCases.map(\.displayName))
        blurPopup.target = self; blurPopup.action = #selector(blurModeChanged)
        blurPopup.toolTip = "Modalità sfocatura"
        optRow.addArrangedSubview(blurPopup)
        highlightPopup.addItems(withTitles: ["Pennello", "Rettangolo"])
        highlightPopup.target = self; highlightPopup.action = #selector(highlightModeChanged)
        highlightPopup.toolTip = "Forma evidenziatore"
        optRow.addArrangedSubview(highlightPopup)

        // Canvas
        scrollView.documentView = canvas
        scrollView.hasVerticalScroller = true; scrollView.hasHorizontalScroller = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.underPageBackgroundColor
        scrollView.setContentHuggingPriority(.defaultLow, for: .vertical)

        // Bottom bar
        let bottom = NSStackView()
        bottom.spacing = 8
        undoButton.target = self; undoButton.action = #selector(undoPressed)
        redoButton.target = self; redoButton.action = #selector(redoPressed)
        removeCropButton.target = self; removeCropButton.action = #selector(removeCropPressed)
        for b in [undoButton, redoButton, removeCropButton] { b.bezelStyle = .rounded; bottom.addArrangedSubview(b) }
        statusLabel.textColor = .systemGreen
        bottom.addArrangedSubview(statusLabel)
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        bottom.addArrangedSubview(spacer)
        bottom.addArrangedSubview(NSTextField(labelWithString: "Trascina"))
        thumbnail.widthAnchor.constraint(equalToConstant: 56).isActive = true
        thumbnail.heightAnchor.constraint(equalToConstant: 36).isActive = true
        thumbnail.fileProvider = { [weak self] in self?.temporaryFileForDrag() }
        bottom.addArrangedSubview(thumbnail)
        let export = NSButton(title: "Esporta…", target: self, action: #selector(exportPressed))
        let copy = NSButton(title: "Copia", target: self, action: #selector(copyPressed))
        let save = NSButton(title: "Salva", target: self, action: #selector(savePressed))
        save.bezelStyle = .rounded; save.keyEquivalent = ""
        save.toolTip = "Salva le modifiche nella libreria di Inquadra"
        export.toolTip = "Esporta l'immagine su un file (PNG, JPEG, PDF)"
        copy.toolTip = "Copia l'immagine negli appunti"
        for b in [export, copy, save] { b.bezelStyle = .rounded; bottom.addArrangedSubview(b) }

        let root = NSStackView(views: [toolRow, optRow, scrollView, bottom])
        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 8
        root.edgeInsets = NSEdgeInsets(top: 8, left: 10, bottom: 8, right: 10)
        scrollView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        let content = NSView()
        content.addSubview(root)
        root.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            root.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            root.topAnchor.constraint(equalTo: content.topAnchor),
            root.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            scrollView.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -20),
            bottom.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -20),
        ])
        window.contentView = content
        window.setContentSize(NSSize(width: 1000, height: 720))
        setTool(.select)
        syncControlsFromSettings()
        updateHistoryButtons()
    }

    private func wire() {
        canvas.onChange = { [weak self] in self?.documentChanged() }
        canvas.onSelectionChange = { [weak self] a in self?.selectionChanged(a) }
        canvas.onToolRequest = { [weak self] t in self?.setTool(t) }
        canvas.onCommand = { [weak self] c in
            guard let self else { return }
            switch c {
            case .save: self.doSave()
            case .copy: self.doCopy()
            case .zoomIn: self.zoomBy(1.25)
            case .zoomOut: self.zoomBy(0.8)
            case .fit: self.fitZoom()
            case .actualSize: self.actualSize()
            }
        }
    }

    // MARK: State sync

    private func setTool(_ t: EditorTool) {
        if t == .highlight, canvas.tool != .highlight {
            previousColor = canvas.settings.color
            canvas.settings.color = .yellow
        } else if t != .highlight, canvas.tool == .highlight, let c = previousColor {
            canvas.settings.color = c; previousColor = nil
        }
        canvas.tool = t
        for (k, b) in toolButtons { b.state = (k == t) ? .on : .off }
        syncControlsFromSettings()
        window.makeFirstResponder(canvas)
    }

    private func syncControlsFromSettings() {
        let s = canvas.settings
        colorWell.color = NSColor(cgColor: s.color.cgColor) ?? .red
        strokeSlider.doubleValue = Double(s.strokeWidth)
        fontSlider.doubleValue = Double(s.fontSize)
        fillCheck.state = s.fill ? .on : .off
        blurPopup.selectItem(at: BlurMode.allCases.firstIndex(of: s.blurMode) ?? 0)
        highlightPopup.selectItem(at: s.highlightFreehand ? 0 : 1)
        blurPopup.isHidden = canvas.tool != .blur
        highlightPopup.isHidden = canvas.tool != .highlight
    }

    private func selectionChanged(_ a: Annotation?) {
        guard let a = a else { return }
        canvas.settings.color = a.color
        canvas.settings.strokeWidth = a.strokeWidth
        if a.kind == .text { canvas.settings.fontSize = a.fontSize; canvas.settings.fill = a.textBackground }
        if a.kind == .rectangle || a.kind == .ellipse { canvas.settings.fill = a.filled }
        syncControlsFromSettings()
    }

    private func documentChanged() {
        updateHistoryButtons()
        window.isDocumentEdited = session.isDirty
        removeCropButton.isHidden = session.document.cropRect == nil
        thumbWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.refreshThumbnail() }
        thumbWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }

    private func updateHistoryButtons() {
        undoButton.isEnabled = session.canUndo
        redoButton.isEnabled = session.canRedo
        removeCropButton.isHidden = session.document.cropRect == nil
    }

    private func refreshThumbnail() {
        let img = render(original: original, document: session.document)
        thumbnail.thumbnail = NSImage(cgImage: img, size: NSSize(width: 112, height: 72))
    }

    private func renderedImage() -> CGImage {
        canvas.commitEditing()
        return render(original: original, document: session.document)
    }

    private func updateZoomLabel() {
        let scale = window.backingScaleFactor
        zoomLabel.stringValue = "\(Int((canvas.zoom * scale * 100).rounded()))%"
    }

    // MARK: Zoom

    private func fitZoom() {
        canvas.setZoom(canvas.fitZoom(in: scrollView.contentSize)); updateZoomLabel()
    }
    private func actualSize() { canvas.setZoom(1 / window.backingScaleFactor); updateZoomLabel() }
    private func zoomBy(_ f: CGFloat) { canvas.setZoom(canvas.zoom * f); updateZoomLabel() }

    // MARK: Actions

    @objc private func toolPressed(_ s: NSButton) {
        if let id = s.identifier?.rawValue, let t = EditorTool(rawValue: id) { setTool(t) }
    }
    @objc private func fitPressed() { fitZoom() }
    @objc private func actualPressed() { actualSize() }
    @objc private func zoomOutPressed() { zoomBy(0.8) }
    @objc private func zoomInPressed() { zoomBy(1.25) }
    @objc private func undoPressed() { canvas.undo() }
    @objc private func redoPressed() { canvas.redo() }
    @objc private func removeCropPressed() { canvas.removeCrop() }

    private func applyColor(_ c: RGBAColor) {
        canvas.settings.color = c
        colorWell.color = NSColor(cgColor: c.cgColor) ?? .red
        canvas.modifySelected { $0.color = c }
    }
    @objc private func swatchPressed(_ s: NSButton) { applyColor(RGBAColor.palette[s.tag]) }
    @objc private func colorWellChanged(_ s: NSColorWell) {
        let c = s.color.usingColorSpace(.sRGB) ?? .red
        applyColor(RGBAColor(r: Double(c.redComponent), g: Double(c.greenComponent),
                             b: Double(c.blueComponent), a: Double(c.alphaComponent)))
    }
    @objc private func strokeChanged() {
        let v = CGFloat(strokeSlider.doubleValue)
        canvas.settings.strokeWidth = v
        canvas.modifySelected { $0.strokeWidth = v }
    }
    @objc private func fontChanged() {
        let v = CGFloat(fontSlider.doubleValue)
        canvas.settings.fontSize = v
        if canvas.selectedAnnotation?.kind == .text { canvas.modifySelected { $0.fontSize = v } }
    }
    @objc private func fillChanged() {
        let on = fillCheck.state == .on
        canvas.settings.fill = on
        if let k = canvas.selectedAnnotation?.kind {
            if k == .text { canvas.modifySelected { $0.textBackground = on } }
            else if k == .rectangle || k == .ellipse { canvas.modifySelected { $0.filled = on } }
        }
    }
    @objc private func blurModeChanged() {
        let m = BlurMode.allCases[max(0, blurPopup.indexOfSelectedItem)]
        canvas.settings.blurMode = m
        if canvas.selectedAnnotation?.kind == .blur {
            canvas.modifySelected { $0.blurMode = m; $0.blurAmount = m == .pixelate ? 14 : 10 }
        }
    }
    @objc private func highlightModeChanged() { canvas.settings.highlightFreehand = highlightPopup.indexOfSelectedItem == 0 }

    @objc private func savePressed() { doSave() }
    @objc private func copyPressed() { doCopy() }
    @objc private func exportPressed() { _ = exporter.saveWithPanel(renderedImage(), suggestedName: itemTitle) }

    private func doSave() {
        let img = renderedImage()
        guard let data = try? session.document.encoded() else { return }
        onSave(img, data)
        session.markSaved()
        window.isDocumentEdited = false
        flashStatus("✓ Salvato nella libreria")
    }

    private func flashStatus(_ text: String) {
        statusLabel.stringValue = text
        statusClearWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.statusLabel.stringValue = "" }
        statusClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: work)
    }
    private func doCopy() { exporter.copyToPasteboard(renderedImage()) }

    private func temporaryFileForDrag() -> URL? {
        try? exporter.temporaryFile(for: renderedImage(), name: itemTitle)
    }

    // MARK: NSWindowDelegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        canvas.commitEditing()
        guard session.isDirty else { return true }
        let alert = NSAlert()
        alert.messageText = "Salvare le modifiche?"
        alert.informativeText = "Le modifiche a \"\(itemTitle)\" andranno perse se non le salvi."
        alert.addButton(withTitle: "Salva")
        alert.addButton(withTitle: "Non salvare")
        alert.addButton(withTitle: "Annulla")
        switch alert.runModal() {
        case .alertFirstButtonReturn: doSave(); return true
        case .alertSecondButtonReturn: return true
        default: return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        thumbWork?.cancel()
        window.delegate = nil
        onClose?()
        onClose = nil
    }
}

private extension NSBox {
    static func separator() -> NSBox {
        let b = NSBox(); b.boxType = .separator
        b.widthAnchor.constraint(equalToConstant: 1).isActive = true
        b.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return b
    }
}
