import XCTest
import CoreGraphics
import InquadraCore
import InquadraStitch

struct RNG {
    var s: UInt64
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s >> 33 }
}

/// RGBA opaque byte buffer, row-major top-down.
struct Pix {
    var w: Int, h: Int
    var d: [UInt8]
    init(w: Int, h: Int, d: [UInt8]) { self.w = w; self.h = h; self.d = d }

    /// Noise, optionally "text-like" (many blank rows between noisy stripes).
    static func tall(w: Int, h: Int, seed: UInt64, textLike: Bool = false) -> Pix {
        var r = RNG(s: seed)
        var d = [UInt8](repeating: 255, count: w * h * 4)
        var y = 0
        while y < h {
            let band = textLike ? Int(r.next() % 14) + 6 : 1
            let blank = textLike && r.next() % 3 == 0
            for yy in y..<min(h, y + band) where !blank {
                let tint = UInt8(r.next() % 256)
                for x in 0..<w {
                    let o = (yy * w + x) * 4
                    let on = !textLike || (x / 7) % 3 != 0
                    d[o] = on ? UInt8(r.next() % 256) : 255
                    d[o + 1] = on ? tint : 255
                    d[o + 2] = on ? UInt8(r.next() % 256) : 255
                    d[o + 3] = 255
                }
            }
            y += band
        }
        return Pix(w: w, h: h, d: d)
    }

    func rows(_ y: Int, _ n: Int) -> Pix { Pix(w: w, h: n, d: Array(d[(y * w * 4)..<((y + n) * w * 4)])) }

    mutating func paint(rows y: Int, _ n: Int, with src: Pix) {
        d.replaceSubrange((y * w * 4)..<((y + n) * w * 4), with: src.d[0..<(n * w * 4)])
    }

