import XCTest
import AppKit
@testable import InquadraLibrary
import InquadraCore

private func makeImage(_ w: Int, _ h: Int, alpha: Bool = true) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.9, alpha: alpha ? 0.5 : 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()!
}

@MainActor
final class LibraryStoreTests: XCTestCase {
    var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("InquadraTests-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func testAddPersistsAndReloads() throws {
        let store = LibraryStore(folder: folder)
        var notified = 0
        let obs = NotificationCenter.default.addObserver(forName: .inquadraLibraryChanged, object: nil, queue: nil) { _ in notified += 1 }
        defer { NotificationCenter.default.removeObserver(obs) }
        let item = try store.add(image: makeImage(40, 30), mode: .area)
        XCTAssertEqual(notified, 1)
        XCTAssertTrue(item.title.hasPrefix("Cattura "))
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(item.originalFile).path))
        let json = try String(contentsOf: folder.appendingPathComponent("index.json"))
        XCTAssertTrue(json.contains(item.id.uuidString))
        let again = LibraryStore(folder: folder)
        XCTAssertEqual(again.items.map(\.id), [item.id])
        XCTAssertEqual(again.originalImage(for: item)?.width, 40)
        XCTAssertNotNil(again.thumbnail(for: item))
    }

    func testNewestFirst() throws {
        let store = LibraryStore(folder: folder)
        let a = try store.add(image: makeImage(4, 4), mode: .area)
        let b = try store.add(image: makeImage(4, 4), mode: .window)
        XCTAssertEqual(store.items.map(\.id), [b.id, a.id])
    }

    func testSaveEdit() throws {
        let store = LibraryStore(folder: folder)
        let item = try store.add(image: makeImage(40, 30), mode: .fullScreen)
        try store.saveEdit(id: item.id, rendered: makeImage(50, 20), annotationsData: Data("{}".utf8))
        let updated = store.items[0]
        XCTAssertNotNil(updated.editedFile)
        XCTAssertEqual(store.displayImage(for: updated)?.width, 50)
        XCTAssertEqual(store.originalImage(for: updated)?.width, 40)
        XCTAssertEqual(store.annotationsData(for: updated), Data("{}".utf8))
        XCTAssertEqual(LibraryStore(folder: folder).items[0].editedFile, updated.editedFile)
    }

    func testUpdateAndSearch() throws {
        let store = LibraryStore(folder: folder)
        var item = try store.add(image: makeImage(4, 4), mode: .area)
        var other = try store.add(image: makeImage(4, 4), mode: .area)
        item.title = "Perché è così"; item.tags = ["Fattura", "lavoro"]
        try store.update(item)
        other.title = "Altro"; try store.update(other)
        XCTAssertEqual(store.search("fattura").map(\.id), [item.id])
        XCTAssertEqual(store.search("PERCHE").map(\.id), [item.id])
        XCTAssertEqual(store.search("cosi").map(\.id), [item.id])
        XCTAssertEqual(store.search("").count, 2)
        XCTAssertTrue(store.search("zzz").isEmpty)
    }

    func testDelete() throws {
        let store = LibraryStore(folder: folder)
        let item = try store.add(image: makeImage(4, 4), mode: .area)
        try store.saveEdit(id: item.id, rendered: makeImage(5, 5), annotationsData: Data("[]".utf8))
        let edited = store.items[0]
        try store.delete(id: item.id)
        XCTAssertTrue(store.items.isEmpty)
        for f in [edited.originalFile, edited.editedFile!, edited.annotationsFile!] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent(f).path))
        }
        XCTAssertTrue(LibraryStore(folder: folder).items.isEmpty)
    }

    func testCorruptIndex() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: folder.appendingPathComponent("index.json"))
        let store = LibraryStore(folder: folder)
        XCTAssertTrue(store.items.isEmpty)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertTrue(names.contains { $0.hasPrefix("index.corrupt-") })
        _ = try store.add(image: makeImage(4, 4), mode: .area)
        XCTAssertEqual(LibraryStore(folder: folder).items.count, 1)
    }

    func testDefaultFolder() {
        XCTAssertTrue(LibraryStore.defaultFolder().path.hasSuffix("Pictures/Inquadra"))
    }
}

final class ImageExporterTests: XCTestCase {
    let exporter = ImageExporter()

    func testFormats() throws {
        let img = makeImage(30, 20)
        let png = try exporter.data(for: img, format: .png, jpegQuality: 0.8)
        XCTAssertEqual(Array(png.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let jpg = try exporter.data(for: img, format: .jpeg, jpegQuality: 0.8)
        XCTAssertEqual(Array(jpg.prefix(2)), [0xFF, 0xD8])
        let pdf = try exporter.data(for: img, format: .pdf, jpegQuality: 0.8)
        XCTAssertEqual(String(decoding: pdf.prefix(4), as: UTF8.self), "%PDF")
    }

    func testWrite() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("InquadraExp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for f in ExportFormat.allCases {
            let u = dir.appendingPathComponent("x.\(f.fileExtension)")
            try exporter.write(makeImage(10, 10), format: f, to: u)
            XCTAssertGreaterThan(try Data(contentsOf: u).count, 10)
        }
    }

    func testTemporaryFile() throws {
        let u = try exporter.temporaryFile(for: makeImage(10, 10), name: "prova")
        defer { try? FileManager.default.removeItem(at: u.deletingLastPathComponent()) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: u.path))
        XCTAssertEqual(u.pathExtension, "png")
    }
}
