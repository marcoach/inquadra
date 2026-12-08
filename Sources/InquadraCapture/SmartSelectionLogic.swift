import CoreGraphics

// Pure, headless-testable logic for the smart selection and the scroll panel placement.

public enum SuggestionKind: Equatable, Sendable {
    case element(role: String)
    case window
    case screen
}

/// A region the overlay can propose. `rect` is in AppKit global coordinates.
public struct RegionSuggestion: Equatable, Sendable {
    public var kind: SuggestionKind
    public var rect: CGRect
    public var title: String

    public init(kind: SuggestionKind, rect: CGRect, title: String) {
        self.kind = kind; self.rect = rect; self.title = title
    }

    /// e.g. "Finestra · 1280×800 px"
    public func label(scale: CGFloat) -> String {
        "\(title) · \(CaptureGeometry.sizeLabel(pointSize: rect.size, scale: scale))"
    }
}

/// An accessibility element frame already converted to AppKit global coordinates.
public struct RawElementFrame: Equatable, Sendable {
    public var role: String
    public var rect: CGRect
    public init(role: String, rect: CGRect) { self.role = role; self.rect = rect }
}

public enum SuggestionBuilder {
    public static let minSize = CGSize(width: 60, height: 40)
    public static let dedupeTolerance: CGFloat = 4

    public static let usefulRoles: Set<String> = [
        "AXScrollArea", "AXWebArea", "AXGroup", "AXSplitGroup", "AXTable", "AXOutline", "AXList",
        "AXTextArea", "AXImage", "AXTabGroup", "AXToolbar", "AXBrowser", "AXCollection",
    ]

    public static func title(forRole role: String) -> String {
        switch role {
        case "AXScrollArea": return "Area scorrevole"
        case "AXWebArea": return "Contenuto web"
        case "AXGroup": return "Gruppo"
        case "AXSplitGroup": return "Pannelli"
        case "AXTable": return "Tabella"
        case "AXOutline": return "Struttura"
        case "AXList": return "Elenco"
        case "AXTextArea": return "Testo"
        case "AXImage": return "Immagine"
        case "AXTabGroup": return "Schede"
        case "AXToolbar": return "Barra strumenti"
        case "AXBrowser": return "Browser"
        case "AXCollection": return "Raccolta"
        default: return "Elemento"
        }
    }

    /// True when every edge of the two rects is within `tolerance`.
    public static func isSimilar(_ a: CGRect, _ b: CGRect, tolerance: CGFloat = dedupeTolerance) -> Bool {
        abs(a.minX - b.minX) <= tolerance && abs(a.minY - b.minY) <= tolerance
            && abs(a.maxX - b.maxX) <= tolerance && abs(a.maxY - b.maxY) <= tolerance
    }

    /// Suggestions ordered from finest (index 0) to coarsest: elements (smallest first), window, screen.
    /// Elements are clipped to window∩screen, filtered by role and minimum size, and de-duplicated
    /// (also against the window itself). The window is clipped to the screen; the screen is dropped
    /// when it coincides with the previous level.
    public static func build(elements: [RawElementFrame], window: CGRect?, screen: CGRect) -> [RegionSuggestion] {
        var out: [RegionSuggestion] = []
        var windowRect: CGRect?
        if let w = window {
            let c = w.intersection(screen)
            if !c.isNull, c.width > 0, c.height > 0 { windowRect = c }
        }
        if let wr = windowRect {
            var candidates: [(idx: Int, s: RegionSuggestion)] = []
            for (i, e) in elements.enumerated() where usefulRoles.contains(e.role) {
                let r = e.rect.intersection(wr)
                guard !r.isNull, r.width >= minSize.width, r.height >= minSize.height else { continue }
                candidates.append((i, RegionSuggestion(kind: .element(role: e.role), rect: r, title: title(forRole: e.role))))
            }
            candidates.sort {
                let a0 = $0.s.rect.width * $0.s.rect.height, a1 = $1.s.rect.width * $1.s.rect.height
                return a0 != a1 ? a0 < a1 : $0.idx < $1.idx
            }
            for c in candidates {
                if out.contains(where: { isSimilar($0.rect, c.s.rect) }) { continue }
                if isSimilar(c.s.rect, wr) { continue }
                out.append(c.s)
            }
            out.append(RegionSuggestion(kind: .window, rect: wr, title: "Finestra"))
        }
        if let last = out.last, isSimilar(last.rect, screen) { return out }
        out.append(RegionSuggestion(kind: .screen, rect: screen, title: "Schermo"))
        return out
    }
}

public enum SuggestionLevel {
    /// Index 0 is the finest level, so "up" (larger/parent) increments. Clamped to 0..<count.
    public static func step(_ current: Int, up: Bool, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(current + (up ? 1 : -1), 0), count - 1)
    }
}

public enum ClickDrag {
    public static let threshold: CGFloat = 4
    /// A press/release pair is a click when the pointer moved less than `threshold` points.
    public static func isClick(from a: CGPoint, to b: CGPoint) -> Bool {
        hypot(a.x - b.x, a.y - b.y) < threshold
    }
}

public enum PanelPlacement {
    /// Frame (AppKit coordinates) for the floating panel: below the region, else above, else beside,
    /// horizontally clamped to `visible`. Only as a last resort (region fills the screen) it is
    /// clamped inside the screen and may overlap the region.
    public static func frame(panelSize s: CGSize, region: CGRect, visible: CGRect, gap: CGFloat = 12) -> CGRect {
        func clampX(_ x: CGFloat) -> CGFloat { min(max(x, visible.minX), max(visible.minX, visible.maxX - s.width)) }
        func clampY(_ y: CGFloat) -> CGFloat { min(max(y, visible.minY), max(visible.minY, visible.maxY - s.height)) }
        let cx = clampX(region.midX - s.width / 2)
        let below = region.minY - gap - s.height
        if below >= visible.minY { return CGRect(x: cx, y: below, width: s.width, height: s.height) }
        let above = region.maxY + gap
        if above + s.height <= visible.maxY { return CGRect(x: cx, y: above, width: s.width, height: s.height) }
        let cy = clampY(region.midY - s.height / 2)
        let right = region.maxX + gap
        if right + s.width <= visible.maxX { return CGRect(x: right, y: cy, width: s.width, height: s.height) }
        let left = region.minX - gap - s.width
        if left >= visible.minX { return CGRect(x: left, y: cy, width: s.width, height: s.height) }
        return CGRect(x: cx, y: clampY(visible.minY + gap), width: s.width, height: s.height)
    }
}

public enum AXCoordinates {
    /// The primary screen is the one whose frame origin is (0,0); falls back to the first.
    public static func primaryHeight(screenFrames: [CGRect]) -> CGFloat {
        (screenFrames.first { $0.origin == .zero } ?? screenFrames.first)?.height ?? 0
    }
    /// Accessibility/Quartz global point (top-left origin of the primary screen) -> AppKit global point.
    public static func appKitPoint(fromTopLeft p: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }
    public static func topLeftPoint(fromAppKit p: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: p.x, y: primaryHeight - p.y)
    }
    public static func appKitRect(fromTopLeft r: CGRect, primaryHeight: CGFloat) -> CGRect {
        CaptureGeometry.appKitRect(fromQuartz: r, primaryScreenHeight: primaryHeight)
    }
}
