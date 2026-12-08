import CoreGraphics
import Foundation
import InquadraCore

/// Stitches consecutive vertical-scroll snapshots by matching row signatures of the overlapping area.
///
/// Per frame: a downsampled grayscale row-signature table (`bins` column samples per row). For each (reference, next) pair:
/// sticky header/footer rows (identical at the same position) are excluded, a coarse scan over all
/// candidate scroll offsets uses a few informative sample rows, the best candidates are verified over the
/// whole overlap, and only the newly revealed rows are appended. Composition is done at full resolution.
public struct OverlapStitcher: ImageStitching {
    /// Maximum height of the output image; further content is dropped.
    public var maxOutputHeight: Int = 30_000
    /// Minimum overlap, as a fraction of the scrolling (non-sticky) area height.
    public var minOverlapFraction: Double = 0.12
    /// Max mean absolute signature difference (0...255) to accept a match.
    public var matchThreshold: Double = 3.0
    /// Max mean difference to consider two frames identical at the same position.
    public var identicalThreshold: Double = 1.0
    /// Max mean signature difference for a row to be considered "the same" (sticky detection).
    public var stickyRowTolerance: Double = 1.0

    public init() {}

    // MARK: - Types

    struct Analysis {
        let w: Int, h: Int, bins: Int
        let sig: [UInt8]    // h*bins
    }

    private struct Slice { var frame: Int; var y: Int; var n: Int }

    enum Relation {
        case identical
        case scrolledUp
        case shifted(dy: Int, ftr: Int)
        case unmatched
    }

    // MARK: - Public

    public func stitch(_ frames: [CGImage]) -> CGImage? {
        guard let first = frames.first else { return nil }
        if frames.count == 1 { return first }
        let w = first.width, h = first.height
        guard w > 0, h > 0, var prev = analyze(first) else { return first }

        var imgs: [CGImage] = [first]
        var slices: [Slice] = [Slice(frame: 0, y: 0, n: min(h, maxOutputHeight))]
        var total = slices[0].n
        var pending: Slice? = nil   // footer of the latest frame, appended at the end

        func append(_ s: Slice) {
            let n = min(s.n, maxOutputHeight - total)
            guard n > 0 else { return }
            slices.append(Slice(frame: s.frame, y: s.y, n: n))
            total += n
        }

        for f in frames.dropFirst() {
            if total >= maxOutputHeight { break }
            guard f.width == w, f.height == h, let cur = analyze(f) else { continue }
            let canTrim: Bool = {
                guard pending == nil, let last = slices.last else { return pending != nil }
                return last.y + last.n == h && last.frame == imgs.count - 1
            }()
            switch relate(prev, cur, canTrimFooter: pending != nil || canTrim) {
            case .identical, .scrolledUp:
                continue
            case .unmatched:
                if let p = pending { append(p); pending = nil }
                imgs.append(f)
                append(Slice(frame: imgs.count - 1, y: 0, n: h))
                prev = cur
            case .shifted(let dy, let ftr):
                imgs.append(f)
                let idx = imgs.count - 1
                if ftr > 0 {
                    if pending == nil, var last = slices.last {
                        last.n -= ftr
                        total -= ftr
                        slices[slices.count - 1] = last
                    }
                    pending = Slice(frame: idx, y: h - ftr, n: ftr)
                } else if let p = pending {
                    append(p); pending = nil
                }
                append(Slice(frame: idx, y: h - ftr - dy, n: dy))
                prev = cur
            }
        }
        if let p = pending { append(p) }
        if slices.count == 1, slices[0].n == h { return first }
        return compose(slices, images: imgs, width: w, height: total)
    }

    // MARK: - Analysis

