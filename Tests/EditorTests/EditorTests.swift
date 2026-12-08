import XCTest
import CoreGraphics
@testable import InquadraEditor

// MARK: helpers

private func makeImage(width: Int, height: Int, fill: (Int, Int) -> (UInt8, UInt8, UInt8)) -> CGImage {
    var data = [UInt8](repeating: 255, count: width * height * 4)
    for y in 0..<height { for x in 0..<width {
        let (r, g, b) = fill(x, y); let i = (y * width + x) * 4
        data[i] = r; data[i + 1] = g; data[i + 2] = b; data[i + 3] = 255
    } }
    let provider = CGDataProvider(data: Data(data) as CFData)!
    return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                   space: CGColorSpace(name: CGColorSpace.sRGB)!,
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
}

/// Pixel (x, y) with y from the TOP.
private func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> [Int] {
    var buf = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &buf, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: -x, y: -(img.height - 1 - y), width: img.width, height: img.height))
    return buf.map(Int.init)
}

private func solid(_ w: Int, _ h: Int, _ v: UInt8 = 255) -> CGImage { makeImage(width: w, height: h) { _, _ in (v, v, v) } }

private func noisy(_ w: Int, _ h: Int) -> CGImage {
    var s: UInt32 = 12345
    return makeImage(width: w, height: h) { _, _ in
        s = s &* 1664525 &+ 1013904223
        let v = UInt8((s >> 16) & 0xFF); return (v, v &* 3, v &+ 50)
    }
}

final class EditorTests: XCTestCase {

    // MARK: Codable

    func testEveryKindRoundTrips() throws {
        var doc = Document(canvasSize: CGSize(width: 300, height: 200), cropRect: CGRect(x: 10, y: 20, width: 100, height: 80))
        for k in AnnotationKind.allCases {
            doc.annotations.append(Annotation(kind: k, start: CGPoint(x: 1, y: 2), end: CGPoint(x: 30, y: 40),
                                              points: k == .highlight ? [CGPoint(x: 1, y: 1), CGPoint(x: 5, y: 9)] : [],
                                              color: .blue, strokeWidth: 7, filled: true, text: "Ciao è", fontSize: 31,
                                              textBackground: true, blurMode: .gaussian, blurAmount: 9, number: 4))
        }
        let data = try doc.encoded()
        let back = try XCTUnwrap(Document.decode(data))
        XCTAssertEqual(back, doc)
        XCTAssertEqual(Set(back.annotations.map(\.kind)), Set(AnnotationKind.allCases))
        XCTAssertNil(Document.decode(Data("garbage".utf8)))
    }

    // MARK: Renderer

    func testRenderSizeWithAndWithoutCrop() {
        let img = solid(200, 120)
        var doc = Document(canvasSize: CGSize(width: 200, height: 120))
        XCTAssertEqual(render(original: img, document: doc).width, 200)
        XCTAssertEqual(render(original: img, document: doc).height, 120)
        doc.cropRect = CGRect(x: 20, y: 10, width: 100, height: 50)
        let out = render(original: img, document: doc)
        XCTAssertEqual(out.width, 100); XCTAssertEqual(out.height, 50)
        doc.cropRect = CGRect(x: 150, y: 100, width: 500, height: 500)   // clamped
        let out2 = render(original: img, document: doc)
        XCTAssertEqual(out2.width, 50); XCTAssertEqual(out2.height, 20)
    }

    func testRectAnnotationChangesOnlyItsRegion() {
        let img = solid(200, 200)
        var doc = Document(canvasSize: CGSize(width: 200, height: 200))
        doc.annotations = [Annotation(kind: .rectangle, start: CGPoint(x: 40, y: 40), end: CGPoint(x: 100, y: 100),
                                      color: .red, strokeWidth: 6)]
        let out = render(original: img, document: doc)
        XCTAssertEqual(pixel(out, 40, 70), [Int(0.93 * 255 + 0.5), Int(0.17 * 255 + 0.5), Int(0.17 * 255 + 0.5), 255].map { $0 }, accuracy: 3)
        XCTAssertEqual(pixel(out, 190, 190), [255, 255, 255, 255])
        XCTAssertEqual(pixel(out, 70, 70), [255, 255, 255, 255])    // interior untouched (no fill)
        XCTAssertEqual(pixel(out, 5, 5), [255, 255, 255, 255])
    }

