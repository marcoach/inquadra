import XCTest
@testable import InquadraCore

final class HotkeySettingsTests: XCTestCase {
    private var suiteName = ""
    private var defaults: UserDefaults!

    override func setUp() {
        suiteName = "InquadraCoreTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
    }

    func testDefaultsCoverAllActionsWithoutDuplicates() {
        let s = HotkeySettings()
        XCTAssertEqual(Set(s.combos.keys), Set(HotkeyAction.allCases))
        XCTAssertTrue(s.duplicates().isEmpty)
        for a in HotkeyAction.allCases { XCTAssertTrue(s[a].isValidGlobalHotkey, "\(a)") }
    }

    func testActionOrderMatchesWindows() {
        XCTAssertEqual(HotkeyAction.allCases.map(\.rawValue),
                       ["area", "window", "fullscreen", "scrolling", "ocr", "library"])
        XCTAssertEqual(HotkeyAction.scrolling.captureMode, .scrolling)
        XCTAssertNil(HotkeyAction.ocr.captureMode)
    }

    func testDisplayString() {
        XCTAssertEqual(HotkeySettings.defaults[.scrolling]!.displayString, "⌃⇧4")
        XCTAssertEqual(HotkeySettings.defaults[.area]!.displayString, "⇧⌘S")
        let all = HotkeyCombo(keyCode: 0, modifiers: HotkeyCombo.allModifiers, key: "A")
        XCTAssertEqual(all.displayString, "⌃⌥⇧⌘A")
    }

    func testValidity() {
        XCTAssertFalse(HotkeyCombo(keyCode: 0, modifiers: 0, key: "A").isValidGlobalHotkey)
        XCTAssertFalse(HotkeyCombo(keyCode: 0, modifiers: HotkeyCombo.shift, key: "A").isValidGlobalHotkey)
        XCTAssertTrue(HotkeyCombo(keyCode: 0, modifiers: HotkeyCombo.option, key: "A").isValidGlobalHotkey)
        XCTAssertTrue(HotkeyCombo(keyCode: 0x60, modifiers: 0, key: "F5").isValidGlobalHotkey)
        XCTAssertFalse(HotkeyCombo(keyCode: 0, modifiers: HotkeyCombo.command, key: "").isValidGlobalHotkey)
    }

    func testDuplicateDetection() {
        var s = HotkeySettings()
        s[.library] = s[.ocr]
        let d = s.duplicates()
        XCTAssertEqual(d.count, 1)
        XCTAssertEqual(d.first?.0, .ocr)
        XCTAssertEqual(d.first?.1, .library)
        XCTAssertEqual(s.action(using: s[.ocr], except: .ocr), .library)
        XCTAssertNil(HotkeySettings().action(using: HotkeySettings.defaults[.ocr]!, except: .ocr))
    }

    func testEqualityIgnoresLabel() {
        let a = HotkeyCombo(keyCode: 0x15, modifiers: HotkeyCombo.control, key: "4")
        let b = HotkeyCombo(keyCode: 0x15, modifiers: HotkeyCombo.control, key: "'")
        XCTAssertEqual(a, b)
    }

    func testRoundTripThroughUserDefaults() {
        var s = HotkeySettings()
        s[.area] = HotkeyCombo(keyCode: 0x00, modifiers: HotkeyCombo.control | HotkeyCombo.option, key: "A")
        s.save(to: defaults)
        let loaded = HotkeySettings.load(from: defaults)
        XCTAssertEqual(loaded, s)
        XCTAssertEqual(loaded[.area].displayString, "⌃⌥A")
    }

    func testLoadFallsBackToDefaults() {
        XCTAssertEqual(HotkeySettings.load(from: defaults), HotkeySettings())
        defaults.set(Data("garbage".utf8), forKey: HotkeySettings.defaultsKey)
        XCTAssertEqual(HotkeySettings.load(from: defaults), HotkeySettings())
    }

    func testPartialAndInvalidEntriesAreFilled() {
        let json = """
        {"ocr":{"keyCode":31,"modifiers":4096,"key":"O"},
         "library":{"keyCode":0,"modifiers":0,"key":"A"},
         "unknown":{"keyCode":1,"modifiers":256,"key":"S"}}
        """
        let s = HotkeySettings.decode(Data(json.utf8))
        XCTAssertEqual(s[.ocr].displayString, "⌃O")
        XCTAssertEqual(s[.library], HotkeySettings.defaults[.library])
        XCTAssertEqual(s[.area], HotkeySettings.defaults[.area])
    }

    func testResetToDefaults() {
        var s = HotkeySettings()
        s[.window] = HotkeyCombo(keyCode: 0x0D, modifiers: HotkeyCombo.command, key: "W")
        XCTAssertNotEqual(s, HotkeySettings())
        s = HotkeySettings(combos: HotkeySettings.defaults)
        XCTAssertEqual(s, HotkeySettings())
    }

    func testMenuKeyEquivalent() {
        XCTAssertEqual(HotkeySettings.defaults[.library]!.menuKeyEquivalent, "l")
        XCTAssertEqual(HotkeyCombo(keyCode: 0x60, modifiers: 0, key: "F5").menuKeyEquivalent, "")
    }
}
