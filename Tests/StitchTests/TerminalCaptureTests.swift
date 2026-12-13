import XCTest
import CoreGraphics
import CoreText
import Foundation
@testable import InquadraStitch

/// Regressions from real macOS captures of a terminal (VS Code, dark theme, monospace text), with and
/// without a fixed area above it: frames were appended whole or with a wrong shift, repeating content.
final class TerminalCaptureTests: XCTestCase {

    static let lineH = 34

    /// Checklist-like text: many lines with the same prefix ("- [ ] "), i.e. sparse, line-periodic content.
    static func checklist() -> [String] {
        let items = ["Il pannello parte già in modalità scorrimento, con STOP attivo.", "Invio fa STOP.",
                     "Se lo lasci andare si ferma da solo a 90 fotogrammi.", "Una pagina web con dentro la barra del browser",
                     "Una finestra del Finder con la sidebar.", "Una pagina quasi bianca o con poco testo.",
                     "Una pagina con elementi ripetuti (liste, tabelle).", "Muovi il mouse su un elemento con hover",
                     "Registra una combinazione su un'azione", "Assegna la stessa combinazione a due azioni",
                     "Salva: la nuova combinazione funziona subito", "Annulla non applica le modifiche."]
        var out: [String] = []
        for k in 0..<30 {
            out.append("\(k + 1). Sezione numero \(k + 1)"); out.append("")
            for j in 0..<(3 + k % 4) { out.append("- [ ] " + items[(k * 5 + j) % items.count]) }
            out.append("")
        }
        return out
    }

