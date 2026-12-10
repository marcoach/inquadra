import AppKit

/// Small panel that shows OCR-extracted text (selectable, editable) with a copy button.
/// The text is already on the clipboard when this appears; the button re-copies any edits.
@MainActor
final class OCRResultWindow {
    private var window: NSWindow?
    private weak var textView: NSTextView?

    func show(text: String) {
        let w = window ?? makeWindow()
        window = w
        textView?.string = text.isEmpty ? "(nessun testo riconosciuto)" : text
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        w.center()
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 320),
                         styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Testo estratto"
        w.isReleasedWhenClosed = false

        let content = NSView(frame: w.contentView!.bounds)
        content.autoresizingMask = [.width, .height]

        let scroll = NSScrollView(frame: NSRect(x: 12, y: 52, width: 456, height: 256))
        scroll.autoresizingMask = [.width, .height]
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        let textView = NSTextView(frame: NSRect(origin: .zero, size: scroll.contentSize))
        self.textView = textView
        textView.isEditable = true
        textView.isRichText = false
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.textContainer?.widthTracksTextView = true
        scroll.documentView = textView
        content.addSubview(scroll)

        let copy = NSButton(title: "Copia negli appunti", target: self, action: #selector(copyTapped))
        copy.frame = NSRect(x: 318, y: 12, width: 150, height: 30)
        copy.bezelStyle = .rounded
        copy.autoresizingMask = [.minXMargin, .maxYMargin]
        copy.keyEquivalent = "\r"
        content.addSubview(copy)

        w.contentView = content
        return w
    }

    @objc private func copyTapped() {
        guard let tv = textView else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(tv.string, forType: .string)
    }
}
