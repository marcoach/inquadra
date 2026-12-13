import XCTest
import CoreGraphics
@testable import InquadraStitch

/// Regression tests ported from the Windows suite (`OverlayRegressionTests.cs`, `PhaseCorrelationTests.cs`).
/// The RNG is a value type passed by copy, exactly like the C# `Rng` struct, so the generated content matches.
final class WindowsParityTests: XCTestCase {

    // MARK: - Helpers (mirror the C# ones)

    static func makeContent(_ width: Int, _ height: Int, _ g: RNG) -> [UInt8] {
        var g = g
        var px = [UInt8](repeating: 255, count: width * height)
        for row in 0..<(height / 40) {
            let base: UInt8 = row % 2 == 0 ? 245 : 255
            for y in (row * 40)..<(row * 40 + 40) { for x in 0..<width { px[y * width + x] = base } }
            var xx = 20
            while xx < width - 40 {
                let w = Int(g.next() % 25) + 6
                let shade = UInt8(g.next() % 101 + 20)
                for y in (row * 40 + 12)..<(row * 40 + 28) { for x2 in xx..<min(xx + w, width) { px[y * width + x2] = shade } }
                xx += w + Int(g.next() % 17) + 4
            }
        }
        return px
    }

    static func grayImage(_ px: [UInt8], _ width: Int, _ height: Int) -> CGImage {
        var d = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<px.count { d[i * 4] = px[i]; d[i * 4 + 1] = px[i]; d[i * 4 + 2] = px[i] }
        return Pix(w: width, h: height, d: d).image
    }

    static func grayImageNoisy(_ px: [UInt8], _ width: Int, _ height: Int, _ g: RNG, _ amp: Int) -> CGImage {
        var g = g
        var d = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<px.count {
            let n = Int(g.next() % UInt64(2 * amp + 1)) - amp
            let v = UInt8(min(255, max(0, Int(px[i]) + n)))
            d[i * 4] = v; d[i * 4 + 1] = v; d[i * 4 + 2] = v
        }
        return Pix(w: width, h: height, d: d).image
    }

    // MARK: - Stitcher

    /// Per-frame noise across the whole body: the right shift scores above the absolute threshold, but the
    /// frames must still align instead of being appended whole ("multiplied screens").
    func testNoisyBodyStillStitches() throws {
        let W = 220, H = 2400, FH = 240
        let g = RNG(s: 0x5EED42)
        let content = Self.makeContent(W, H, g)
        let steps = [48, 36, 60, 52, 44, 58, 40]
        var frames: [CGImage] = []
        var y = 0
        for i in 0...steps.count {
            frames.append(Self.grayImageNoisy(Array(content[(y * W)..<((y + FH) * W)]), W, FH, g, 6))
            if i < steps.count { y += steps[i] }
        }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        let expected = FH + steps.reduce(0, +)
        XCTAssertLessThan(out.height, expected + FH, "frames were appended whole: height \(out.height)")
        XCTAssertLessThan(abs(out.height - expected), FH / 2, "height \(out.height) vs expected ~\(expected)")
    }

    /// A mostly-white page with sparse text: the white background matches at every shift, yet the scroll
    /// must be detected (not "only the first frame kept").
    func testSparseWhitePageScrolls() throws {
        let W = 300, H = 2400, FH = 300
        var g = RNG(s: 0xB1A0C)
        var page = [UInt8](repeating: 255, count: W * H)
        var line = 0
        while line * 14 < H {
            let y = line * 14 + 4
            if y >= H { break }
            var x = 16
            while x < W - 30 {
                let w = 12 + Int(g.next() % 40)
                let shade = UInt8(30 + g.next() % 70)
                for yy in y..<min(y + 6, H) { for xx in x..<max(x, min(x + w, W - 10)) { page[yy * W + xx] = shade } }
                x += w + 6 + Int(g.next() % 14)
            }
            line += 1
        }
        let steps = [40, 32, 48, 36, 44, 38]
        var frames: [CGImage] = []
        var y = 0
        for i in 0...steps.count {
            frames.append(Self.grayImageNoisy(Array(page[(y * W)..<((y + FH) * W)]), W, FH, g, 3))
            if i < steps.count { y += steps[i] }
        }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        let expected = FH + steps.reduce(0, +)
        XCTAssertGreaterThan(out.height, FH + 20, "only the first frame was kept: height \(out.height)")
        XCTAssertLessThan(abs(out.height - expected), FH / 2, "height \(out.height) vs expected ~\(expected)")
    }

