import XCTest
import AppKit
@testable import InquadraLibrary
import InquadraCore

@MainActor
final class LibraryWindowSmokeTests: XCTestCase {
    func testLibraryWindowShows() throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("inq-smoke-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LibraryStore(folder: dir)
        let ctx = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        try store.add(image: ctx.makeImage()!, mode: .area)
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let controller = LibraryWindowController(store: store, exporter: ImageExporter()) { _ in }
        controller.show()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let opened = NSApp.windows.filter { !before.contains(ObjectIdentifier($0)) && $0.isVisible }
        XCTAssertFalse(opened.isEmpty, "library window not shown")
        opened.forEach { $0.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
}
