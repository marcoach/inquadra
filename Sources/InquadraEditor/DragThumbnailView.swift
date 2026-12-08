import AppKit

/// Small thumbnail that starts a file drag (PNG from `fileProvider`) into other apps.
final class DragThumbnailView: NSView, NSDraggingSource {
    var thumbnail: NSImage? { didSet { needsDisplay = true } }
    /// Called at drag start; returns the file to drag (nil = no drag).
    var fileProvider: (() -> URL?)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        toolTip = "Trascina l'immagine in un'altra app"
        wantsLayer = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor
        layer?.cornerRadius = 4
    }
    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: NSSize { NSSize(width: 56, height: 36) }

    override func draw(_ dirtyRect: NSRect) {
        guard let img = thumbnail else { return }
        let s = img.size
        guard s.width > 0, s.height > 0 else { return }
        let k = min(bounds.width / s.width, bounds.height / s.height)
        let r = NSRect(x: (bounds.width - s.width * k) / 2, y: (bounds.height - s.height * k) / 2,
                       width: s.width * k, height: s.height * k)
        img.draw(in: r)
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .copy }

    override func mouseDown(with event: NSEvent) {}

    override func mouseDragged(with event: NSEvent) {
        guard let url = fileProvider?() else { return }
        let item = NSPasteboardItem()
        item.setString(url.absoluteString, forType: .fileURL)
        let dragItem = NSDraggingItem(pasteboardWriter: item)
        dragItem.setDraggingFrame(bounds, contents: thumbnail)
        beginDraggingSession(with: [dragItem], event: event, source: self)
    }
}
