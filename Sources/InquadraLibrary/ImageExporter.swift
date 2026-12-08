import AppKit
import UniformTypeIdentifiers
import InquadraCore

public struct ImageExporter: ImageExporting {
    public init() {}

    public func data(for image: CGImage, format: ExportFormat, jpegQuality: Double) throws -> Data {
        switch format {
        case .png: return try ImageIOHelpers.pngData(image)
        case .jpeg: return try ImageIOHelpers.encode(ImageIOHelpers.flattened(image), type: .jpeg, quality: jpegQuality)
        case .pdf: return try ImageIOHelpers.pdfData(image)
        }
    }

    public func write(_ image: CGImage, format: ExportFormat, to url: URL) throws {
        let d = try data(for: image, format: format, jpegQuality: 0.9)
        try d.write(to: url, options: .atomic)
    }

    @MainActor public func copyToPasteboard(_ image: CGImage) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let ns = NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        pb.writeObjects([ns])
        if let png = try? ImageIOHelpers.pngData(image) {
            pb.setData(png, forType: .png)
        }
    }

    @MainActor public func saveWithPanel(_ image: CGImage, suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let base = (suggestedName as NSString).deletingPathExtension
        let chooser = FormatChooser(panel: panel, baseName: base.isEmpty ? suggestedName : base)
        panel.accessoryView = chooser.view
        chooser.apply()
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        let fmt = chooser.selected
        let target = url.pathExtension.lowercased() == fmt.fileExtension ? url : url.appendingPathExtension(fmt.fileExtension)
        do {
            try write(image, format: fmt, to: target)
            return target
        } catch {
            let a = NSAlert(error: error)
            a.runModal()
            return nil
        }
    }

    public func temporaryFile(for image: CGImage, name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("Inquadra-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var fileName = name.isEmpty ? "Cattura" : name.replacingOccurrences(of: "/", with: "-")
        if (fileName as NSString).pathExtension.lowercased() != "png" { fileName += ".png" }
        let url = dir.appendingPathComponent(fileName)
        try ImageIOHelpers.pngData(image).write(to: url, options: .atomic)
        return url
    }
}

@MainActor
private final class FormatChooser: NSObject {
    let panel: NSSavePanel
    let baseName: String
    let popup = NSPopUpButton(frame: .zero, pullsDown: false)
    let view: NSView

    var selected: ExportFormat { ExportFormat.allCases[max(0, popup.indexOfSelectedItem)] }

    init(panel: NSSavePanel, baseName: String) {
        self.panel = panel
        self.baseName = baseName
        popup.addItems(withTitles: ["PNG", "JPEG", "PDF"])
        let label = NSTextField(labelWithString: "Formato:")
        let stack = NSStackView(views: [label, popup])
        stack.orientation = .horizontal
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        stack.frame = NSRect(x: 0, y: 0, width: 220, height: 40)
        view = stack
        super.init()
        popup.target = self
        popup.action = #selector(changed)
    }

    @objc func changed() { apply() }

    func apply() {
        let f = selected
        let type: UTType = f == .png ? .png : (f == .jpeg ? .jpeg : .pdf)
        panel.allowedContentTypes = [type]
        panel.nameFieldStringValue = baseName + "." + f.fileExtension
    }
}
