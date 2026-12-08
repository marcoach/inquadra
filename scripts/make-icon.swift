// Generates the Inquadra app icon (1024×1024 PNG): a lined sheet of paper and a pair of scissors.
// Usage: swift scripts/make-icon.swift <out.png>
import AppKit
import CoreGraphics

let S: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon.png"
let cs = CGColorSpaceCreateDeviceRGB()
let ctx = CGContext(data: nil, width: Int(S), height: Int(S), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(red: r/255, green: g/255, blue: b/255, alpha: a) }

// --- Background squircle (Apple grid: 824 body, 100 margin)
let body = CGRect(x: 100, y: 100, width: 824, height: 824)
let bgPath = CGPath(roundedRect: body, cornerWidth: 185, cornerHeight: 185, transform: nil)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: rgb(0, 0, 0, 0.35))
ctx.addPath(bgPath); ctx.setFillColor(rgb(40, 90, 170)); ctx.fillPath()
ctx.restoreGState()
ctx.saveGState()
ctx.addPath(bgPath); ctx.clip()
let bgGrad = CGGradient(colorsSpace: cs, colors: [rgb(92, 170, 245), rgb(38, 96, 196)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
ctx.restoreGState()

// --- Lined paper, slightly rotated
ctx.saveGState()
ctx.translateBy(x: 470, y: 540)
ctx.rotate(by: 6 * .pi / 180)
let sheet = CGRect(x: -235, y: -300, width: 470, height: 600)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: rgb(0, 0, 0, 0.30))
ctx.addPath(CGPath(roundedRect: sheet, cornerWidth: 18, cornerHeight: 18, transform: nil))
ctx.setFillColor(rgb(252, 252, 248)); ctx.fillPath()
ctx.restoreGState()
ctx.addPath(CGPath(roundedRect: sheet, cornerWidth: 18, cornerHeight: 18, transform: nil)); ctx.clip()
// ruled lines
ctx.setStrokeColor(rgb(120, 170, 230)); ctx.setLineWidth(5)
var y = sheet.maxY - 110
while y > sheet.minY + 30 { ctx.move(to: CGPoint(x: sheet.minX, y: y)); ctx.addLine(to: CGPoint(x: sheet.maxX, y: y)); y -= 52 }
ctx.strokePath()
// red margin
ctx.setStrokeColor(rgb(225, 80, 80)); ctx.setLineWidth(5)
ctx.move(to: CGPoint(x: sheet.minX + 80, y: sheet.minY)); ctx.addLine(to: CGPoint(x: sheet.minX + 80, y: sheet.maxY)); ctx.strokePath()
// dashed cut line across the sheet
ctx.setStrokeColor(rgb(60, 60, 70)); ctx.setLineWidth(6); ctx.setLineDash(phase: 0, lengths: [22, 14])
ctx.move(to: CGPoint(x: sheet.minX, y: -40)); ctx.addLine(to: CGPoint(x: sheet.maxX, y: -40)); ctx.strokePath()
ctx.setLineDash(phase: 0, lengths: [])
ctx.restoreGState()

// --- Scissors (local frame: pivot at origin, blades toward +x)
func blade(_ ctx: CGContext) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: -40, y: -6))
    p.addLine(to: CGPoint(x: 340, y: -4))
    p.addQuadCurve(to: CGPoint(x: 300, y: 30), control: CGPoint(x: 345, y: 10))
    p.addQuadCurve(to: CGPoint(x: -40, y: 34), control: CGPoint(x: 120, y: 44))
    p.closeSubpath()
    return p
}
func half(_ ctx: CGContext, angle: CGFloat, flip: Bool) {
    ctx.saveGState()
    ctx.rotate(by: angle)
    if flip { ctx.scaleBy(x: 1, y: -1) }
    // shank to handle
    let shank = CGMutablePath()
    shank.move(to: CGPoint(x: -40, y: -6)); shank.addLine(to: CGPoint(x: -150, y: -50))
    shank.addLine(to: CGPoint(x: -165, y: -20)); shank.addLine(to: CGPoint(x: -40, y: 34)); shank.closeSubpath()
    ctx.addPath(shank); ctx.setFillColor(rgb(225, 90, 40)); ctx.fillPath()
    // handle ring (even-odd)
    let ring = CGMutablePath()
    let c = CGPoint(x: -225, y: -75)
    ring.addEllipse(in: CGRect(x: c.x - 92, y: c.y - 70, width: 184, height: 140))
    ring.addEllipse(in: CGRect(x: c.x - 62, y: c.y - 42, width: 124, height: 84))
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: rgb(0, 0, 0, 0.35))
    ctx.addPath(ring); ctx.setFillColor(rgb(235, 95, 45)); ctx.fillPath(using: .evenOdd)
    ctx.restoreGState()
    ctx.addPath(ring); ctx.setStrokeColor(rgb(170, 55, 25)); ctx.setLineWidth(4); ctx.strokePath()
    // metal blade with gradient
    let b = blade(ctx)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 12, color: rgb(0, 0, 0, 0.35))
    ctx.addPath(b); ctx.setFillColor(rgb(200, 205, 215)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(b); ctx.clip()
    let g = CGGradient(colorsSpace: cs, colors: [rgb(245, 247, 250), rgb(160, 168, 182)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 40), end: CGPoint(x: 0, y: -8), options: [])
    ctx.restoreGState()
    ctx.addPath(b); ctx.setStrokeColor(rgb(90, 98, 112)); ctx.setLineWidth(4); ctx.strokePath()
    ctx.restoreGState()
}
ctx.saveGState()
ctx.translateBy(x: 600, y: 430)
ctx.scaleBy(x: 0.8, y: 0.8)
ctx.rotate(by: 140 * .pi / 180)   // blades point up-left, over the paper
let open: CGFloat = 13 * .pi / 180
half(ctx, angle: -open, flip: true)
half(ctx, angle: open, flip: false)
// pivot screw
ctx.setFillColor(rgb(110, 115, 128)); ctx.fillEllipse(in: CGRect(x: -20, y: -20, width: 40, height: 40))
ctx.setFillColor(rgb(225, 228, 235)); ctx.fillEllipse(in: CGRect(x: -11, y: -11, width: 22, height: 22))
ctx.restoreGState()

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")
