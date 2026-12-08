import AppKit
import CoreGraphics
import CoreImage

// MARK: - Shared drawing code. The on-screen canvas and the exporter both call `drawDocument`.

/// Caches blurred regions (keyed by rect+mode+amount) so interactive redraws stay cheap.
public final class BlurCache {
    private var store: [String: CGImage] = [:]
    public init() {}
    func image(for key: String, make: () -> CGImage?) -> CGImage? {
        if let i = store[key] { return i }
        let i = make()
        if let i = i { if store.count > 64 { store.removeAll() }; store[key] = i }
        return i
    }
}

private let sharedCIContext = CIContext(options: [.useSoftwareRenderer: false])

/// Blurs/pixelates a region of the ORIGINAL image. `rect` is in top-left pixel coordinates and
/// must already be integral and inside the image.
public func blurredRegion(of original: CGImage, rect: CGRect, mode: BlurMode, amount: CGFloat) -> CGImage? {
    let h = CGFloat(original.height)
    let ciRect = CGRect(x: rect.minX, y: h - rect.maxY, width: rect.width, height: rect.height)
    let input = CIImage(cgImage: original)
    let out: CIImage
    switch mode {
    case .pixelate:
        let f = CIFilter(name: "CIPixellate")!
        f.setValue(input.cropped(to: ciRect), forKey: kCIInputImageKey)
        f.setValue(max(2, amount), forKey: kCIInputScaleKey)
        f.setValue(CIVector(x: ciRect.minX, y: ciRect.minY), forKey: kCIInputCenterKey)
        guard let o = f.outputImage else { return nil }
        out = o
    case .gaussian:
        let f = CIFilter(name: "CIGaussianBlur")!
        f.setValue(input.clampedToExtent().cropped(to: ciRect.insetBy(dx: -amount * 3, dy: -amount * 3)), forKey: kCIInputImageKey)
        f.setValue(max(1, amount), forKey: kCIInputRadiusKey)
        guard let o = f.outputImage else { return nil }
        out = o
    }
    return sharedCIContext.createCGImage(out.cropped(to: ciRect), from: ciRect)
}

private func fillColorFor(contrastWith c: RGBAColor) -> RGBAColor {
    c.luminance > 0.6 ? RGBAColor(r: 0, g: 0, b: 0, a: 0.75) : RGBAColor(r: 1, g: 1, b: 1, a: 0.88)
}

/// Draws original + annotations. `ctx` user space must be TOP-LEFT origin, y down, 1 unit = 1 image pixel.
/// `skipID` omits one annotation (used while its text is being edited in place).
public func drawDocument(in ctx: CGContext, original: CGImage, annotations: [Annotation],
                         blurCache: BlurCache? = nil, skipID: UUID? = nil) {
    ctx.saveGState()
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    drawImageTopLeft(ctx, original, CGRect(x: 0, y: 0, width: original.width, height: original.height))
    for a in annotations where a.id != skipID {
        ctx.saveGState()
        draw(a, in: ctx, original: original, blurCache: blurCache)
        ctx.restoreGState()
    }
    ctx.restoreGState()
}

private func drawImageTopLeft(_ ctx: CGContext, _ image: CGImage, _ rect: CGRect) {
    ctx.saveGState()
    ctx.translateBy(x: rect.minX, y: rect.maxY)
    ctx.scaleBy(x: 1, y: -1)
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: rect.width, height: rect.height))
    ctx.restoreGState()
}

