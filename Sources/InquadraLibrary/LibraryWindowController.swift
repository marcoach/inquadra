import AppKit
import InquadraCore

private final class GridView: NSCollectionView {
    var onActivate: (() -> Void)?
    var onDelete: (() -> Void)?
    var menuProvider: (() -> NSMenu?)?

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onActivate?()          // Return / Enter
        case 51, 117: onDelete?()           // Backspace / Forward delete
        default: super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let p = convert(event.locationInWindow, from: nil)
        if let ip = indexPathForItem(at: p) {
            if !selectionIndexPaths.contains(ip) { selectionIndexPaths = [ip] }
            return menuProvider?()
        }
        return nil
    }
}

private final class ThumbItemView: NSView {
    var onDoubleClick: (() -> Void)?
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)
        if event.clickCount == 2 { onDoubleClick?() }
    }
}

private final class ThumbItem: NSCollectionViewItem {
    static let id = NSUserInterfaceItemIdentifier("ThumbItem")
    let thumb = NSImageView()
    let titleLabel = NSTextField(labelWithString: "")
    let dateLabel = NSTextField(labelWithString: "")
    var onDoubleClick: (() -> Void)?

    override var isSelected: Bool {
        didSet {
            view.layer?.backgroundColor = isSelected ? NSColor.selectedContentBackgroundColor.withAlphaComponent(0.35).cgColor : NSColor.clear.cgColor
        }
    }

    override func loadView() {
        let v = ThumbItemView()
        v.wantsLayer = true
        v.layer?.cornerRadius = 6
        v.onDoubleClick = { [weak self] in self?.onDoubleClick?() }
        thumb.imageScaling = .scaleProportionallyUpOrDown
        thumb.wantsLayer = true
        titleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.alignment = .center
        dateLabel.font = .systemFont(ofSize: 10)
        dateLabel.textColor = .secondaryLabelColor
        dateLabel.alignment = .center
        for s in [thumb, titleLabel, dateLabel] { s.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(s) }
        NSLayoutConstraint.activate([
            thumb.topAnchor.constraint(equalTo: v.topAnchor, constant: 6),
            thumb.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
            thumb.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
            thumb.heightAnchor.constraint(equalToConstant: 150),
            titleLabel.topAnchor.constraint(equalTo: thumb.bottomAnchor, constant: 4),
            titleLabel.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
            titleLabel.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
            dateLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 1),
            dateLabel.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 6),
            dateLabel.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -6),
        ])
        view = v
    }
}

@MainActor
public final class LibraryWindowController: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate, NSSearchFieldDelegate {
    private let store: LibraryStoring
    private let exporter: ImageExporting
    private let onOpen: (CaptureItem) -> Void

