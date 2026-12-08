import XCTest
import CoreGraphics
import ImageIO
@testable import InquadraStitch

/// Diagnostic, runs only when INQUADRA_DEBUG_STITCH points to a PNG made of whole frames stacked vertically.
final class RealFramesDiagnostics: XCTestCase {
    func testDiagnoseRealFrames() throws {
        guard let path = ProcessInfo.processInfo.environment["INQUADRA_DEBUG_STITCH"] else { throw XCTSkip("no image") }
        let src = try XCTUnwrap(CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil))
        let img = try XCTUnwrap(CGImageSourceCreateImageAtIndex(src, 0, nil))
        let st = OverlapStitcher()
        let a = try XCTUnwrap(st.analyze(img))
        // Frame height = first row > 50 whose signature equals row 0..9.
        func rowEq(_ r1: Int, _ r2: Int) -> Bool {
            var s = 0; for k in 0..<a.bins { s += abs(Int(a.sig[r1*a.bins+k]) - Int(a.sig[r2*a.bins+k])) }
            return Double(s) / Double(a.bins) <= 1.5
        }
        var fh = 0
        for r in 100..<a.h - 40 where (0..<40).allSatisfy({ rowEq($0, r + $0) }) { fh = r; break }
        print("DIAG image \(img.width)x\(img.height) frameHeight=\(fh)")
        XCTAssert(fh > 0)
        let n = img.height / fh
        let frames = (0..<n).compactMap { img.cropping(to: CGRect(x: 0, y: $0 * fh, width: img.width, height: fh)) }
        for i in 0..<(frames.count - 1) {
            let p = st.analyze(frames[i])!, c = st.analyze(frames[i + 1])!
            let rel = st.relate(p, c, canTrimFooter: true)
            print("DIAG pair \(i)->\(i+1): \(rel)")
        }
        let t0 = Date()
        let out = try XCTUnwrap(st.stitch(frames))
        print("DIAG stitched \(frames.count) frames -> \(out.width)x\(out.height) in \(Date().timeIntervalSince(t0))s")
        let url = URL(fileURLWithPath: NSTemporaryDirectory() + "inquadra-diag/stitched.png")
        let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
        CGImageDestinationAddImage(dst, out, nil); CGImageDestinationFinalize(dst)
        try? FileManager.default.createDirectory(atPath: NSTemporaryDirectory() + "inquadra-diag", withIntermediateDirectories: true)
        for (i, f) in frames.prefix(3).enumerated() {
            let url = URL(fileURLWithPath: NSTemporaryDirectory() + "inquadra-diag/f\(i).png")
            let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(d, f, nil); CGImageDestinationFinalize(d)
        }
    }
}