    var image: CGImage {
        let p = CGDataProvider(data: Data(d) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                       provider: p, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    static func read(_ img: CGImage) -> Pix {
        let w = img.width, h = img.height
        var d = [UInt8](repeating: 0, count: w * h * 4)
        d.withUnsafeMutableBytes { p in
            let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return Pix(w: w, h: h, d: d)
    }
}

final class StitcherTests: XCTestCase {
    let W = 400, H = 600, TOTAL = 3000

    func windows(_ src: Pix, ys: [Int], h: Int, header: Pix? = nil, footer: Pix? = nil) -> [CGImage] {
        ys.map { y in
            var f = src.rows(y, h)
            if let hd = header { f.paint(rows: 0, hd.h, with: hd) }
            if let ft = footer { f.paint(rows: h - ft.h, ft.h, with: ft) }
            return f.image
        }
    }

    func assertEqual(_ out: CGImage?, _ expected: Pix, file: StaticString = #filePath, line: UInt = #line) {
        guard let out else { return XCTFail("nil output", file: file, line: line) }
        XCTAssertEqual(out.width, expected.w, file: file, line: line)
        XCTAssertEqual(out.height, expected.h, "height", file: file, line: line)
        guard out.width == expected.w, out.height == expected.h else { return }
        XCTAssertTrue(Pix.read(out).d == expected.d, "pixels differ", file: file, line: line)
    }

    func testEmptyAndSingle() {
        let s = OverlapStitcher()
        XCTAssertNil(s.stitch([]))
        let img = Pix.tall(w: 50, h: 80, seed: 1).image
        let out = s.stitch([img])
        XCTAssertEqual(out?.width, 50); XCTAssertEqual(out?.height, 80)
    }

    func testEvenSteps() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 7)
        let ys = Array(stride(from: 0, through: TOTAL - H, by: 200))
        assertEqual(OverlapStitcher().stitch(windows(src, ys: ys, h: H)), src)
    }

    func testUnevenStepsTextLike() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 11, textLike: true)
        let ys = [0, 150, 450, 500, 920, 930, 1400, 1700, 2000, 2150, 2400]
        assertEqual(OverlapStitcher().stitch(windows(src, ys: ys, h: H)), src.rows(0, 2400 + H))
    }

    func testRepeatedIdenticalFrame() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 13)
        let ys = [0, 200, 200, 200, 500, 500, 900]
        assertEqual(OverlapStitcher().stitch(windows(src, ys: ys, h: H)), src.rows(0, 900 + H))
    }

    func testStickyHeader() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 17)
        let header = Pix.tall(w: W, h: 40, seed: 99)
        let ys = [0, 120, 300, 700, 1000, 1100, 1500]
        var expected = src.rows(0, 1500 + H)
        expected.paint(rows: 0, 40, with: header)
        assertEqual(OverlapStitcher().stitch(windows(src, ys: ys, h: H, header: header)), expected)
    }

    func testStickyHeaderAndFooter() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 19, textLike: true)
        let header = Pix.tall(w: W, h: 40, seed: 5)
        let footer = Pix.tall(w: W, h: 30, seed: 6)
        let ys = [0, 100, 250, 600, 900, 1300]
        var expected = src.rows(0, 1300 + H)
        expected.paint(rows: 0, 40, with: header)
        expected.paint(rows: expected.h - 30, 30, with: footer)
        assertEqual(OverlapStitcher().stitch(windows(src, ys: ys, h: H, header: header, footer: footer)), expected)
    }

    func testScrollBackUpIsSkipped() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 23)
        let ys = [0, 300, 600, 250, 900, 1200]
        assertEqual(OverlapStitcher().stitch(windows(src, ys: ys, h: H)), src.rows(0, 1200 + H))
    }

    func testFallbackAppendsWholeFrameWithoutOverlap() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 29)
        let ys = [0, 1000, 1300]   // first gap has no overlap; second overlaps
        var expected = Pix(w: W, h: 0, d: [])
        expected.d = src.rows(0, H).d + src.rows(1000, 300).d + src.rows(1300 + 300, 300).d
        expected.h = H + 300 + 300
        // frame 1 (1000..1600) is unmatched -> whole; frame 2 shift 300 -> last 300 rows
        let wins = windows(src, ys: ys, h: H)
        let out = OverlapStitcher().stitch(wins)
        XCTAssertEqual(out?.height, H + H + 300)
        let full = Pix.read(out!)
        XCTAssertTrue(Array(full.d[0..<(H * W * 4)]) == src.rows(0, H).d)
        XCTAssertTrue(Array(full.d[(H * W * 4)...]) == src.rows(1000, 900).d)
    }

    func testMismatchedFrameSkipped() {
        let src = Pix.tall(w: W, h: TOTAL, seed: 31)
        var wins = windows(src, ys: [0, 200, 400], h: H)
        wins.insert(src.rows(0, 300).image, at: 2)
        assertEqual(OverlapStitcher().stitch(wins), src.rows(0, 400 + H))
    }

    func testMaxHeightClamp() {
        var s = OverlapStitcher(); s.maxOutputHeight = 1500
        let src = Pix.tall(w: W, h: TOTAL, seed: 37)
        let ys = Array(stride(from: 0, through: TOTAL - H, by: 200))
        assertEqual(s.stitch(windows(src, ys: ys, h: H)), src.rows(0, 1500))
    }

    func testPerformance60Frames() {
        let w = 2000, h = 1500
        let src = Pix.tall(w: w, h: h + 59 * 100, seed: 41, textLike: true)
        let wins = windows(src, ys: (0..<60).map { $0 * 100 }, h: h)
        let t0 = Date()
        let out = OverlapStitcher().stitch(wins)
        let dt = Date().timeIntervalSince(t0)
        print("stitch 60x\(w)x\(h): \(dt)s")
        XCTAssertEqual(out?.height, h + 59 * 100)
        // The app ships a release build (~5 s here); unoptimized debug Swift is ~10x slower.
        #if DEBUG
        XCTAssertLessThan(dt, 120)
        #else
        XCTAssertLessThan(dt, 30)
        #endif
    }
}