    private var window: NSWindow?
    private let searchField = NSSearchField()
    private let grid = GridView()
    private var visible: [CaptureItem] = []
    private var observer: NSObjectProtocol?

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    public init(store: LibraryStoring, exporter: ImageExporting, onOpen: @escaping (CaptureItem) -> Void) {
        self.store = store
        self.exporter = exporter
        self.onOpen = onOpen
        super.init()
        observer = NotificationCenter.default.addObserver(forName: .inquadraLibraryChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    deinit { if let o = observer { NotificationCenter.default.removeObserver(o) } }

    public func show() {
        if window == nil { buildWindow() }
        reload()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    // MARK: UI

    private func buildWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 600),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Libreria Inquadra"
        w.isReleasedWhenClosed = false
        w.center()
        w.setFrameAutosaveName("InquadraLibraryWindow")

        searchField.placeholderString = "Cerca per titolo o tag"
        searchField.delegate = self
        searchField.translatesAutoresizingMaskIntoConstraints = false

        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 180, height: 200)
        layout.minimumInteritemSpacing = 8
        layout.minimumLineSpacing = 8
        layout.sectionInset = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        grid.collectionViewLayout = layout
        grid.dataSource = self
        grid.delegate = self
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.register(ThumbItem.self, forItemWithIdentifier: ThumbItem.id)
        grid.setDraggingSourceOperationMask(.copy, forLocal: false)
        grid.onActivate = { [weak self] in self?.openSelected() }
        grid.onDelete = { [weak self] in self?.deleteSelected() }
        grid.menuProvider = { [weak self] in self?.makeMenu() }

        let scroll = NSScrollView()
        scroll.documentView = grid
        scroll.hasVerticalScroller = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(searchField)
        content.addSubview(scroll)
        NSLayoutConstraint.activate([
            searchField.topAnchor.constraint(equalTo: content.topAnchor, constant: 10),
            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        w.contentView = content
        window = w
    }

    private func reload() {
        let q = searchField.stringValue
        if let s = store as? LibraryStore {
            visible = s.search(q)
        } else {
            let f = { (s: String) in s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
            let nq = f(q.trimmingCharacters(in: .whitespaces))
            visible = nq.isEmpty ? store.items : store.items.filter { f($0.title).contains(nq) || $0.tags.contains { f($0).contains(nq) } }
        }
        grid.reloadData()
    }

    public func controlTextDidChange(_ obj: Notification) { reload() }

    // MARK: Data source

    public func collectionView(_ cv: NSCollectionView, numberOfItemsInSection section: Int) -> Int { visible.count }

    public func collectionView(_ cv: NSCollectionView, itemForRepresentedObjectAt ip: IndexPath) -> NSCollectionViewItem {
        let item = cv.makeItem(withIdentifier: ThumbItem.id, for: ip) as! ThumbItem
        let c = visible[ip.item]
        item.titleLabel.stringValue = c.title
        item.dateLabel.stringValue = Self.dateFormatter.string(from: c.createdAt)
        let cg = (store as? LibraryStore)?.thumbnail(for: c) ?? store.displayImage(for: c)
        item.thumb.image = cg.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        item.onDoubleClick = { [weak self, id = c.id] in
            guard let self, let it = self.visible.first(where: { $0.id == id }) else { return }
            self.onOpen(it)
        }
        return item
    }

    // MARK: Drag out

    public func collectionView(_ cv: NSCollectionView, pasteboardWriterForItemAt ip: IndexPath) -> NSPasteboardWriting? {
        guard ip.item < visible.count else { return nil }
        return fileURL(for: visible[ip.item]).map { $0 as NSURL }
    }

    private func fileURL(for item: CaptureItem) -> URL? {
        if let s = store as? LibraryStore { return s.displayFileURL(for: item) }
        guard let img = store.displayImage(for: item) else { return nil }
        return try? exporter.temporaryFile(for: img, name: item.title)
    }

    // MARK: Actions

    private var selectedItems: [CaptureItem] {
        grid.selectionIndexPaths.sorted().compactMap { $0.item < visible.count ? visible[$0.item] : nil }
    }

    private func makeMenu() -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ sel: Selector) {
            let mi = NSMenuItem(title: t, action: sel, keyEquivalent: "")
            mi.target = self
            m.addItem(mi)
        }
        let single = selectedItems.count == 1
        if single {
            add("Apri", #selector(openSelected))
            add("Rinomina…", #selector(renameSelected))
            add("Modifica tag…", #selector(editTags))
            add("Copia", #selector(copySelected))
            add("Esporta…", #selector(exportSelected))
            add("Mostra nel Finder", #selector(revealSelected))
            m.addItem(.separator())
        }
        add("Elimina", #selector(deleteSelected))
        return m
    }

    @objc private func openSelected() {
        if let i = selectedItems.first { onOpen(i) }
    }

    @objc private func copySelected() {
        if let i = selectedItems.first, let img = store.displayImage(for: i) { exporter.copyToPasteboard(img) }
    }

    @objc private func exportSelected() {
        guard let i = selectedItems.first, let img = store.displayImage(for: i) else { return }
        _ = exporter.saveWithPanel(img, suggestedName: i.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "."))
    }

    @objc private func revealSelected() {
        guard let i = selectedItems.first, let u = fileURL(for: i) else { return }
        NSWorkspace.shared.activateFileViewerSelecting([u])
    }

    @objc private func renameSelected() {
        guard var i = selectedItems.first else { return }
        guard let v = prompt(title: "Rinomina", message: "Nuovo titolo:", initial: i.title) else { return }
        let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        i.title = t
        save(i)
    }

    @objc private func editTags() {
        guard var i = selectedItems.first else { return }
        guard let v = prompt(title: "Modifica tag", message: "Tag separati da virgola:", initial: i.tags.joined(separator: ", ")) else { return }
        i.tags = v.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        save(i)
    }

    private func save(_ item: CaptureItem) {
        do { try store.update(item) } catch { NSAlert(error: error).runModal() }
    }

    @objc private func deleteSelected() {
        let sel = selectedItems
        guard !sel.isEmpty else { return }
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = sel.count == 1 ? "Eliminare questa cattura?" : "Eliminare \(sel.count) catture?"
        a.informativeText = "L'operazione non può essere annullata."
        a.addButton(withTitle: "Elimina")
        a.addButton(withTitle: "Annulla")
        guard a.runModal() == .alertFirstButtonReturn else { return }
        for i in sel {
            do { try store.delete(id: i.id) } catch { NSAlert(error: error).runModal(); break }
        }
    }

    private func prompt(title: String, message: String, initial: String) -> String? {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = message
        let f = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        f.stringValue = initial
        a.accessoryView = f
        a.addButton(withTitle: "OK")
        a.addButton(withTitle: "Annulla")
        a.window.initialFirstResponder = f
        return a.runModal() == .alertFirstButtonReturn ? f.stringValue : nil
    }
}