    func testAnnotationOrientationIsTopLeft() {
        // A rectangle near the TOP of the image must change top pixels, not bottom ones.
        let img = solid(100, 100)
        var doc = Document(canvasSize: CGSize(width: 100, height: 100))
        doc.annotations = [Annotation(kind: .rectangle, start: CGPoint(x: 10, y: 5), end: CGPoint(x: 50, y: 20),
                                      color: .black, strokeWidth: 4, filled: false)]
        let out = render(original: img, document: doc)
        XCTAssertEqual(pixel(out, 30, 5), [0, 0, 0, 255], accuracy: 2)
        XCTAssertEqual(pixel(out, 30, 94), [255, 255, 255, 255])
    }

    func testCropOffsetsAnnotations() {
        let img = solid(200, 200)
        var doc = Document(canvasSize: CGSize(width: 200, height: 200), cropRect: CGRect(x: 100, y: 100, width: 100, height: 100))
        doc.annotations = [Annotation(kind: .rectangle, start: CGPoint(x: 120, y: 120), end: CGPoint(x: 160, y: 160),
                                      color: .black, strokeWidth: 4, filled: true)]
        let out = render(original: img, document: doc)
        XCTAssertNotEqual(pixel(out, 40, 40), [255, 255, 255, 255])  // 140,140 in image space (inside the fill)
        XCTAssertEqual(pixel(out, 90, 90), [255, 255, 255, 255])
    }