private func draw(_ a: Annotation, in ctx: CGContext, original: CGImage, blurCache: BlurCache?) {
    let color = a.color.cgColor
    switch a.kind {
    case .line:
        ctx.setStrokeColor(color); ctx.setLineWidth(a.strokeWidth); ctx.setLineCap(.round)
        ctx.move(to: a.start); ctx.addLine(to: a.end); ctx.strokePath()

    case .arrow:
        let dx = a.end.x - a.start.x, dy = a.end.y - a.start.y
        let len = hypot(dx, dy)
        guard len > 0.5 else { return }
        let ux = dx / len, uy = dy / len
        let head = min(arrowHeadLength(strokeWidth: a.strokeWidth), len)
        let halfW = head * 0.45
        let base = CGPoint(x: a.end.x - ux * head, y: a.end.y - uy * head)
        ctx.setStrokeColor(color); ctx.setLineWidth(a.strokeWidth); ctx.setLineCap(.butt)
        ctx.move(to: a.start); ctx.addLine(to: CGPoint(x: base.x + ux * 1, y: base.y + uy * 1)); ctx.strokePath()
        ctx.setFillColor(color)
        ctx.move(to: a.end)
        ctx.addLine(to: CGPoint(x: base.x - uy * halfW, y: base.y + ux * halfW))
        ctx.addLine(to: CGPoint(x: base.x + uy * halfW, y: base.y - ux * halfW))
        ctx.closePath(); ctx.fillPath()

    case .rectangle, .ellipse:
        let r = rectFrom(a.start, a.end)
        if a.filled {
            ctx.setFillColor(a.color.withAlpha(0.3 * a.color.a).cgColor)
            if a.kind == .rectangle { ctx.fill(r) } else { ctx.fillEllipse(in: r) }
        }
        ctx.setStrokeColor(color); ctx.setLineWidth(a.strokeWidth); ctx.setLineJoin(.miter)
        if a.kind == .rectangle { ctx.stroke(r) } else { ctx.strokeEllipse(in: r) }

    case .highlight:
        ctx.setBlendMode(.multiply)
        let c = a.color.withAlpha(min(a.color.a, 0.85)).cgColor
        if a.isFreehand {
            ctx.setStrokeColor(c); ctx.setLineWidth(highlightWidth(strokeWidth: a.strokeWidth))
            ctx.setLineCap(.round); ctx.setLineJoin(.round)
            ctx.move(to: a.points[0])
            for p in a.points.dropFirst() { ctx.addLine(to: p) }
            ctx.strokePath()
        } else {
            ctx.setFillColor(c); ctx.fill(rectFrom(a.start, a.end))
        }

    case .blur:
        let full = CGRect(x: 0, y: 0, width: original.width, height: original.height)
        let r = rectFrom(a.start, a.end).integral.intersection(full)
        guard !r.isNull, r.width >= 1, r.height >= 1 else { return }
        let key = "\(r.minX),\(r.minY),\(r.width),\(r.height),\(a.blurMode.rawValue),\(a.blurAmount)"
        let make = { blurredRegion(of: original, rect: r, mode: a.blurMode, amount: a.blurAmount) }
        let img = blurCache != nil ? blurCache!.image(for: key, make: make) : make()
        if let img = img { drawImageTopLeft(ctx, img, r) }

    case .text:
        let box = a.bounds
        if a.textBackground {
            ctx.setFillColor(fillColorFor(contrastWith: a.color).cgColor)
            let path = CGPath(roundedRect: box, cornerWidth: 4, cornerHeight: 4, transform: nil)
            ctx.addPath(path); ctx.fillPath()
        }
        drawString(a.text, in: ctx, at: CGPoint(x: box.minX + textPadding, y: box.minY + textPadding),
                   attributes: textAttributes(fontSize: a.fontSize, color: color))

    case .step:
        let r = stepRadius(strokeWidth: a.strokeWidth)
        let circle = CGRect(x: a.start.x - r, y: a.start.y - r, width: 2 * r, height: 2 * r)
        ctx.setFillColor(color); ctx.fillEllipse(in: circle)
        ctx.setStrokeColor(CGColor(gray: 1, alpha: 0.9)); ctx.setLineWidth(max(1.5, r * 0.08))
        ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.08, dy: r * 0.08))
        let label = "\(a.number)"
        let fs = r * (label.count > 1 ? 0.95 : 1.15)
        let fg = a.color.luminance > 0.6 ? CGColor(gray: 0, alpha: 1) : CGColor(gray: 1, alpha: 1)
        let attrs = textAttributes(fontSize: fs, color: fg)
        let size = (label as NSString).size(withAttributes: attrs)
        drawString(label, in: ctx, at: CGPoint(x: a.start.x - size.width / 2, y: a.start.y - size.height / 2), attributes: attrs)
    }
}

private func drawString(_ s: String, in ctx: CGContext, at p: CGPoint, attributes: [NSAttributedString.Key: Any]) {
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
    (s as NSString).draw(at: p, withAttributes: attributes)
    NSGraphicsContext.restoreGraphicsState()
}

/// Flattens original + annotations into a new image at pixel size, applying the crop.
/// Falls back to the original image if a bitmap context cannot be created.
public func render(original: CGImage, document: Document) -> CGImage {
    let out = document.outputRect
    let w = Int(out.width), h = Int(out.height)
    guard w > 0, h > 0,
          let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return original }
    ctx.translateBy(x: 0, y: CGFloat(h))
    ctx.scaleBy(x: 1, y: -1)
    ctx.translateBy(x: -out.minX, y: -out.minY)
    drawDocument(in: ctx, original: original, annotations: document.annotations)
    return ctx.makeImage() ?? original
}
