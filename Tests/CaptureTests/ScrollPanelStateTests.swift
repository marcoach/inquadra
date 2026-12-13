import XCTest
@testable import InquadraCapture

final class ScrollPanelStateTests: XCTestCase {
    func testStartsFixedWithOKAndScroll() {
        let s = ScrollPanelState()
        XCTAssertEqual(s.phase, .fixed)
        XCTAssertNil(s.outcome)
        XCTAssertTrue(s.showsOK)
        XCTAssertEqual(s.scrollButtonTitle, "Scroll")
        XCTAssertEqual(s.message, "Cattura pronta. OK per salvarla, oppure Scroll per catturarne di più scorrendo.")
        XCTAssertEqual(s.status(frames: 1), "Cattura pronta")
    }

    func testDefaultActionWhenFixedIsOK() {
        var s = ScrollPanelState()
        s.defaultAction()
        XCTAssertEqual(s.outcome, .ok)
    }

    func testScrollSwitchesToScrollingThenStop() {
        var s = ScrollPanelState()
        s.scrollOrStop()
        XCTAssertEqual(s.phase, .scrolling)
        XCTAssertNil(s.outcome)
        XCTAssertFalse(s.showsOK)
        XCTAssertEqual(s.scrollButtonTitle, "STOP")
        XCTAssertEqual(s.message, "Scorri la pagina, poi premi STOP per unire tutto.")
        s.scrollOrStop()
        XCTAssertEqual(s.outcome, .done)
    }

    func testDefaultActionWhenScrollingIsStop() {
        var s = ScrollPanelState(scrolling: true)
        XCTAssertTrue(s.isScrolling)
        s.defaultAction()
        XCTAssertEqual(s.outcome, .done)
    }

    func testDedicatedCommandStartsScrolling() {
        var s = ScrollPanelState()
        s.startScrolling()
        s.startScrolling() // idempotent
        XCTAssertEqual(s.phase, .scrolling)
        XCTAssertNil(s.outcome)
    }

    func testFirstOutcomeWins() {
        var s = ScrollPanelState()
        s.finish(.cancel)
        s.defaultAction()
        s.finish(.done)
        XCTAssertEqual(s.outcome, .cancel)
        s.startScrolling() // ignored once finished
        XCTAssertEqual(s.phase, .fixed)
    }

    func testScrollingStatusCountsFrames() {
        let s = ScrollPanelState(scrolling: true)
        XCTAssertEqual(s.status(frames: 0), "Scorrimento…")
        XCTAssertEqual(s.status(frames: 1), "Scorrimento…")
        XCTAssertEqual(s.status(frames: 7), "Scorrimento · 7 fotogrammi")
    }

    @MainActor
    func testScrollCaptureTimingMatchesWindows() {
        XCTAssertEqual(ScreenCaptureService.maxScrollFrames, 90)
        XCTAssertEqual(ScreenCaptureService.scrollInterval, .milliseconds(150))
    }
}
