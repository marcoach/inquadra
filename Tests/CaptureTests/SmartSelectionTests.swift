import XCTest
import CoreGraphics
@testable import InquadraCapture

final class SmartSelectionTests: XCTestCase {
    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let window = CGRect(x: 100, y: 100, width: 1000, height: 700)

    func testOrderingFinestToCoarsest() {
        let els = [
            RawElementFrame(role: "AXScrollArea", rect: CGRect(x: 100, y: 100, width: 900, height: 600)),
            RawElementFrame(role: "AXImage", rect: CGRect(x: 200, y: 200, width: 100, height: 80)),
            RawElementFrame(role: "AXGroup", rect: CGRect(x: 150, y: 150, width: 400, height: 300)),
        ]
        let s = SuggestionBuilder.build(elements: els, window: window, screen: screen)
        XCTAssertEqual(s.map(\.kind), [.element(role: "AXImage"), .element(role: "AXGroup"),
                                       .element(role: "AXScrollArea"), .window, .screen])
        XCTAssertEqual(s[0].title, "Immagine")
        XCTAssertEqual(s[3].label(scale: 2), "Finestra · 2000×1400 px")
    }

    func testDedupeSmallAndRoleFiltering() {
        let els = [
            RawElementFrame(role: "AXGroup", rect: CGRect(x: 200, y: 200, width: 300, height: 200)),
            RawElementFrame(role: "AXScrollArea", rect: CGRect(x: 202, y: 198, width: 301, height: 203)), // within 4pt
            RawElementFrame(role: "AXGroup", rect: CGRect(x: 300, y: 300, width: 59, height: 100)),       // too narrow
            RawElementFrame(role: "AXGroup", rect: CGRect(x: 300, y: 300, width: 100, height: 39)),       // too short
            RawElementFrame(role: "AXButton", rect: CGRect(x: 300, y: 300, width: 100, height: 100)),     // not a container
            RawElementFrame(role: "AXGroup", rect: window.insetBy(dx: 2, dy: 2)),                          // == window
        ]
        let s = SuggestionBuilder.build(elements: els, window: window, screen: screen)
        XCTAssertEqual(s.count, 3)
        XCTAssertEqual(s[0].kind, .element(role: "AXGroup"))
        XCTAssertEqual(s[1].kind, .window)
        XCTAssertEqual(s[2].kind, .screen)
    }

    func testClippingAndNoWindow() {
        let els = [RawElementFrame(role: "AXGroup", rect: CGRect(x: 0, y: 0, width: 5000, height: 5000))]
        let s = SuggestionBuilder.build(elements: els, window: window, screen: screen)
        XCTAssertEqual(s.count, 2)                       // clipped element == window -> dropped
        XCTAssertEqual(s[0].rect, window)
        let none = SuggestionBuilder.build(elements: els, window: nil, screen: screen)
        XCTAssertEqual(none.map(\.kind), [.screen])
        // window clipped to screen; fullscreen window absorbs the screen level
        let full = SuggestionBuilder.build(elements: [], window: screen.insetBy(dx: -50, dy: -50), screen: screen)
        XCTAssertEqual(full.map(\.kind), [.window])
    }

    func testLevelSteppingClamped() {
        XCTAssertEqual(SuggestionLevel.step(0, up: false, count: 4), 0)
        XCTAssertEqual(SuggestionLevel.step(0, up: true, count: 4), 1)
        XCTAssertEqual(SuggestionLevel.step(3, up: true, count: 4), 3)
        XCTAssertEqual(SuggestionLevel.step(3, up: false, count: 4), 2)
        XCTAssertEqual(SuggestionLevel.step(0, up: true, count: 0), 0)
    }

    func testClickVsDrag() {
        XCTAssertTrue(ClickDrag.isClick(from: .zero, to: CGPoint(x: 2, y: 2)))
        XCTAssertTrue(ClickDrag.isClick(from: .zero, to: CGPoint(x: 3.9, y: 0)))
        XCTAssertFalse(ClickDrag.isClick(from: .zero, to: CGPoint(x: 4, y: 0)))
        XCTAssertFalse(ClickDrag.isClick(from: .zero, to: CGPoint(x: 3, y: 3)))   // ~4.24
    }

    func testPanelPlacement() {
        let vis = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let size = CGSize(width: 340, height: 120)
        // below
        var f = PanelPlacement.frame(panelSize: size, region: CGRect(x: 500, y: 400, width: 300, height: 200), visible: vis)
        XCTAssertEqual(f.maxY, 400 - 12); XCTAssertEqual(f.midX, 650)
        // above (no room below)
        let region = CGRect(x: 500, y: 50, width: 300, height: 200)
        f = PanelPlacement.frame(panelSize: size, region: region, visible: vis)
        XCTAssertEqual(f.minY, 262); XCTAssertFalse(f.intersects(region))
        // clamped horizontally at the screen edge
        f = PanelPlacement.frame(panelSize: size, region: CGRect(x: 0, y: 400, width: 100, height: 100), visible: vis)
        XCTAssertEqual(f.minX, 0)
        f = PanelPlacement.frame(panelSize: size, region: CGRect(x: 1380, y: 400, width: 60, height: 100), visible: vis)
        XCTAssertEqual(f.maxX, 1440)
        // no vertical room: beside
        let tall = CGRect(x: 100, y: 0, width: 400, height: 875)
        f = PanelPlacement.frame(panelSize: size, region: tall, visible: vis)
        XCTAssertFalse(f.intersects(tall)); XCTAssertTrue(vis.contains(f))
        // full screen: stays on screen
        f = PanelPlacement.frame(panelSize: size, region: vis, visible: vis)
        XCTAssertTrue(vis.contains(f))
    }

    func testAXTopLeftToAppKitMultiScreen() {
        // primary 1440x900 at origin; second screen above it; third to the left, lower.
        let frames = [CGRect(x: 0, y: 0, width: 1440, height: 900),
                      CGRect(x: 0, y: 900, width: 1920, height: 1080),
                      CGRect(x: -1280, y: -124, width: 1280, height: 1024)]
        let h = AXCoordinates.primaryHeight(screenFrames: [frames[1], frames[0], frames[2]])
        XCTAssertEqual(h, 900)
        // AX point on the screen above the primary has negative y.
        let p = AXCoordinates.appKitPoint(fromTopLeft: CGPoint(x: 100, y: -500), primaryHeight: h)
        XCTAssertEqual(p, CGPoint(x: 100, y: 1400)); XCTAssertTrue(frames[1].contains(p))
        // left screen: AX x negative
        let q = AXCoordinates.appKitPoint(fromTopLeft: CGPoint(x: -600, y: 500), primaryHeight: h)
        XCTAssertEqual(q, CGPoint(x: -600, y: 400)); XCTAssertTrue(frames[2].contains(q))
        // rect conversion and round trip
        let r = AXCoordinates.appKitRect(fromTopLeft: CGRect(x: 100, y: -500, width: 200, height: 100), primaryHeight: h)
        XCTAssertEqual(r, CGRect(x: 100, y: 1300, width: 200, height: 100))
        XCTAssertEqual(AXCoordinates.topLeftPoint(fromAppKit: p, primaryHeight: h), CGPoint(x: 100, y: -500))
    }
}

final class PreviewDownscaleTests: XCTestCase {
    func testDownscaleKeepsAspect() throws {
        let ctx = CGContext(data: nil, width: 1200, height: 900, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let small = try XCTUnwrap(ScreenCaptureService.downscale(ctx.makeImage()!, toWidth: 120))
        XCTAssertEqual(small.width, 120)
        XCTAssertEqual(small.height, 90)
    }
}
