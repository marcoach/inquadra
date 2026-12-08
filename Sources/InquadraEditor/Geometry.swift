import AppKit
import CoreGraphics

// MARK: - Pure geometry: bounds, hit-testing, move and resize. No UI state.

public enum Handle: Equatable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left
    case lineStart, lineEnd
}

public func rectFrom(_ a: CGPoint, _ b: CGPoint) -> CGRect {
    CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
}

public func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
    let dx = b.x - a.x, dy = b.y - a.y
    let len2 = dx * dx + dy * dy
    if len2 == 0 { return hypot(p.x - a.x, p.y - a.y) }
    let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
    return hypot(p.x - (a.x + t * dx), p.y - (a.y + t * dy))
}

public func stepRadius(strokeWidth: CGFloat) -> CGFloat { 10 + strokeWidth * 2 }
public func highlightWidth(strokeWidth: CGFloat) -> CGFloat { max(10, strokeWidth * 4) }
public func arrowHeadLength(strokeWidth: CGFloat) -> CGFloat { max(12, strokeWidth * 4.5) }
public let textPadding: CGFloat = 5

public func textAttributes(fontSize: CGFloat, color: CGColor) -> [NSAttributedString.Key: Any] {
    [.font: NSFont.systemFont(ofSize: fontSize, weight: .medium),
     .foregroundColor: NSColor(cgColor: color) ?? NSColor.red]
}

public func textBoxSize(text: String, fontSize: CGFloat) -> CGSize {
    let s = text.isEmpty ? "M" : text
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize, weight: .medium)]
    let r = (s as NSString).boundingRect(with: CGSize(width: 100_000, height: 100_000),
                                         options: [.usesLineFragmentOrigin], attributes: attrs)
    return CGSize(width: ceil(r.width) + textPadding * 2, height: ceil(r.height) + textPadding * 2)
}

extension Annotation {
    /// True for kinds whose geometry is the rectangle spanned by start/end.
    public var isRectLike: Bool {
        switch kind {
        case .rectangle, .ellipse, .blur: return true
        case .highlight: return points.count < 2
        default: return false
        }
    }
    public var isLineLike: Bool { kind == .arrow || kind == .line }
    public var isFreehand: Bool { kind == .highlight && points.count >= 2 }

    /// Bounding box in image pixel coordinates (not including stroke thickness).
    public var bounds: CGRect {
        switch kind {
        case .arrow, .line, .rectangle, .ellipse, .blur:
            return rectFrom(start, end)
        case .highlight:
            if points.count >= 2 {
                var minX = CGFloat.infinity, minY = CGFloat.infinity, maxX = -CGFloat.infinity, maxY = -CGFloat.infinity
                for p in points { minX = min(minX, p.x); minY = min(minY, p.y); maxX = max(maxX, p.x); maxY = max(maxY, p.y) }
                return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
            }
            return rectFrom(start, end)
        case .text:
            return CGRect(origin: start, size: textBoxSize(text: text, fontSize: fontSize))
        case .step:
            let r = stepRadius(strokeWidth: strokeWidth)
            return CGRect(x: start.x - r, y: start.y - r, width: 2 * r, height: 2 * r)
        }
    }

    public func moved(by d: CGSize) -> Annotation {
        var a = self
        a.start = CGPoint(x: start.x + d.width, y: start.y + d.height)
        a.end = CGPoint(x: end.x + d.width, y: end.y + d.height)
        a.points = points.map { CGPoint(x: $0.x + d.width, y: $0.y + d.height) }
        return a
    }

