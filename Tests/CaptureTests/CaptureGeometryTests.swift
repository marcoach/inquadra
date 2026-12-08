import XCTest
import CoreGraphics
@testable import InquadraCapture

final class CaptureGeometryTests: XCTestCase {
    func testNormalizedRectAnyDirection() {
        let r = CGRect(x: 10, y: 20, width: 30, height: 40)
        XCTAssertEqual(CaptureGeometry.normalizedRect(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 40, y: 60)), r)
        XCTAssertEqual(CaptureGeometry.normalizedRect(from: CGPoint(x: 40, y: 60), to: CGPoint(x: 10, y: 20)), r)
        XCTAssertEqual(CaptureGeometry.normalizedRect(from: CGPoint(x: 40, y: 20), to: CGPoint(x: 10, y: 60)), r)
        XCTAssertEqual(CaptureGeometry.normalizedRect(from: .zero, to: .zero).size, .zero)
    }

    func testQuartzToAppKit() {
        let q = CGRect(x: 100, y: 50, width: 200, height: 100)
        XCTAssertEqual(CaptureGeometry.appKitRect(fromQuartz: q, primaryScreenHeight: 1000),
                       CGRect(x: 100, y: 850, width: 200, height: 100))
    }

    func testDisplayLocalRectFlipsY() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // bottom-left 100x50 square in AppKit is at y=850 in top-left space
        let l = CaptureGeometry.displayLocalRect(globalAppKitRect: CGRect(x: 0, y: 0, width: 100, height: 50), screenFrame: screen)
        XCTAssertEqual(l, CGRect(x: 0, y: 850, width: 100, height: 50))
    }

    func testSecondaryScreenOffset() {
        // secondary display to the right and raised
        let screen = CGRect(x: 1440, y: 200, width: 1920, height: 1080)
        let r = CGRect(x: 1540, y: 300, width: 400, height: 300)
        let l = CaptureGeometry.displayLocalRect(globalAppKitRect: r, screenFrame: screen)
        XCTAssertEqual(l, CGRect(x: 100, y: 1280 - 600, width: 400, height: 300))
    }

    func testPixelRectRetinaScale() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let p = CaptureGeometry.pixelRect(globalAppKitRect: CGRect(x: 10, y: 800, width: 100, height: 50),
                                          screenFrame: screen, scale: 2)
        XCTAssertEqual(p, CGRect(x: 20, y: 100, width: 200, height: 100))
    }

    func testPixelRectClampedAndEmpty() {
        let screen = CGRect(x: 0, y: 0, width: 100, height: 100)
        let p = CaptureGeometry.pixelRect(globalAppKitRect: CGRect(x: 50, y: 50, width: 200, height: 200),
                                          screenFrame: screen, scale: 2)
        XCTAssertEqual(p, CGRect(x: 100, y: 0, width: 100, height: 100))
        XCTAssertNil(CaptureGeometry.pixelRect(globalAppKitRect: CGRect(x: 500, y: 500, width: 10, height: 10),
                                               screenFrame: screen, scale: 2))
    }

    func testSizeLabelAndHitTest() {
        XCTAssertEqual(CaptureGeometry.sizeLabel(pointSize: CGSize(width: 100.5, height: 50), scale: 2), "201×100 px")
        let frames = [CGRect(x: 0, y: 0, width: 50, height: 50), CGRect(x: 0, y: 0, width: 200, height: 200)]
        XCTAssertEqual(CaptureGeometry.firstIndex(containing: CGPoint(x: 10, y: 10), in: frames), 0)
        XCTAssertEqual(CaptureGeometry.firstIndex(containing: CGPoint(x: 100, y: 100), in: frames), 1)
        XCTAssertNil(CaptureGeometry.firstIndex(containing: CGPoint(x: 300, y: 300), in: frames))
    }
}

final class FrameDedupeTests: XCTestCase {
    private func image(gray: UInt8, stripe: Bool = false) -> CGImage {
        let w = 200, h = 300
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        ctx.setFillColor(gray: CGFloat(gray) / 255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        if stripe { ctx.setFillColor(gray: 0, alpha: 1); ctx.fill(CGRect(x: 0, y: 100, width: w, height: 60)) }
        return ctx.makeImage()!
    }

    func testIdenticalFrames() {
        let a = FrameDedupe.signature(of: image(gray: 200))!, b = FrameDedupe.signature(of: image(gray: 200))!
        XCTAssertEqual(a.count, FrameDedupe.side * FrameDedupe.side)
        XCTAssertTrue(FrameDedupe.areIdentical(a, b))
    }

    func testDifferentFrames() {
        let a = FrameDedupe.signature(of: image(gray: 200))!
        XCTAssertFalse(FrameDedupe.areIdentical(a, FrameDedupe.signature(of: image(gray: 200, stripe: true))!))
        XCTAssertFalse(FrameDedupe.areIdentical(a, FrameDedupe.signature(of: image(gray: 100))!))
    }

    func testMismatchedOrEmpty() {
        XCTAssertFalse(FrameDedupe.areIdentical([], []))
        XCTAssertFalse(FrameDedupe.areIdentical([1, 2], [1]))
        XCTAssertTrue(FrameDedupe.areIdentical([1, 2, 3], [1, 2, 3], meanTolerance: 0))
    }
}
