import AppKit

/// Small floating panel shown during the capture session. It starts on a FIXED capture with
/// [Annulla] [OK] [Scroll]: OK keeps the fixed shot, Scroll switches to scrolling and becomes STOP.
/// The logic lives in `ScrollPanelState` (unit-tested); this class only renders it.
@MainActor
final class ScrollPanel: NSObject {
    typealias Outcome = ScrollPanelState.Outcome
    private(set) var state: ScrollPanelState
    var outcome: Outcome? { state.outcome }
    /// True once the user pressed Scroll (or the dedicated command started scrolling).
    var scrollRequested: Bool { state.isScrolling }

    private let panel: NSPanel
    private let preview = NSImageView()
    private let status = NSTextField(labelWithString: "")
    private let label = NSTextField(wrappingLabelWithString: "")
    private let dot = NSTextField(labelWithString: "●")
    private var okButton: NSButton!
    private var scrollButton: NSButton!
    private var buttonsRow: NSStackView!
    private var blink: Timer?
    private var frames = 0

    /// Generous fixed size so all three buttons always fit (never clipped), like Windows (470×172).
    static let panelSize = NSSize(width: 470, height: 172)

    init(avoiding rect: CGRect, on screen: NSScreen) {
        state = ScrollPanelState()
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.panelSize),
                        styleMask: [.titled, .nonactivatingPanel, .hudWindow],
                        backing: .buffered, defer: false)
        super.init()
        panel.title = "Cattura"
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Never appears in captures (it is on screen during the repeated frame grabs).
        panel.sharingType = .none

        label.preferredMaxLayoutWidth = 320
        label.alignment = .center

        let cancel = NSButton(title: "Annulla", target: self, action: #selector(cancelTapped))
        cancel.bezelStyle = .rounded
        cancel.controlSize = .large
        cancel.keyEquivalent = "\u{1b}"
        okButton = Self.coloredButton("OK", color: .systemGreen, target: self, action: #selector(okTapped))
        scrollButton = Self.coloredButton("Scroll", color: .systemBlue, target: self, action: #selector(scrollTapped))
        let buttons = NSStackView(views: [cancel, okButton, scrollButton]); buttons.spacing = 10
        buttonsRow = buttons

        // Live micro preview of what has been captured so far.
        preview.imageScaling = .scaleProportionallyUpOrDown
        preview.imageAlignment = .alignTop
        preview.wantsLayer = true
        preview.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.25).cgColor
        preview.layer?.borderColor = NSColor.white.withAlphaComponent(0.35).cgColor
        preview.layer?.borderWidth = 1
        preview.layer?.cornerRadius = 4
        preview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([preview.widthAnchor.constraint(equalToConstant: 86),
                                     preview.heightAnchor.constraint(equalToConstant: 120)])

        dot.textColor = .systemRed
        dot.font = .systemFont(ofSize: 13, weight: .bold)
        status.font = .systemFont(ofSize: 12, weight: .semibold)
        let statusRow = NSStackView(views: [dot, status]); statusRow.spacing = 4

        let right = NSStackView(views: [statusRow, label, buttons])
        right.orientation = .vertical; right.alignment = .centerX; right.spacing = 10
        let stack = NSStackView(views: [preview, right])
        stack.orientation = .horizontal; stack.alignment = .centerY; stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 14, bottom: 12, right: 16)
        panel.contentView = stack
        render()
        panel.setContentSize(NSSize(width: max(Self.panelSize.width, stack.fittingSize.width),
                                    height: max(Self.panelSize.height, stack.fittingSize.height)))

        blink = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state.isScrolling else { return }
                self.dot.alphaValue = self.dot.alphaValue > 0.5 ? 0.2 : 1
            }
        }

        let f = PanelPlacement.frame(panelSize: panel.frame.size, region: rect, visible: screen.visibleFrame)
        panel.setFrameOrigin(f.origin)
        panel.orderFrontRegardless()
    }

    private static func coloredButton(_ title: String, color: NSColor, target: AnyObject, action: Selector) -> NSButton {
        let b = NSButton(title: title, target: target, action: action)
        b.bezelStyle = .rounded
        b.controlSize = .large
        setTitle(b, title, color: color)
        return b
    }

    private static func setTitle(_ b: NSButton, _ title: String, color: NSColor) {
        b.bezelColor = color
        b.contentTintColor = .white
        b.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .bold), .foregroundColor: NSColor.white])
    }

    /// Applies the current state to the controls.
    private func render() {
        label.stringValue = state.message
        status.stringValue = state.status(frames: frames)
        okButton.isHidden = !state.showsOK
        Self.setTitle(scrollButton, state.scrollButtonTitle, color: state.isScrolling ? .systemRed : .systemBlue)
        // Return triggers the default action: OK while fixed, STOP once scrolling.
        okButton.keyEquivalent = state.isScrolling ? "" : "\r"
        scrollButton.keyEquivalent = state.isScrolling ? "\r" : ""
        dot.alphaValue = state.isScrolling ? 1 : 0.2
    }

    /// Switches to scrolling (Scroll button, or the dedicated "Cattura Scorrimento" command).
    func startScrolling() {
        guard !state.isScrolling else { return }
        state.startScrolling()
        render()
    }

    /// Enter/Return: OK while fixed, STOP once scrolling.
    func defaultAction() { state.defaultAction() }

    /// Updates the live preview and the frame counter.
    func update(preview image: CGImage?, frames: Int) {
        if let image { preview.image = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)) }
        self.frames = frames
        status.stringValue = state.status(frames: frames)
    }

    /// After STOP: immediate feedback while the frames are being stitched (that can take a few seconds with
    /// many frames, and the panel stays on screen meanwhile: without it STOP/Return looked ignored).
    func showFinishing() {
        blink?.invalidate(); blink = nil
        dot.alphaValue = 1
        status.stringValue = "Unione in corso…"
        label.stringValue = "Sto unendo \(frames) fotogrammi."
        buttonsRow.isHidden = true
        okButton.keyEquivalent = ""
        scrollButton.keyEquivalent = ""
        panel.displayIfNeeded()
    }

    @objc private func okTapped() { state.finish(.ok) }
    @objc private func scrollTapped() {
        let wasScrolling = state.isScrolling
        state.scrollOrStop()
        if !wasScrolling { render() }
    }
    @objc private func cancelTapped() { state.finish(.cancel) }
    func finish(_ o: Outcome) { state.finish(o) }
    func close() {
        blink?.invalidate(); blink = nil
        panel.orderOut(nil); panel.close()
    }
}
