import CoreGraphics
import Foundation

/// Colour stored as plain sRGB components so it is Codable and platform independent.
public struct RGBAColor: Codable, Equatable, Hashable {
    public var r: Double, g: Double, b: Double, a: Double
    public init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }
    public var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    public func withAlpha(_ alpha: Double) -> RGBAColor { RGBAColor(r: r, g: g, b: b, a: alpha) }
    /// Perceived luminance 0...1.
    public var luminance: Double { 0.299 * r + 0.587 * g + 0.114 * b }

    public static let red = RGBAColor(r: 0.93, g: 0.17, b: 0.17)
    public static let orange = RGBAColor(r: 1.0, g: 0.58, b: 0.0)
    public static let yellow = RGBAColor(r: 1.0, g: 0.9, b: 0.0)
    public static let green = RGBAColor(r: 0.20, g: 0.74, b: 0.30)
    public static let blue = RGBAColor(r: 0.0, g: 0.48, b: 1.0)
    public static let black = RGBAColor(r: 0, g: 0, b: 0)
    public static let white = RGBAColor(r: 1, g: 1, b: 1)
    public static let palette: [RGBAColor] = [.red, .orange, .yellow, .green, .blue, .black]
}

public enum AnnotationKind: String, Codable, CaseIterable {
    case arrow, line, rectangle, ellipse, text, highlight, blur, step
}

public enum BlurMode: String, Codable, CaseIterable {
    case pixelate, gaussian
    public var displayName: String { self == .pixelate ? "Pixel" : "Sfocatura" }
}

/// One annotation, in image PIXEL coordinates with the origin at the TOP-LEFT.
///
/// Geometry by kind:
/// - arrow / line: `start` -> `end`.
/// - rectangle / ellipse / blur / highlight (rect form): corners `start`, `end`.
/// - highlight (freehand form): `points` (when it has at least 2 points).
/// - text: `start` is the top-left origin of the box.
/// - step: `start` is the circle centre; `number` is the label.
public struct Annotation: Codable, Equatable, Identifiable {
    public var id: UUID
    public var kind: AnnotationKind
    public var start: CGPoint
    public var end: CGPoint
    public var points: [CGPoint]
    public var color: RGBAColor
    public var strokeWidth: CGFloat
    public var filled: Bool
    public var text: String
    public var fontSize: CGFloat
    public var textBackground: Bool
    public var blurMode: BlurMode
    public var blurAmount: CGFloat
    public var number: Int

    public init(id: UUID = UUID(), kind: AnnotationKind, start: CGPoint = .zero, end: CGPoint = .zero,
                points: [CGPoint] = [], color: RGBAColor = .red, strokeWidth: CGFloat = 4,
                filled: Bool = false, text: String = "", fontSize: CGFloat = 28,
                textBackground: Bool = false, blurMode: BlurMode = .pixelate,
                blurAmount: CGFloat = 12, number: Int = 1) {
        self.id = id; self.kind = kind; self.start = start; self.end = end; self.points = points
        self.color = color; self.strokeWidth = strokeWidth; self.filled = filled; self.text = text
        self.fontSize = fontSize; self.textBackground = textBackground; self.blurMode = blurMode
        self.blurAmount = blurAmount; self.number = number
    }
}

public struct Document: Codable, Equatable {
    public var version: Int
    public var canvasSize: CGSize
    public var cropRect: CGRect?
    public var annotations: [Annotation]

    public init(canvasSize: CGSize, cropRect: CGRect? = nil, annotations: [Annotation] = []) {
        self.version = 1
        self.canvasSize = canvasSize; self.cropRect = cropRect; self.annotations = annotations
    }

    /// Number for the next numbered step: highest existing + 1.
    public var nextStepNumber: Int {
        (annotations.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1
    }

    /// Rect of the output image in pixel coordinates (crop clamped to the canvas, integral).
    public var outputRect: CGRect {
        let full = CGRect(origin: .zero, size: canvasSize)
        guard let c = cropRect else { return full }
        let r = c.standardized.intersection(full).integral.intersection(full)
        return (r.isNull || r.width < 1 || r.height < 1) ? full : r
    }

    public func encoded() throws -> Data { try JSONEncoder().encode(self) }
    public static func decode(_ data: Data) -> Document? { try? JSONDecoder().decode(Document.self, from: data) }
}

/// Snapshot-based undo/redo plus dirty tracking. Pure data, no UI.
public final class EditorSession {
    public var document: Document
    private var undoStack: [Document] = []
    private var redoStack: [Document] = []
    private var revision = 0
    private var savedRevision = 0

    public init(document: Document) { self.document = document }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var isDirty: Bool { revision != savedRevision }

    /// Call BEFORE mutating `document`.
    public func checkpoint() {
        undoStack.append(document); redoStack.removeAll(); revision += 1
    }
    /// Drops the most recent checkpoint (e.g. a gesture that ended up changing nothing).
    public func cancelCheckpoint() {
        guard !undoStack.isEmpty else { return }
        document = undoStack.removeLast(); revision -= 1
    }
    /// Convenience: checkpoint then mutate.
    public func mutate(_ block: (inout Document) -> Void) { checkpoint(); block(&document) }

    public func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(document); document = prev; revision -= 1
    }
    public func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document); document = next; revision += 1
    }
    public func markSaved() { savedRevision = revision }
}
