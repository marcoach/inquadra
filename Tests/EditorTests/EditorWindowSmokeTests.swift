import XCTest
import AppKit
@testable import InquadraEditor
import InquadraCore

private struct NullExporter: ImageExporting {
    func data(for image: CGImage, format: ExportFormat, jpegQuality: Double) throws -> Data { Data() }
    func write(_ image: CGImage, format: ExportFormat, to url: URL) throws {}
    @MainActor func copyToPasteboard(_ image: CGImage) {}
    @MainActor func saveWithPanel(_ image: CGImage, suggestedName: String) -> URL? { nil }
    func temporaryFile(for image: CGImage, name: String) throws -> URL { URL(fileURLWithPath: NSTemporaryDirectory()) }
}

@MainActor
final class EditorWindowSmokeTests: XCTestCase {
    func testOpenEditorShowsWindow() throws {
        _ = NSApplication.shared
        let ctx = CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
        let image = ctx.makeImage()!
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        let presenter = EditorPresenter()
        presenter.openEditor(original: image, annotationsData: nil, title: "Prova", exporter: NullExporter()) { _, _ in }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let opened = NSApp.windows.filter { !before.contains(ObjectIdentifier($0)) && $0.isVisible }
        XCTAssertFalse(opened.isEmpty, "editor window not shown")
        opened.forEach { $0.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }
}
