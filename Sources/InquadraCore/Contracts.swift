import AppKit
import CoreGraphics

// MARK: - Shared contracts. Owned by the orchestrator. Do not edit from module agents.

public enum CaptureMode: String, Codable, CaseIterable, Sendable {
    case area, window, fullScreen, scrolling

    public var displayName: String {
        switch self {
        case .area: return "Area"
        case .window: return "Finestra"
        case .fullScreen: return "Schermo intero"
        case .scrolling: return "Scorrimento"
        }
    }
}

public enum CaptureError: Error, LocalizedError {
    case permissionDenied
    case noDisplay
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "Permesso Registrazione schermo non concesso."
        case .noDisplay: return "Nessuno schermo disponibile."
        case .failed(let m): return m
        }
    }
}

/// Pure image stitching: frames are consecutive vertical-scroll snapshots of the same region, top to bottom.
public protocol ImageStitching: Sendable {
    func stitch(_ frames: [CGImage]) -> CGImage?
}

/// Captures images from the screen. Returns nil when the user cancels (e.g. Esc during selection).
@MainActor
public protocol CaptureService: AnyObject {
    func capture(mode: CaptureMode) async throws -> CGImage?
}

public struct CaptureItem: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var createdAt: Date
    public var title: String
    public var mode: CaptureMode
    public var width: Int
    public var height: Int
    public var tags: [String]
    /// File names relative to the library folder.
    public var originalFile: String
    public var editedFile: String?
    public var annotationsFile: String?

    public init(id: UUID = UUID(), createdAt: Date = Date(), title: String, mode: CaptureMode,
                width: Int, height: Int, tags: [String] = [], originalFile: String,
                editedFile: String? = nil, annotationsFile: String? = nil) {
        self.id = id; self.createdAt = createdAt; self.title = title; self.mode = mode
        self.width = width; self.height = height; self.tags = tags
        self.originalFile = originalFile; self.editedFile = editedFile; self.annotationsFile = annotationsFile
    }
}

extension Notification.Name {
    public static let inquadraLibraryChanged = Notification.Name("InquadraLibraryChanged")
}

@MainActor
public protocol LibraryStoring: AnyObject {
    var items: [CaptureItem] { get }                       // newest first
    @discardableResult func add(image: CGImage, mode: CaptureMode) throws -> CaptureItem
    func saveEdit(id: UUID, rendered: CGImage, annotationsData: Data) throws
    func originalImage(for item: CaptureItem) -> CGImage?
    func displayImage(for item: CaptureItem) -> CGImage?  // edited if present, else original
    func annotationsData(for item: CaptureItem) -> Data?
    func update(_ item: CaptureItem) throws                // title / tags
    func delete(id: UUID) throws
}

public enum ExportFormat: String, CaseIterable, Sendable {
    case png, jpeg, pdf
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
}

public protocol ImageExporting: Sendable {
    func data(for image: CGImage, format: ExportFormat, jpegQuality: Double) throws -> Data
    func write(_ image: CGImage, format: ExportFormat, to url: URL) throws
    @MainActor func copyToPasteboard(_ image: CGImage)
    /// Shows an NSSavePanel and writes the file. Returns the URL or nil if cancelled.
    @MainActor func saveWithPanel(_ image: CGImage, suggestedName: String) -> URL?
    /// Writes a temporary PNG for drag-and-drop and returns its URL.
    func temporaryFile(for image: CGImage, name: String) throws -> URL
}

@MainActor
public protocol EditorPresenting: AnyObject {
    /// Opens an editor window. `annotationsData` is what a previous `onSave` produced (nil for a fresh capture).
    /// `onSave` receives the flattened rendered image and the serialized, re-editable annotations.
    func openEditor(original: CGImage,
                    annotationsData: Data?,
                    title: String,
                    exporter: ImageExporting,
                    onSave: @escaping (CGImage, Data) -> Void)
}
