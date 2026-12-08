import AppKit
import InquadraCore

@MainActor
public final class LibraryStore: LibraryStoring {
    public let folder: URL
    public private(set) var items: [CaptureItem] = []

    private let thumbnailCache = NSCache<NSString, CGImage>()
    private var indexURL: URL { folder.appendingPathComponent("index.json") }
    private var imagesURL: URL { folder.appendingPathComponent("images", isDirectory: true) }

    public static let thumbnailMaxPixel = 256

    public init(folder: URL) {
        self.folder = folder
        loadIndex()
    }

    public static func defaultFolder() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Pictures", isDirectory: true)
            .appendingPathComponent("Inquadra", isDirectory: true)
    }

    // MARK: Coding

    private static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    private static func makeDecoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    private func loadIndex() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: indexURL.path) else { return }
        do {
            let data = try Data(contentsOf: indexURL)
            items = try Self.makeDecoder().decode([CaptureItem].self, from: data)
            items.sort { $0.createdAt > $1.createdAt }
        } catch {
            items = []
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = folder.appendingPathComponent("index.corrupt-\(stamp).json")
            try? fm.removeItem(at: backup)
            try? fm.moveItem(at: indexURL, to: backup)
        }
    }

    private func persist() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let data = try Self.makeEncoder().encode(items)
        try data.write(to: indexURL, options: .atomic)
    }

    private func notify() {
        NotificationCenter.default.post(name: .inquadraLibraryChanged, object: self)
    }

    private func ensureImagesDir() throws {
        try FileManager.default.createDirectory(at: imagesURL, withIntermediateDirectories: true)
    }

    public func fileURL(_ relative: String) -> URL { folder.appendingPathComponent(relative) }

    private static func defaultTitle(for date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "it_IT")
        f.dateFormat = "dd/MM/yyyy HH:mm:ss"
        return "Cattura " + f.string(from: date)
    }

    // MARK: LibraryStoring

    @discardableResult
    public func add(image: CGImage, mode: CaptureMode) throws -> CaptureItem {
        try ensureImagesDir()
        let id = UUID()
        let rel = "images/\(id.uuidString).png"
        let data = try ImageIOHelpers.pngData(image)
        try data.write(to: fileURL(rel), options: .atomic)
        let now = Date()
        let item = CaptureItem(id: id, createdAt: now, title: Self.defaultTitle(for: now), mode: mode,
                               width: image.width, height: image.height, originalFile: rel)
        items.insert(item, at: 0)
        do { try persist() } catch {
            items.removeAll { $0.id == id }
            try? FileManager.default.removeItem(at: fileURL(rel))
            throw error
        }
        notify()
        return item
    }

    public func saveEdit(id: UUID, rendered: CGImage, annotationsData: Data) throws {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        try ensureImagesDir()
        let editedRel = "images/\(id.uuidString)-edited.png"
        let annRel = "images/\(id.uuidString).annotations.json"
        try ImageIOHelpers.pngData(rendered).write(to: fileURL(editedRel), options: .atomic)
        try annotationsData.write(to: fileURL(annRel), options: .atomic)
        items[idx].editedFile = editedRel
        items[idx].annotationsFile = annRel
        thumbnailCache.removeObject(forKey: id.uuidString as NSString)
        try persist()
        notify()
    }

    public func originalImage(for item: CaptureItem) -> CGImage? {
        ImageIOHelpers.loadImage(at: fileURL(item.originalFile))
    }

    public func displayImage(for item: CaptureItem) -> CGImage? {
        if let e = item.editedFile, let img = ImageIOHelpers.loadImage(at: fileURL(e)) { return img }
        return originalImage(for: item)
    }

    public func annotationsData(for item: CaptureItem) -> Data? {
        guard let a = item.annotationsFile else { return nil }
        return try? Data(contentsOf: fileURL(a))
    }

    public func update(_ item: CaptureItem) throws {
        guard let idx = items.firstIndex(where: { $0.id == item.id }) else { return }
        items[idx].title = item.title
        items[idx].tags = item.tags
        try persist()
        notify()
    }

    public func delete(id: UUID) throws {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        let item = items.remove(at: idx)
        let fm = FileManager.default
        for rel in [item.originalFile, item.editedFile, item.annotationsFile].compactMap({ $0 }) {
            try? fm.removeItem(at: fileURL(rel))
        }
        thumbnailCache.removeObject(forKey: id.uuidString as NSString)
        try persist()
        notify()
    }

    // MARK: Additions

    /// URL of the file shown for this item (edited if present, else original).
    public func displayFileURL(for item: CaptureItem) -> URL {
        if let e = item.editedFile, FileManager.default.fileExists(atPath: fileURL(e).path) { return fileURL(e) }
        return fileURL(item.originalFile)
    }

    /// Items whose title or tags contain the query (case and diacritic insensitive). Empty query returns all.
    public func search(_ query: String) -> [CaptureItem] {
        let q = Self.fold(query.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !q.isEmpty else { return items }
        return items.filter { item in
            Self.fold(item.title).contains(q) || item.tags.contains { Self.fold($0).contains(q) }
        }
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Cached thumbnail (max 256 px on the longest side).
    public func thumbnail(for item: CaptureItem) -> CGImage? {
        let key = item.id.uuidString as NSString
        if let c = thumbnailCache.object(forKey: key) { return c }
        guard let t = ImageIOHelpers.thumbnail(at: displayFileURL(for: item), maxPixel: Self.thumbnailMaxPixel) else { return nil }
        thumbnailCache.setObject(t, forKey: key)
        return t
    }
}
