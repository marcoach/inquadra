import CoreGraphics

/// Pure geometry helpers (no AppKit/ScreenCaptureKit state) so they can be unit-tested headlessly.
public enum CaptureGeometry {
    /// Rect spanned by two drag points, regardless of drag direction.
    public static func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Converts a Quartz/ScreenCaptureKit global rect (origin top-left of the primary display)
    /// to an AppKit global rect (origin bottom-left of the primary display).
    public static func appKitRect(fromQuartz r: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: primaryScreenHeight - r.maxY, width: r.width, height: r.height)
    }

    /// AppKit global rect -> display-local rect in points with a TOP-left origin
    /// (the space `SCStreamConfiguration.sourceRect` uses).
    public static func displayLocalRect(globalAppKitRect r: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: r.minX - screenFrame.minX, y: screenFrame.maxY - r.maxY, width: r.width, height: r.height)
    }

    /// AppKit global rect -> integral pixel rect within the display (top-left origin), clamped to the display.
    /// Returns nil if the clamped rect is empty.
    public static func pixelRect(globalAppKitRect r: CGRect, screenFrame: CGRect, scale: CGFloat) -> CGRect? {
        let local = displayLocalRect(globalAppKitRect: r, screenFrame: screenFrame)
        let x0 = max(0, (local.minX * scale).rounded())
        let y0 = max(0, (local.minY * scale).rounded())
        let x1 = min((screenFrame.width * scale).rounded(), (local.maxX * scale).rounded())
        let y1 = min((screenFrame.height * scale).rounded(), (local.maxY * scale).rounded())
        guard x1 > x0, y1 > y0 else { return nil }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// Text for the live size label, in pixels.
    public static func sizeLabel(pointSize: CGSize, scale: CGFloat) -> String {
        "\(Int((pointSize.width * scale).rounded()))×\(Int((pointSize.height * scale).rounded())) px"
    }

    /// Index of the first frame (front-to-back order) containing the point.
    public static func firstIndex(containing p: CGPoint, in frames: [CGRect]) -> Int? {
        frames.firstIndex { $0.contains(p) }
    }
}

/// Cheap frame comparison for the scrolling capture.
public enum FrameDedupe {
    public static let side = 64

    /// Downsampled grayscale signature (side x side bytes).
    public static func signature(of image: CGImage) -> [UInt8]? {
        let n = side
        var buf = [UInt8](repeating: 0, count: n * n)
        let ok = buf.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: n, height: n, bitsPerComponent: 8,
                                      bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
            return true
        }
        return ok ? buf : nil
    }

    /// True when the mean absolute difference between two signatures is within tolerance.
    public static func areIdentical(_ a: [UInt8], _ b: [UInt8], meanTolerance: Double = 0.2) -> Bool {
        guard a.count == b.count, !a.isEmpty else { return false }
        var sum = 0
        for i in 0..<a.count { sum += abs(Int(a[i]) - Int(b[i])) }
        return Double(sum) / Double(a.count) <= meanTolerance
    }
}
