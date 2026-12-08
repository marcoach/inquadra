import AppKit
import InquadraCore

@MainActor
public final class EditorPresenter: EditorPresenting {
    private var controllers: [ObjectIdentifier: EditorWindowController] = [:]

    public init() {}

    public func openEditor(original: CGImage, annotationsData: Data?, title: String,
                           exporter: ImageExporting, onSave: @escaping (CGImage, Data) -> Void) {
        let c = EditorWindowController(original: original, annotationsData: annotationsData,
                                       title: title, exporter: exporter, onSave: onSave)
        let key = ObjectIdentifier(c)
        controllers[key] = c
        c.onClose = { [weak self] in self?.controllers[key] = nil }
        c.show()
    }
}
