import XCTest
import CoreGraphics
@testable import InquadraStitch

/// Regression: real apps show a translucent header (content blurred behind it, differs every frame)
/// and an overlay scroll bar near the bottom while scrolling. Frames must still be matched and the
/// bar must not be copied into every seam.
final class OverlayRegressionTests: XCTestCase {
    private func makeContent(width: Int, height: Int) -> [UInt8] {
        var g = SystemRandomNumberGenerator()
        var px = [UInt8](repeating: 255, count: width * height)
        // text-like rows: dark random blocks in 40px rows, alternating light stripes
        for row in 0..<(height / 40) {
            let base: UInt8 = row % 2 == 0 ? 245 : 255
            for y in (row * 40)..<(row * 40 + 40) { for x in 0..<width { px[y * width + x] = base } }
            var x = 20
            while x < width - 40 {
                let w = Int.random(in: 6...30, using: &g)
                let shade = UInt8.random(in: 20...120, using: &g)
                for y in (row * 40 + 12)..<(row * 40 + 28) { for xx in x..<min(x + w, width) { px[y * width + xx] = shade } }
                x += w + Int.random(in: 4...20, using: &g)
            }
        }
        return px
    }

    private func image(_ px: [UInt8], width: Int, height: Int) -> CGImage {
        var data = px
        let ctx = CGContext(data: &data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        return ctx.makeImage()!
    }

    func testTranslucentHeaderAndOverlayBar() throws {
        let W = 400, H = 3000, FH = 600, header = 50
        let content = makeContent(width: W, height: H)
        var frames: [CGImage] = []
        var y = 0
        let steps = [44, 31, 82, 139, 56, 125, 200, 90]
        var g = SystemRandomNumberGenerator()
        for i in 0...steps.count {
            var f = Array(content[(y * W)..<((y + FH) * W)])
            // translucent header: random noise each frame
            for r in 0..<header { for x in 0..<W { f[r * W + x] = UInt8.random(in: 200...230, using: &g) } }
            // overlay scroll bar: dark band rows FH-34..<FH-12 (clean rows below it), except first/last frame
            if i > 0 && i < steps.count {
                for r in (FH - 34)..<(FH - 12) { for x in 6..<(W - 30) { f[r * W + x] = 90 } }
            }
            frames.append(image(f, width: W, height: FH))
            if i < steps.count { y += steps[i] }
        }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        let expected = FH + steps.reduce(0, +)
        XCTAssertLessThan(abs(out.height - expected), 60, "height \(out.height) vs expected ~\(expected)")
        // No seam row may be the dark overlay bar (value 90 across most of the width).
        var buf = [UInt8](repeating: 0, count: out.width * out.height)
        let ctx = CGContext(data: &buf, width: out.width, height: out.height, bitsPerComponent: 8, bytesPerRow: out.width,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.draw(out, in: CGRect(x: 0, y: 0, width: out.width, height: out.height))
        var barRows = 0
        for r in 0..<(out.height - 40) {
            var dark = 0
            for x in 6..<(W - 30) where buf[r * W + x] == 90 { dark += 1 }
            if dark > (W - 36) * 9 / 10 { barRows += 1 }
        }
        XCTAssertEqual(barRows, 0, "overlay bar copied into \(barRows) rows")
    }
}