    func analyze(_ image: CGImage) -> Analysis? {
        let w = image.width, h = image.height
        let bins = min(w, 128)
        // Let CoreGraphics box-filter each row horizontally down to `bins` gray samples (native speed).
        var sig = [UInt8](repeating: 0, count: h * bins)
        let ok = sig.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: bins, height: h, bitsPerComponent: 8,
                                      bytesPerRow: bins, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: bins, height: h))
            return true
        }
        guard ok else { return nil }
        return Analysis(w: w, h: h, bins: bins, sig: sig)
    }

    // MARK: - Matching

    private func grayRowsEqual(_ a: Analysis, _ b: Analysis, _ row: Int) -> Bool {
        let bins = a.bins
        var sum = 0
        a.sig.withUnsafeBufferPointer { pa in
            b.sig.withUnsafeBufferPointer { pb in
                for k in 0..<bins { sum += abs(Int(pa[row * bins + k]) - Int(pb[row * bins + k])) }
            }
        }
        return Double(sum) / Double(bins) <= stickyRowTolerance
    }

    /// Columns (signature bins) used for matching: the rightmost ~4% is skipped, because overlay
    /// scroll bars live there and change while scrolling.
    private func usableBins(_ a: Analysis) -> Int { max(1, a.bins - max(1, a.bins * 4 / 100)) }

    /// Mean abs difference between src row `rs` and dst row `rd` over the usable bins (stepping by `step`).
    private func rowDiff(_ ps: UnsafeBufferPointer<UInt8>, _ pd: UnsafeBufferPointer<UInt8>,
                         _ rs: Int, _ rd: Int, bins: Int, used: Int, step: Int = 1) -> Double {
        var sum = 0, n = 0, j = 0
        let so = rs * bins, d0 = rd * bins
        while j < used { sum += abs(Int(ps[so + j]) - Int(pd[d0 + j])); n += 1; j += step }
        return Double(sum) / Double(max(n, 1))
    }

    /// Robust score: mean of the best `keep` fraction of the given per-row differences.
    private func trimmedMean(_ d: [Double], keep: Double = 0.75) -> Double {
        guard !d.isEmpty else { return .infinity }
        let sorted = d.sorted()
        let n = max(1, Int(Double(sorted.count) * keep))
        return sorted.prefix(n).reduce(0, +) / Double(n)
    }

    /// Per-row differences between src rows (r+dy) and dst rows r, for r in 0..<(h-dy).
    func rowDiffs(src: Analysis, dst: Analysis, dy: Int, rowStep: Int = 1, binStep: Int = 1) -> [Double] {
        let used = usableBins(dst), bins = dst.bins
        var out: [Double] = []
        src.sig.withUnsafeBufferPointer { ps in
            dst.sig.withUnsafeBufferPointer { pd in
                var r = 0
                while r < dst.h - dy {
                    out.append(rowDiff(ps, pd, r + dy, r, bins: bins, used: used, step: binStep))
                    r += rowStep
                }
            }
        }
        return out
    }

    /// Header/footer bands of the overlap that don't match at this shift (translucent header, overlay
    /// scroll bar...). A band ends at the last run of >= 3 mismatching rows inside the search window,
    /// so a few clean rows under an overlay bar don't stop the detection.
    static func bands(_ d: [Double], rowTol: Double, maxHeader: Int, maxFooter: Int) -> (Int, Int) {
        func isRun(_ i: Int) -> Bool { i + 2 < d.count && d[i] > rowTol && d[i + 1] > rowTol && d[i + 2] > rowTol }
        var hdr = 0
        let hLimit = min(maxHeader, d.count / 2)
        var i = 0
        while i < hLimit { if isRun(i) { hdr = min(i + 3, d.count); i += 1; while hdr < d.count, d[hdr] > rowTol { hdr += 1 } } else { i += 1 } }
        var ftr = 0
        let fStart = max(hdr, d.count - min(maxFooter, d.count / 2))
        var j = fStart
        while j < d.count - 2 { if isRun(j) { ftr = d.count - j; break }; j += 1 }
        // Safety margin for anti-aliased overlay edges that fall under the tolerance.
        let pad = 4
        if hdr > 0 { hdr = min(hdr + pad, d.count) }
        if ftr > 0 { ftr = min(ftr + pad, d.count - hdr) }
        return (hdr, ftr)
    }

    func relate(_ a: Analysis, _ b: Analysis, canTrimFooter: Bool) -> Relation {
        let h = a.h
        // No movement: same position matches (robustly) -> nothing new.
        if trimmedMean(rowDiffs(src: a, dst: b, dy: 0, rowStep: 2, binStep: 2), keep: 0.9) <= identicalThreshold {
            return .identical
        }
        let minOv = max(16, Int(Double(h) * minOverlapFraction))
        if let m = bestShift(src: a, dst: b, minOv: minOv) {
            return .shifted(dy: m.dy, ftr: canTrimFooter ? m.ftr : 0)
        }
        if bestShift(src: b, dst: a, minOv: minOv) != nil { return .scrolledUp }
        return .unmatched
    }

    /// Finds dy>=1 such that src row (r+dy) == dst row r over the overlap, tolerating a translucent or
    /// sticky header, an overlay footer (e.g. scroll bar) and a few disturbed rows.
    /// Returns the shift and the height of the bottom band that doesn't match (footer overlay).
    func bestShift(src: Analysis, dst: Analysis, minOv: Int) -> (dy: Int, ftr: Int, score: Double)? {
        let h = dst.h
        let maxDy = h - minOv
        guard maxDy >= 1 else { return nil }
        // Coarse scan over every candidate offset: sampled rows/bins, median-like score (robust to
        // header/footer bands covering up to half of the overlap). Exact scoring happens below.
        let bins = dst.bins, used = usableBins(dst)
        let rowStep = max(2, h / 160), binStep = max(2, used / 32)
        var coarse: [(Int, Double)] = []
        coarse.reserveCapacity(maxDy)
        var buf = [Double](); buf.reserveCapacity(h / rowStep + 1)
        src.sig.withUnsafeBufferPointer { ps in
            dst.sig.withUnsafeBufferPointer { pd in
                for dy in 1...maxDy {
                    buf.removeAll(keepingCapacity: true)
                    var r = 0
                    while r < h - dy {
                        buf.append(rowDiff(ps, pd, r + dy, r, bins: bins, used: used, step: binStep))
                        r += rowStep
                    }
                    coarse.append((dy, trimmedMean(buf, keep: 0.5)))
                }
            }
        }
        coarse.sort { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }
        let rowTol = 4.0
        var best: (dy: Int, ftr: Int, score: Double)? = nil
        for (dy, _) in coarse.prefix(12) {
            let d = rowDiffs(src: src, dst: dst, dy: dy)
            let (hdr, ftr) = Self.bands(d, rowTol: rowTol, maxHeader: h / 3, maxFooter: h / 5)
            let core = Array(d[hdr..<(d.count - ftr)])
            guard core.count >= minOv / 2 else { continue }
            let score = trimmedMean(core, keep: 0.9)
            if score <= matchThreshold, best == nil || score < best!.score - 0.05 { best = (dy, ftr, score) }
        }
        return best
    }

    // MARK: - Composition

    private func compose(_ slices: [Slice], images: [CGImage], width: Int, height: Int) -> CGImage? {
        guard height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .none
        var offset = 0
        for s in slices where s.n > 0 {
            if let piece = images[s.frame].cropping(to: CGRect(x: 0, y: s.y, width: width, height: s.n)) {
                ctx.draw(piece, in: CGRect(x: 0, y: height - offset - s.n, width: width, height: s.n))
            }
            offset += s.n
        }
        return ctx.makeImage()
    }
}