    func testArrowStepTextHighlightDraw() {
        let img = solid(300, 200)
        var doc = Document(canvasSize: CGSize(width: 300, height: 200))
        doc.annotations = [
            Annotation(kind: .arrow, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 120, y: 20), color: .black, strokeWidth: 6),
            Annotation(kind: .step, start: CGPoint(x: 200, y: 50), color: .blue, strokeWidth: 4, number: 3),
            Annotation(kind: .text, start: CGPoint(x: 20, y: 120), color: .yellow, text: "Ciao", fontSize: 30, textBackground: true),
            Annotation(kind: .highlight, start: CGPoint(x: 200, y: 120), end: CGPoint(x: 280, y: 160), color: .yellow, strokeWidth: 4),
        ]
        let out = render(original: img, document: doc)
        XCTAssertEqual(pixel(out, 60, 20), [0, 0, 0, 255], accuracy: 2)             // arrow shaft
        XCTAssertNotEqual(pixel(out, 205, 50), [255, 255, 255, 255])                // step circle
        XCTAssertNotEqual(pixel(out, 22, 125), [255, 255, 255, 255])               // text background box
        let hl = pixel(out, 240, 140)                                              // multiply yellow on white
        XCTAssertLessThan(hl[2], 100); XCTAssertGreaterThan(hl[0], 200)
        XCTAssertEqual(pixel(out, 150, 190), [255, 255, 255, 255])
    }

    func testBlurChangesNoisyRegionOnly() {
        let img = noisy(200, 200)
        for mode in BlurMode.allCases {
            var doc = Document(canvasSize: CGSize(width: 200, height: 200))
            doc.annotations = [Annotation(kind: .blur, start: CGPoint(x: 50, y: 50), end: CGPoint(x: 130, y: 130),
                                          blurMode: mode, blurAmount: mode == .pixelate ? 14 : 10)]
            let out = render(original: img, document: doc)
            // Far away pixels are identical.
            for (x, y) in [(5, 5), (190, 190), (10, 150), (170, 20)] {
                XCTAssertEqual(pixel(out, x, y), pixel(img, x, y), "\(mode) far pixel \(x),\(y)")
            }
            // Inside the region many pixels differ, and local variance drops.
            var differing = 0
            for y in stride(from: 55, to: 125, by: 5) { for x in stride(from: 55, to: 125, by: 5)
                where pixel(out, x, y) != pixel(img, x, y) { differing += 1 } }
            XCTAssertGreaterThan(differing, 100, "\(mode)")
            XCTAssertLessThan(variance(out, 55...125), variance(img, 55...125), "\(mode)")
        }
    }

    private func variance(_ img: CGImage, _ range: ClosedRange<Int>) -> Double {
        var vals: [Double] = []
        for y in stride(from: range.lowerBound, through: range.upperBound, by: 2) {
            for x in stride(from: range.lowerBound, through: range.upperBound, by: 2) { vals.append(Double(pixel(img, x, y)[0])) }
        }
        let m = vals.reduce(0, +) / Double(vals.count)
        return vals.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(vals.count)
    }

    func testBlurUsesOriginalNotEarlierAnnotations() {
        // Blur is computed from the ORIGINAL region: a rectangle drawn under the blur is not smeared in.
        let img = solid(100, 100)
        var doc = Document(canvasSize: CGSize(width: 100, height: 100))
        doc.annotations = [Annotation(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 60, y: 60), color: .black, strokeWidth: 8, filled: true),
                           Annotation(kind: .blur, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 100), blurMode: .gaussian, blurAmount: 6)]
        let out = render(original: img, document: doc)
        XCTAssertEqual(pixel(out, 30, 30), [255, 255, 255, 255], accuracy: 2)
    }

    // MARK: Step numbering

    func testStepAutoIncrement() {
        var doc = Document(canvasSize: CGSize(width: 10, height: 10))
        XCTAssertEqual(doc.nextStepNumber, 1)
        doc.annotations.append(Annotation(kind: .step, number: doc.nextStepNumber))
        doc.annotations.append(Annotation(kind: .rectangle))
        doc.annotations.append(Annotation(kind: .step, number: doc.nextStepNumber))
        XCTAssertEqual(doc.nextStepNumber, 3)
        doc.annotations.removeAll { $0.kind == .step && $0.number == 1 }
        XCTAssertEqual(doc.nextStepNumber, 3)       // highest + 1, never reuses a visible number
    }

    // MARK: Hit-testing / geometry

    func testHitTesting() {
        let line = Annotation(kind: .line, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 0), strokeWidth: 4)
        XCTAssertTrue(line.hitTest(at: CGPoint(x: 50, y: 5), tolerance: 4))
        XCTAssertFalse(line.hitTest(at: CGPoint(x: 50, y: 20), tolerance: 4))

        let rect = Annotation(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 110), strokeWidth: 4)
        XCTAssertTrue(rect.hitTest(at: CGPoint(x: 10, y: 60), tolerance: 3))
        XCTAssertFalse(rect.hitTest(at: CGPoint(x: 60, y: 60), tolerance: 3))        // hollow interior
        var filled = rect; filled.filled = true
        XCTAssertTrue(filled.hitTest(at: CGPoint(x: 60, y: 60), tolerance: 3))

        let ell = Annotation(kind: .ellipse, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 50), strokeWidth: 4)
        XCTAssertTrue(ell.hitTest(at: CGPoint(x: 100, y: 25), tolerance: 3))
        XCTAssertFalse(ell.hitTest(at: CGPoint(x: 50, y: 25), tolerance: 3))
        XCTAssertFalse(ell.hitTest(at: CGPoint(x: 2, y: 2), tolerance: 3))           // bbox corner, outside ellipse

        let step = Annotation(kind: .step, start: CGPoint(x: 50, y: 50), strokeWidth: 4)   // radius 18
        XCTAssertTrue(step.hitTest(at: CGPoint(x: 60, y: 50), tolerance: 0))
        XCTAssertFalse(step.hitTest(at: CGPoint(x: 90, y: 50), tolerance: 2))

        let free = Annotation(kind: .highlight, points: [CGPoint(x: 0, y: 0), CGPoint(x: 100, y: 0)], strokeWidth: 4)
        XCTAssertTrue(free.hitTest(at: CGPoint(x: 50, y: 5), tolerance: 0))
        XCTAssertFalse(free.hitTest(at: CGPoint(x: 50, y: 30), tolerance: 0))

        let text = Annotation(kind: .text, start: CGPoint(x: 10, y: 10), text: "Ciao", fontSize: 20)
        XCTAssertTrue(text.hitTest(at: CGPoint(x: 15, y: 15), tolerance: 0))
        XCTAssertFalse(text.hitTest(at: CGPoint(x: 5, y: 5), tolerance: 0))
    }

    func testTopmostHitWins() {
        var doc = Document(canvasSize: CGSize(width: 100, height: 100))
        doc.annotations = [Annotation(kind: .rectangle, start: .zero, end: CGPoint(x: 50, y: 50), filled: true),
                           Annotation(kind: .blur, start: .zero, end: CGPoint(x: 50, y: 50))]
        XCTAssertEqual(doc.hitIndex(at: CGPoint(x: 25, y: 25), tolerance: 2), 1)
        XCTAssertNil(doc.hitIndex(at: CGPoint(x: 90, y: 90), tolerance: 2))
    }

    func testResizeMath() {
        let r = CGRect(x: 10, y: 10, width: 100, height: 50)
        XCTAssertEqual(resizedRect(r, handle: .bottomRight, to: CGPoint(x: 200, y: 100)), CGRect(x: 10, y: 10, width: 190, height: 90))
        XCTAssertEqual(resizedRect(r, handle: .topLeft, to: CGPoint(x: 0, y: 0)), CGRect(x: 0, y: 0, width: 110, height: 60))
        XCTAssertEqual(resizedRect(r, handle: .right, to: CGPoint(x: 60, y: 999)), CGRect(x: 10, y: 10, width: 50, height: 50))
        // dragging past the opposite edge flips instead of going negative
        XCTAssertEqual(resizedRect(r, handle: .left, to: CGPoint(x: 150, y: 0)), CGRect(x: 110, y: 10, width: 40, height: 50))

        var a = Annotation(kind: .rectangle, start: CGPoint(x: 10, y: 10), end: CGPoint(x: 110, y: 60))
        a = a.resized(handle: .bottom, to: CGPoint(x: 0, y: 160))
        XCTAssertEqual(a.bounds, CGRect(x: 10, y: 10, width: 100, height: 150))

        var l = Annotation(kind: .arrow, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 10, y: 10))
        l = l.resized(handle: .lineEnd, to: CGPoint(x: 50, y: 5))
        XCTAssertEqual(l.end, CGPoint(x: 50, y: 5)); XCTAssertEqual(l.start, .zero)
    }

    func testHandleHitAndMove() {
        let a = Annotation(kind: .rectangle, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 100, y: 100))
        XCTAssertEqual(handleHit(in: a.handles, at: CGPoint(x: 98, y: 3), radius: 8), .topRight)
        XCTAssertEqual(handleHit(in: a.handles, at: CGPoint(x: 50, y: 99), radius: 8), .bottom)
        XCTAssertNil(handleHit(in: a.handles, at: CGPoint(x: 50, y: 50), radius: 8))
        let m = a.moved(by: CGSize(width: 5, height: -3))
        XCTAssertEqual(m.start, CGPoint(x: 5, y: -3)); XCTAssertEqual(m.end, CGPoint(x: 105, y: 97))
    }

    // MARK: Session / undo

    func testUndoRedoAndDirty() {
        let s = EditorSession(document: Document(canvasSize: CGSize(width: 10, height: 10)))
        XCTAssertFalse(s.isDirty); XCTAssertFalse(s.canUndo)
        s.mutate { $0.annotations.append(Annotation(kind: .rectangle)) }
        XCTAssertTrue(s.isDirty); XCTAssertEqual(s.document.annotations.count, 1)
        s.markSaved(); XCTAssertFalse(s.isDirty)
        s.mutate { $0.annotations.append(Annotation(kind: .line)) }
        XCTAssertTrue(s.isDirty)
        s.undo(); XCTAssertEqual(s.document.annotations.count, 1); XCTAssertFalse(s.isDirty)
        s.undo(); XCTAssertEqual(s.document.annotations.count, 0); XCTAssertTrue(s.isDirty)
        s.redo(); s.redo(); XCTAssertEqual(s.document.annotations.count, 2)
        s.undo(); s.mutate { $0.annotations.removeAll() }
        XCTAssertFalse(s.canRedo)
        s.checkpoint(); s.document.cropRect = CGRect(x: 0, y: 0, width: 5, height: 5); s.cancelCheckpoint()
        XCTAssertNil(s.document.cropRect)
    }

    @MainActor func testPresenterOpensWindowlessInit() {
        _ = EditorPresenter()   // compile/link smoke test; GUI not exercised
    }
}

private func XCTAssertEqual(_ a: [Int], _ b: [Int], accuracy: Int, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) where abs(x - y) > accuracy {
        XCTFail("\(a) != \(b) (+/- \(accuracy))", file: file, line: line); return
    }
}