    public func hitTest(at p: CGPoint, tolerance tol: CGFloat) -> Bool {
        switch kind {
        case .arrow, .line:
            var reach = max(strokeWidth, 2) / 2 + tol
            if kind == .arrow { reach += strokeWidth }
            return distanceToSegment(p, start, end) <= reach
        case .rectangle:
            let r = rectFrom(start, end)
            if filled { return r.insetBy(dx: -tol, dy: -tol).contains(p) }
            let half = strokeWidth / 2 + tol
            return r.insetBy(dx: -half, dy: -half).contains(p) && !r.insetBy(dx: half, dy: half).contains(p)
        case .ellipse:
            let r = rectFrom(start, end)
            let a = max(r.width / 2, 1), b = max(r.height / 2, 1)
            let dx = (p.x - r.midX) / a, dy = (p.y - r.midY) / b
            let n = sqrt(dx * dx + dy * dy)
            if filled { return (n - 1) * min(a, b) <= tol }
            return abs(n - 1) * min(a, b) <= strokeWidth / 2 + tol
        case .highlight:
            if isFreehand {
                let reach = highlightWidth(strokeWidth: strokeWidth) / 2 + tol
                for i in 1..<points.count where distanceToSegment(p, points[i - 1], points[i]) <= reach { return true }
                return false
            }
            return rectFrom(start, end).insetBy(dx: -tol, dy: -tol).contains(p)
        case .blur:
            return rectFrom(start, end).insetBy(dx: -tol, dy: -tol).contains(p)
        case .text:
            return bounds.insetBy(dx: -tol, dy: -tol).contains(p)
        case .step:
            return hypot(p.x - start.x, p.y - start.y) <= stepRadius(strokeWidth: strokeWidth) + tol
        }
    }
}

extension Document {
    /// Index of the topmost annotation hit by `p` (later annotations draw on top).
    public func hitIndex(at p: CGPoint, tolerance: CGFloat) -> Int? {
        annotations.indices.reversed().first { annotations[$0].hitTest(at: p, tolerance: tolerance) }
    }
}

// MARK: Handles / resize

public func handlePoints(of rect: CGRect) -> [(Handle, CGPoint)] {
    [(.topLeft, CGPoint(x: rect.minX, y: rect.minY)), (.top, CGPoint(x: rect.midX, y: rect.minY)),
     (.topRight, CGPoint(x: rect.maxX, y: rect.minY)), (.right, CGPoint(x: rect.maxX, y: rect.midY)),
     (.bottomRight, CGPoint(x: rect.maxX, y: rect.maxY)), (.bottom, CGPoint(x: rect.midX, y: rect.maxY)),
     (.bottomLeft, CGPoint(x: rect.minX, y: rect.maxY)), (.left, CGPoint(x: rect.minX, y: rect.midY))]
}

public func handleHit(in handles: [(Handle, CGPoint)], at p: CGPoint, radius: CGFloat) -> Handle? {
    var best: (Handle, CGFloat)?
    for (h, hp) in handles {
        let d = hypot(p.x - hp.x, p.y - hp.y)
        if d <= radius, best == nil || d < best!.1 { best = (h, d) }
    }
    return best?.0
}

/// Moves the dragged edge(s) of `rect` to `p`; the result is normalised so dragging past the
/// opposite edge flips the rectangle instead of producing a negative size.
public func resizedRect(_ rect: CGRect, handle: Handle, to p: CGPoint) -> CGRect {
    var l = rect.minX, r = rect.maxX, t = rect.minY, b = rect.maxY
    switch handle {
    case .topLeft: l = p.x; t = p.y
    case .top: t = p.y
    case .topRight: r = p.x; t = p.y
    case .right: r = p.x
    case .bottomRight: r = p.x; b = p.y
    case .bottom: b = p.y
    case .bottomLeft: l = p.x; b = p.y
    case .left: l = p.x
    case .lineStart, .lineEnd: break
    }
    return CGRect(x: min(l, r), y: min(t, b), width: abs(r - l), height: abs(b - t))
}

extension Annotation {
    /// Handles shown when selected (empty for text / step / freehand highlight).
    public var handles: [(Handle, CGPoint)] {
        if isLineLike { return [(.lineStart, start), (.lineEnd, end)] }
        if isRectLike { return handlePoints(of: bounds) }
        return []
    }

    public func resized(handle: Handle, to p: CGPoint) -> Annotation {
        var a = self
        if isLineLike {
            if handle == .lineStart { a.start = p } else if handle == .lineEnd { a.end = p }
        } else if isRectLike {
            let r = resizedRect(bounds, handle: handle, to: p)
            a.start = r.origin; a.end = CGPoint(x: r.maxX, y: r.maxY)
        }
        return a
    }
}