    /// Light-gray monospace text on a dark background, like a terminal.
    static func renderTerminal(width: Int, lines: [String]) -> CGImage {
        let h = lines.count * lineH + 40
        let ctx = CGContext(data: nil, width: width, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.12, green: 0.12, blue: 0.12, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: h))
        let font = CTFontCreateWithName("Menlo" as CFString, 24, nil)
        let color = CGColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1)
        for (i, l) in lines.enumerated() {
            let attr = NSAttributedString(string: l, attributes: [kCTFontAttributeName as NSAttributedString.Key: font,
                                                                 kCTForegroundColorAttributeName as NSAttributedString.Key: color])
            ctx.textPosition = CGPoint(x: 20, y: CGFloat(h - 20 - (i + 1) * lineH + 8))
            CTLineDraw(CTLineCreateWithAttributedString(attr), ctx)
        }
        return ctx.makeImage()!
    }

    /// One frame: an optional fixed area on top (red boxes, like a diagram), the terminal below showing the
    /// content from row `y`. `disturbedRows` (frame rows) get a slight brightness change, like the small
    /// rendering differences of text between two real captures.
    static func frame(_ content: CGImage, y: Int, width: Int, height: Int, top: Int, disturbedRows: [Int] = []) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.15, green: 0.15, blue: 0.17, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if top > 0 {
            ctx.setFillColor(CGColor(red: 0.94, green: 0.27, blue: 0.27, alpha: 1))
            ctx.fill(CGRect(x: width / 6, y: height - top + 60, width: width / 4, height: top - 120))
            ctx.fill(CGRect(x: width / 2, y: height - top + 90, width: width / 5, height: top - 160))
        }
        let ch = height - top
        ctx.draw(content.cropping(to: CGRect(x: 0, y: y, width: width, height: ch))!, in: CGRect(x: 0, y: 0, width: width, height: ch))
        guard !disturbedRows.isEmpty, let data = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return ctx.makeImage()! }
        for r in disturbedRows where r >= 0 && r < height {
            // Memory row 0 is the top of the image.
            for x in 0..<width {
                let o = (r * width + x) * 4
                for c in 0..<3 { data[o + c] = UInt8(min(255, Int(data[o + c]) + 14)) }
            }
        }
        return ctx.makeImage()!
    }

    func stitch(content: CGImage, steps: [Int], width: Int, height: Int, top: Int,
                disturb: (Int) -> [Int] = { _ in [] }, file: StaticString = #filePath, line: UInt = #line) throws {
        var frames: [CGImage] = []
        var y = 0
        for (i, s) in ([0] + steps).enumerated() {
            y += s
            frames.append(Self.frame(content, y: y, width: width, height: height, top: top, disturbedRows: disturb(i)))
        }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        XCTAssertEqual(out.height, height + y, "steps \(steps.first ?? 0), frame \(height), top \(top)", file: file, line: line)
    }

    /// Real case: a few rows in the middle of the overlap differ slightly between captures. They used to be
    /// taken for a footer overlay, which cut most of the overlap and rejected the right shift (frame appended
    /// whole: the fixed area and the text repeated).
    func testScatteredDisturbedRowsInOverlapAreNotAFooter() throws {
        let content = Self.renderTerminal(width: 860, lines: Self.checklist())
        // Disturbed rows sit in the last fifth of the frame, inside the overlap, away from the bottom edge.
        try stitch(content: content, steps: Array(repeating: 112, count: 12), width: 860, height: 1276, top: 557,
                   disturb: { i in i == 0 ? [] : [1010 + (i % 3) * 7, 1011 + (i % 3) * 7, 1012 + (i % 3) * 7, 1013 + (i % 3) * 7] })
        try stitch(content: content, steps: Array(repeating: 102, count: 12), width: 614, height: 1100, top: 0,
                   disturb: { i in i == 0 ? [] : [880, 881, 882, 883] })
    }

    /// Sparse, line-periodic text with modest overlaps: shifts off by whole lines or by a few rows (hidden in the
    /// header/footer bands) must not beat the real one.
    func testLinePeriodicChecklist() throws {
        let content = Self.renderTerminal(width: 614, lines: Self.checklist())
        for fh in [300, 360, 500, 700] {
            for st in [34, 68, 102, 170] {
                try stitch(content: content, steps: Array(repeating: st, count: 20), width: 614, height: fh, top: 0)
            }
        }
        try stitch(content: content, steps: Array(repeating: 238, count: 20), width: 614, height: 360, top: 0)
        try stitch(content: content, steps: Array(repeating: 68, count: 25), width: 900, height: 1100, top: 380)
    }

    /// Frames of unrelated content must stay unmatched (appended whole), not "match" at a 1-2 px shift.
    func testUnrelatedFramesDoNotMatchAtTinyShift() throws {
        let content = Self.renderTerminal(width: 866, lines: Self.checklist())
        let st = OverlapStitcher()
        let a = st.analyze(Self.frame(content, y: 0, width: 866, height: 996, top: 557))!
        let b = st.analyze(Self.frame(content, y: 900, width: 866, height: 996, top: 557))!
        if case .shifted(let dy, _) = st.relate(a, b, canTrimFooter: true) {
            XCTAssertGreaterThan(dy, 2, "unrelated frames matched at a tiny shift")
        }
    }
    /// Real case: the scrolling area is on top (a preview) and a docked terminal panel almost half the frame
    /// tall stays still below it, with a blinking cursor. The static panel must not be matched, repeated, or
    /// stitched in between: it appears once, at the end.
    func testScrollingTopWithLargeStaticBottomPanel() throws {
        let W = 900, FH = 1300, tabs = 60, panelTop = 720
        let content = Self.renderTerminal(width: W, lines: Self.checklist())   // the scrolling preview
        let panelText = Self.renderTerminal(width: W, lines: Array(TerminalCaptureTests.checklist().suffix(40)))
        let steps = [0, 68, 0, 102, 136, 34, 170, 68, 0, 102, 204, 68]
        var frames: [CGImage] = []
        var y = 0
        for (i, s) in steps.enumerated() {
            y += s
            let ctx = CGContext(data: nil, width: W, height: FH, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            // CoreGraphics y grows upward: top of the frame is at FH.
            ctx.setFillColor(CGColor(red: 0.2, green: 0.2, blue: 0.22, alpha: 1))
            ctx.fill(CGRect(x: 0, y: FH - tabs, width: W, height: tabs))                          // tab bar
            let scrollH = panelTop - tabs
            ctx.draw(content.cropping(to: CGRect(x: 0, y: y, width: W, height: scrollH))!,
                     in: CGRect(x: 0, y: FH - panelTop, width: W, height: scrollH))                 // preview
            ctx.draw(panelText.cropping(to: CGRect(x: 0, y: 0, width: W, height: FH - panelTop))!,
                     in: CGRect(x: 0, y: 0, width: W, height: FH - panelTop))                       // terminal
            if i % 2 == 1 {                                                                        // cursor
                ctx.setFillColor(CGColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1))
                ctx.fill(CGRect(x: 40, y: 30, width: 14, height: 30))
            }
            frames.append(ctx.makeImage()!)
        }
        let out = try XCTUnwrap(OverlapStitcher().stitch(frames))
        XCTAssertEqual(out.height, FH + y, "the static panel must appear once")
    }
}