    /// Only part of the width scrolls (static left sidebar + static top toolbar, like Finder/Explorer).
    func testPartialWidthScrollWithStaticSidebar() throws {
        let W = 240, H = 2400, FH = 240, sidebarW = 70, topH = 24
        let g = RNG(s: 0x5A1DEB)
        let doc = Self.makeContent(W, H, g)
        let sidebar = Self.makeContent(W, FH, g)
        let toolbar = Self.makeContent(W, topH, g)
        let steps = [46, 38, 58, 50, 42, 54]
        var frames: [CGImage] = []
        var y = 0
        for i in 0...steps.count {
            var f = Array(doc[(y * W)..<((y + FH) * W)])
            for r in 0..<FH { for x in 0..<sidebarW { f[r * W + x] = sidebar[r * W + x] } }
            for r in 0..<topH { for x in 0..<W { f[r * W + x] = toolbar[r * W + x] } }
            frames.append(Self.grayImageNoisy(f, W, FH, g, 4))
            if i < steps.count { y += steps[i] }
        }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        let expected = FH + steps.reduce(0, +)
        XCTAssertLessThan(out.height, expected + FH, "static sidebar blocked matching: height \(out.height)")
        XCTAssertLessThan(abs(out.height - expected), FH / 2, "height \(out.height) vs expected ~\(expected)")
    }

    /// Phase correlation must lock onto the moving content box even with large static top/bottom bands.
    func testPhaseGuessIgnoresLargeStaticTopAndBottomBands() throws {
        let W = 200, H = 2000, FH = 600, topH = 220, botH = 180, step = 120
        let g = RNG(s: 0x4B0DED)
        let doc = Self.makeContent(W, H, g)
        let topBand = Self.makeContent(W, topH, g)
        let botBand = Self.makeContent(W, botH, g)
        func frame(_ y0: Int) -> [UInt8] {
            var f = Array(doc[(y0 * W)..<((y0 + FH) * W)])
            for r in 0..<topH { for x in 0..<W { f[r * W + x] = topBand[r * W + x] } }
            for r in 0..<botH { for x in 0..<W { f[(FH - botH + r) * W + x] = botBand[r * W + x] } }
            return f
        }
        let st = OverlapStitcher()
        let a = try XCTUnwrap(st.analyze(Self.grayImage(frame(0), W, FH)))
        let b = try XCTUnwrap(st.analyze(Self.grayImage(frame(step), W, FH)))
        let g2 = st.phaseGuess(src: a, dst: b, cols: Array(0..<a.bins))
        XCTAssertLessThanOrEqual(abs(g2.dy - step), 3, "dy \(g2.dy) vs step \(step) (resp \(g2.response))")
        XCTAssertGreaterThan(g2.response, 0.1, "response \(g2.response) too low for a clean moving box")
    }

    /// A browser region including the fixed toolbar/URL bar: the body must be stitched, not every frame
    /// appended whole ("repeated screenshots").
    func testScrollWithFixedTopMenuStitches() throws {
        for topH in [96, 160, 240] {
            let W = 420, H = 3000, FH = 640
            let g = RNG(s: 0x111 + UInt64(topH))
            let doc = Self.makeContent(W, H, g)
            let menu = Self.makeContent(W, topH, g)
            let steps = [52, 44, 63, 48, 57, 50]
            var frames: [CGImage] = []
            var y = 0
            for i in 0...steps.count {
                var f = Array(doc[(y * W)..<((y + FH) * W)])
                for r in 0..<topH { for x in 0..<W { f[r * W + x] = menu[r * W + x] } }
                frames.append(Self.grayImageNoisy(f, W, FH, g, 4))
                if i < steps.count { y += steps[i] }
            }
            let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
            let expected = FH + steps.reduce(0, +)
            XCTAssertLessThan(out.height, expected + FH, "topH \(topH): frames appended whole: \(out.height) vs ~\(expected)")
            XCTAssertLessThan(abs(out.height - expected), FH / 2, "topH \(topH): height \(out.height) vs ~\(expected)")
        }
    }

    /// No scroll, but a hover highlight recolours a row band: those frames must be dropped, not appended.
    func testHoverHighlightIsNotScrolledAndAppended() throws {
        let W = 400, FH = 500, bandH = 40
        let base = Self.makeContent(W, FH, RNG(s: 0x404F12))
        var frames = [Self.grayImage(base, W, FH)]
        for top in [120, 220, 320, 400, 160] {
            var f = base
            for r in top..<min(top + bandH, FH) { for x in 0..<W { f[r * W + x] = UInt8(min(255, Int(f[r * W + x]) + 70)) } }
            frames.append(Self.grayImage(f, W, FH))
        }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        XCTAssertLessThanOrEqual(out.height, FH + bandH, "hover highlights were appended as scrolls: height \(out.height)")
    }

    /// Same view with fresh capture noise in every frame (no scroll): must stay one frame tall.
    func testStillFramesWithNoiseAreNotDuplicated() throws {
        let W = 300, FH = 400
        var g = RNG(s: 0xF00D)
        let base = Self.makeContent(W, FH, g)
        var frames: [CGImage] = []
        for _ in 0..<6 { frames.append(Self.grayImageNoisy(base, W, FH, g, 3)); _ = g.next() }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        XCTAssertEqual(out.height, FH, "still frames were appended: height \(out.height)")
    }

    // MARK: - Phase correlation

