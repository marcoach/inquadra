import AppKit

/// "Informazioni su Inquadra": app name, version, author and clickable project link.
@MainActor
final class AboutWindow: NSObject {
    static let author = "Marco Actis"
    static let projectURL = URL(string: "https://github.com/marcoach/inquadra")!

    private var window: NSWindow?

    func show() {
        let w = window ?? makeWindow()
        window = w
        NSApp.activate(ignoringOtherApps: true)
        w.center()
        w.makeKeyAndOrderFront(nil)
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        if let build = info?["CFBundleVersion"] as? String, build != short { return "\(short) (\(build))" }
        return short
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 320),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Informazioni su Inquadra"
        w.isReleasedWhenClosed = false

        let icon = NSImageView(image: NSApp.applicationIconImage ?? NSImage())
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 96).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 96).isActive = true

        let name = NSTextField(labelWithString: "Inquadra")
        name.font = .systemFont(ofSize: 22, weight: .semibold)
        let version = NSTextField(labelWithString: "Versione " + Self.version)
        version.textColor = .secondaryLabelColor
        let desc = NSTextField(wrappingLabelWithString: "Cattura schermo per macOS — OCR e cattura on-device, senza account né rete.")
        desc.alignment = .center
        desc.preferredMaxLayoutWidth = 320
        let by = NSTextField(labelWithString: "di " + Self.author)

        let link = NSButton(title: Self.projectURL.absoluteString, target: self, action: #selector(openLink))
        link.isBordered = false
        link.attributedTitle = NSAttributedString(string: Self.projectURL.absoluteString, attributes: [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .font: NSFont.systemFont(ofSize: NSFont.systemFontSize),
        ])
        link.toolTip = "Apri nel browser"

        let ok = NSButton(title: "OK", target: w, action: #selector(NSWindow.performClose(_:)))
        ok.bezelStyle = .rounded
        ok.keyEquivalent = "\r"

        let year = Calendar.current.component(.year, from: Date())
        let copyright = NSTextField(labelWithString: "© \(year) \(Self.author)")
        copyright.font = .systemFont(ofSize: 11)
        copyright.textColor = .secondaryLabelColor

        let stack = NSStackView(views: [icon, name, version, desc, by, link, ok, copyright])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 6
        stack.setCustomSpacing(12, after: icon)
        stack.setCustomSpacing(12, after: version)
        stack.setCustomSpacing(12, after: desc)
        stack.setCustomSpacing(16, after: link)
        stack.setCustomSpacing(14, after: ok)
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 20, right: 24)
        stack.translatesAutoresizingMaskIntoConstraints = false

        let content = NSView()
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            stack.topAnchor.constraint(equalTo: content.topAnchor),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            content.widthAnchor.constraint(equalToConstant: 380),
        ])
        w.contentView = content
        return w
    }

    @objc private func openLink() { NSWorkspace.shared.open(Self.projectURL) }
}
