import AppKit

/// Small floating panel shown during the capture session (STOP / Annulla).
@MainActor
final class ScrollPanel: NSObject {
    enum Outcome { case done, cancel }
    private(set) var outcome: Outcome?
    private let panel: NSPanel
    private let preview = NSImageView()
    private let status = NSTextField(labelWithString: "")
    private let dot = NSTextField(labelWithString: "●")
    private var blink: Timer?

    init(avoiding rect: CGRect, on screen: NSScreen) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 120),
                        styleMask: [.titled, .nonactivatingPanel, .hudWindow],
                        backing: .buffered, defer: false)
        super.init()
        panel.title = "Cattura"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.sharingType = .none

        let label = NSTextField(wrappingLabelWithString: "Scorri se vuoi catturare più contenuto, poi premi STOP")
        label.preferredMaxLayoutWidth = 308
        label.alignment = .center

        let stop = NSButton(title: "STOP", target: self, action: #selector(doneTapped))
        stop.bezelStyle = .rounded
        stop.controlSize = .large
        stop.bezelColor = .systemRed
        stop.contentTintColor = .white
        stop.attributedTitle = NSAttributedString(string: "STOP", attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .bold), .foregroundColor: NSColor.white])
        stop.keyEquivalent = "\r"
        let cancel = NSButton(title: "Annulla", target: self, action: #selector(cancelTapped))
        cancel.controlSize = .large
        let buttons = NSStackView(views: [cancel, stop]); buttons.spacing = 10
        // Live micro preview of what has been captured so far.
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.imageAlignment = .alignTop
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor
        preview.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        preview.layer?.borderWidth = 1
        preview.layer?.cornerRadius = 4
        preview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([preview.widthAnchor.constraint(equalToConstant: 90),
                                     preview.heightAnchor.constraint(equalToConstant: 130)])

        dot.textColor = .systemRed
        dot.font = .systemFont(ofSize: 13, weight: .bold)
        status.font = .systemFont(ofSize: 12, weight: .semibold)
        status.stringValue = "Cattura in corso…"
        let statusRow = NSStackView(views: [dot, status]); statusRow.spacing = 4

        let right = NSStackView(views: [statusRow, label, buttons])
        right.orientation = .vertical; right.alignment = .centerX; right.spacing = 10
        let stack = NSStackView(views: [preview, right])
        stack.orientation = .horizontal; stack.alignment = .centerY; stack.spacing = 14
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 16)
        panel.contentView = stack
        panel.setContentSize(NSSize(width: 440, height: max(stack.fittingSize.height, 154)))

        blink = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dot.alphaValue = (self?.dot.alphaValue ?? 1) > 0.5 ? 0.2 : 1 }
        }

        let f = PanelPlacement.frame(panelSize: panel.frame.size, region: rect, visible: screen.visibleFrame)
        panel.setFrameOrigin(f.origin)
        panel.orderFrontRegardless()
    }

    /// Updates the live preview and the frame counter.
    func update(preview image: CGImage?, frames: Int) {
        if let image { preview.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)) }
        status.stringValue = frames <= 1 ? "Cattura in corso…" : "Cattura in corso · \(frames) fotogrammi"
    }

    @objc private func doneTapped() { outcome = .done }
    @objc private func cancelTapped() { outcome = .cancel }
    func finish(_ o: Outcome) { if outcome == nil { outcome = o } }
    func close() {
        blink?.invalidate(); blink = nil
        panel.orderOut(nil); panel.close()
    }
}