    static func pcContent(_ w: Int, _ h: Int, _ g: RNG) -> [Float] {
        var g = g
        var px = [Float](repeating: 255, count: w * h)
        for y in 0..<h where y % 13 == 0 {
            var x = 8
            while x < w - 10 {
                let ww = 6 + Int(g.next() % 24)
                let shade = Float(20 + g.next() % 120)
                for xx in x..<min(x + ww, w) { px[y * w + xx] = shade }
                x += ww + 4 + Int(g.next() % 10)
            }
        }
        return px
    }

    static func window(_ src: [Float], _ w: Int, _ y0: Int, _ h: Int) -> [Float] { Array(src[(y0 * w)..<((y0 + h) * w)]) }

    static func addNoise(_ src: [Float], _ g: RNG, _ amp: Int) -> [Float] {
        var g = g
        return src.map { min(255, max(0, $0 + Float(Int(g.next() % UInt64(2 * amp + 1)) - amp))) }
    }

    func testPhaseDetectsKnownShiftExactly() {
        for step in [37, 64, 120] {
            let w = 80, h = 256, src = h + step + 8
            let content = Self.pcContent(w, src, RNG(s: 0xC0FFEE))
            let r = PhaseCorrelation.detectVerticalScroll(Self.window(content, w, 0, h), Self.window(content, w, step, h), h: h, w: w)
            XCTAssertLessThanOrEqual(abs(r.dy - step), 1, "dy \(r.dy) vs step \(step)")
            XCTAssertGreaterThan(r.response, 0.1, "response \(r.response) too low")
        }
    }

    func testPhaseDetectsShiftUnderHeavyNoise() {
        let w = 80, h = 256, step = 53, src = h + step + 8
        let g = RNG(s: 0x5EED99)
        let content = Self.pcContent(w, src, g)
        let a = Self.addNoise(Self.window(content, w, 0, h), g, 10)
        let b = Self.addNoise(Self.window(content, w, step, h), g, 10)
        let r = PhaseCorrelation.detectVerticalScroll(a, b, h: h, w: w)
        XCTAssertLessThanOrEqual(abs(r.dy - step), 2, "dy \(r.dy) vs step \(step) (resp \(r.response))")
    }

    func testPhaseDetectsShiftOnMostlyWhiteSparsePage() {
        let w = 96, h = 256, step = 44, src = h + step + 8
        let g = RNG(s: 0xB1A0C)
        var px = [Float](repeating: 255, count: w * src)
        var sp = RNG(s: 0x7733)
        var y = 0
        while y < src {
            var x = 10 + Int(sp.next() % 5)
            while x < w - 10 { px[y * w + min(x, w - 1)] = 40; x += 6 + Int(sp.next() % 4) }
            y += 12 + Int(sp.next() % 10)
        }
        let a = Self.addNoise(Self.window(px, w, 0, h), g, 3)
        let b = Self.addNoise(Self.window(px, w, step, h), g, 3)
        let r = PhaseCorrelation.detectVerticalScroll(a, b, h: h, w: w)
        XCTAssertLessThanOrEqual(abs(r.dy - step), 2, "dy \(r.dy) vs step \(step) (resp \(r.response))")
    }

    func testPhaseIdenticalFramesReportZeroShiftHighConfidence() {
        let w = 80, h = 256
        let a = Self.pcContent(w, h, RNG(s: 0x1234))
        let r = PhaseCorrelation.detectVerticalScroll(a, a, h: h, w: w)
        XCTAssertEqual(r.dy, 0)
        XCTAssertGreaterThan(r.response, 0.5, "identical frames should be high confidence, got \(r.response)")
    }

    func testPhaseSurfacesAlternativeCandidateOnPeriodicContent() {
        let w = 80, h = 256, period = 40, step = 24, src = h + step + 8
        var g = RNG(s: 0x9E1D0)
        var proto = [Float](repeating: 255, count: w * period)
        var yy = 2
        while yy < period {
            var x = 6
            while x < w - 8 {
                let ww = 5 + Int(g.next() % 10)
                let sh = Float(30 + g.next() % 100)
                for xx in x..<min(x + ww, w) { proto[yy * w + xx] = sh }
                x += ww + 5
            }
            yy += 7
        }
        var px = [Float](repeating: 0, count: w * src)
        for y in 0..<src { for x in 0..<w { px[y * w + x] = proto[(y % period) * w + x] } }
        let r = PhaseCorrelation.detectVerticalScrollWithAlternative(Self.window(px, w, 0, h), Self.window(px, w, step, h), h: h, w: w)
        XCTAssertGreaterThan(r.altResponse, 0.3, "expected a strong alternative, altResp \(r.altResponse)")
        XCTAssertGreaterThanOrEqual(abs(r.altDy - r.dy), 5, "alternative \(r.altDy) too close to primary \(r.dy)")
    }

    func testPhaseUnrelatedFramesReportLowConfidence() {
        let w = 80, h = 256
        let a = Self.pcContent(w, h, RNG(s: 0xAAAA))
        let b = Self.pcContent(w, h, RNG(s: 0xBBBB))
        let r = PhaseCorrelation.detectVerticalScroll(a, b, h: h, w: w)
        XCTAssertLessThan(r.response, 0.3, "unrelated frames should be low confidence, got \(r.response)")
    }
}
