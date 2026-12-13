import Accelerate
import CoreGraphics
import Foundation
import InquadraCore

/// Stitches consecutive vertical-scroll snapshots by matching row signatures of the overlapping area.
///
/// Per frame: a downsampled grayscale row-signature table (`bins` column samples per row). For each
/// (reference, next) pair: the scrolling columns and rows (the moving "content box") are found, static
/// views and localized changes (hover highlights) are dropped, the scroll is estimated by phase
/// correlation and by a coarse scan over every offset, candidates are verified over the whole overlap
/// (tolerating translucent headers and overlay footers), and only the newly revealed rows are appended.
/// Composition is done at full resolution. Logic kept in step with the Windows `OverlapStitcher.cs`.
public struct OverlapStitcher: ImageStitching {
    /// Maximum height of the output image; further content is dropped.
    public var maxOutputHeight: Int = 30_000
    /// Minimum overlap, as a fraction of the frame height.
    public var minOverlapFraction: Double = 0.15
    /// Max mean absolute signature difference (0...255) to accept a match outright.
    public var matchThreshold: Double = 6.0
    /// Max mean difference to consider two frames identical at the same position.
    public var identicalThreshold: Double = 1.0
    /// A shift is also accepted when its score is this fraction (or less) of the typical mismatch score:
    /// on real, noisy screenshots the right alignment stands out far below every wrong one even when it
    /// does not score near zero.
    public var relativeMatchRatio: Double = 0.5
    /// Minimum phase-correlation response (0...1) for an FFT-detected shift to be trusted.
    public var phaseConfidence: Double = 0.30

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
        // Row of the latest kept frame up to which its content is in the output. The rows below it (its
        // footer: overlay bar or docked static panel) are appended once, at the end or before an unmatched
        // frame.
        var lastEnd = h

        func append(_ s: Slice) {
            let n = min(s.n, maxOutputHeight - total)
            guard n > 0 else { return }
            slices.append(Slice(frame: s.frame, y: s.y, n: n))
            total += n
        }
        func trim(_ k: Int) {
            var k = k
            while k > 0, var last = slices.last, slices.count > 1 || last.n > k {
                let cut = min(k, last.n)
                last.n -= cut; total -= cut; k -= cut
                if last.n == 0 { slices.removeLast() } else { slices[slices.count - 1] = last }
            }
        }
        func appendFooter() {
            if lastEnd < h { append(Slice(frame: imgs.count - 1, y: lastEnd, n: h - lastEnd)) }
        }

        for f in frames.dropFirst() {
            if total >= maxOutputHeight { break }
            guard f.width == w, f.height == h, let cur = analyze(f) else { continue }
            switch relate(prev, cur, canTrimFooter: true) {
            case .identical, .scrolledUp:
                continue
            case .unmatched:
                appendFooter()
                imgs.append(f)
                append(Slice(frame: imgs.count - 1, y: 0, n: h))
                lastEnd = h
                prev = cur
            case .shifted(let dy, let ftr):
                // The match verified the previous frame down to row h-ftr: its output must end exactly there
                // (trim what was appended beyond, or add what is missing), then the new frame contributes the
                // rows revealed above its own footer. Footers may differ in height from frame to frame.
                let validEnd = h - ftr
                if lastEnd > validEnd { trim(lastEnd - validEnd) }
                else if lastEnd < validEnd { append(Slice(frame: imgs.count - 1, y: lastEnd, n: validEnd - lastEnd)) }
                imgs.append(f)
                append(Slice(frame: imgs.count - 1, y: validEnd - dy, n: dy))
                lastEnd = validEnd
                prev = cur
            }
        }
        appendFooter()
        if slices.count == 1, slices[0].n == h { return first }
        return compose(slices, images: imgs, width: w, height: total)
    }

    // MARK: - Analysis

    func analyze(_ image: CGImage) -> Analysis? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        // Fewer, wider bins average more pixels per column, which suppresses per-frame capture noise.
        let bins = min(w, 96)
        // CoreGraphics converts to full-width gray (native speed); each row is then box-averaged down to
        // `bins` samples (exact area average like Windows: a resampling filter would ring on sharp edges).
        var gray = [UInt8](repeating: 0, count: w * h)
        let ok = gray.withUnsafeMutableBytes { p -> Bool in
            guard let ctx = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        var sig = [UInt8](repeating: 0, count: h * bins)
        var row = [Float](repeating: 0, count: w)
        let edges = (0...bins).map { $0 * w / bins }
        gray.withUnsafeBufferPointer { pg in
            row.withUnsafeMutableBufferPointer { pr in
                for y in 0..<h {
                    vDSP_vfltu8(pg.baseAddress! + y * w, 1, pr.baseAddress!, 1, vDSP_Length(w))
                    for k in 0..<bins {
                        let s0 = edges[k], s1 = max(edges[k + 1], s0 + 1)
                        var mean: Float = 0
                        vDSP_meanv(pr.baseAddress! + s0, 1, &mean, vDSP_Length(s1 - s0))
                        sig[y * bins + k] = UInt8(min(255, max(0, mean.rounded())))
                    }
                }
            }
        }
        return Analysis(w: w, h: h, bins: bins, sig: sig)
    }

    // MARK: - Matching helpers

    /// Columns used for matching: the rightmost ~4% is skipped (overlay scroll bars live there).
    private static func usableBins(_ a: Analysis) -> Int { max(1, a.bins - max(1, a.bins * 4 / 100)) }

    /// Mean absolute difference between src row `rs` and dst row `rd` over the given columns (stepping by `step`).
    private static func rowDiff(_ ps: UnsafeBufferPointer<UInt8>, _ pd: UnsafeBufferPointer<UInt8>,
                                _ rs: Int, _ rd: Int, bins: Int, cols: [Int], step: Int) -> Double {
        let so = rs * bins, d0 = rd * bins
        var sum = 0, n = 0, k = 0
        while k < cols.count { let c = cols[k]; sum += abs(Int(ps[so + c]) - Int(pd[d0 + c])); n += 1; k += step }
        return Double(sum) / Double(max(n, 1))
    }

    /// Columns (bin indices) that actually change between the two frames: the scrolling content. A column
    /// that is (near) identical at zero shift is static chrome (a sidebar/toolbar) or an empty margin, and is
    /// excluded so that a region which scrolls in only part of its width still aligns. The whitespace of a
    /// sparse page still changes as text scrolls through it, so a mostly-white document is kept.
    static func activeColumns(_ a: Analysis, _ b: Analysis) -> [Int] {
        let bins = a.bins, used = usableBins(a), h = a.h
        let rowStep = max(1, h / 200)
        var colDiff = [Double](repeating: 0, count: used)
        var mx = 0.0
        for c in 0..<used {
            var s = 0, n = 0, r = 0
            while r < h { s += abs(Int(a.sig[r * bins + c]) - Int(b.sig[r * bins + c])); n += 1; r += rowStep }
            let d = Double(s) / Double(max(n, 1))
            colDiff[c] = d
            mx = max(mx, d)
        }
        let thr = max(2.0, mx * 0.2)
        return (0..<used).filter { colDiff[$0] >= thr }
    }

    /// Vertical span [r0, r1) of rows that change between the two frames: the moving content box. The
    /// leading/trailing rows outside it are a static top band (toolbar, URL bar) or bottom band (status bar).
    /// Together with `activeColumns` this bounds the content box on all four sides.
    static func activeRows(_ a: Analysis, _ b: Analysis, cols: [Int]) -> (r0: Int, r1: Int) {
        let bins = a.bins, h = a.h
        guard !cols.isEmpty else { return (0, h) }
        let colStep = max(1, cols.count / 48)
        var changes = [Bool](repeating: false, count: h)
        for r in 0..<h {
            var s = 0, n = 0, k = 0
            let o = r * bins
            while k < cols.count { s += abs(Int(a.sig[o + cols[k]]) - Int(b.sig[o + cols[k]])); n += 1; k += colStep }
            changes[r] = Double(s) / Double(max(n, 1)) >= 2.0
        }
        // A small island of change inside a static band (a blinking cursor or a clock in a docked panel)
        // does not belong to the scrolling region: skip islands up to `island` rows tall that are separated
        // from the rest by at least `gap` unchanged rows.
        let island = max(4, h / 20), gap = max(8, h / 10)
        var r0 = 0
        while true {
            while r0 < h && !changes[r0] { r0 += 1 }
            var k = r0
            while k < h && changes[k] { k += 1 }
            var g = k
            while g < h && !changes[g] { g += 1 }
            guard r0 < h, k - r0 <= island, g - k >= gap, g < h else { break }
            r0 = g
        }
        var r1 = h
        while true {
            while r1 > r0 && !changes[r1 - 1] { r1 -= 1 }
            var k = r1
            while k > r0 && changes[k - 1] { k -= 1 }
            var g = k
            while g > r0 && !changes[g - 1] { g -= 1 }
            guard r1 > r0, r1 - k <= island, k - g >= gap, g > r0 else { break }
            r1 = g
        }
        if r1 - r0 < max(8, h / 8) { return (0, h) }   // too little moving content detected: trust nothing
        return (r0, r1)
    }

    /// Fraction of rows in [r0, r1) that differ (beyond capture noise) at zero shift over the scrolling
    /// columns. Near 0 means the same view with at most a localized change (hover highlight); a real scroll
    /// changes almost every row.
    static func differingRowFraction(_ a: Analysis, _ b: Analysis, cols: [Int], r0: Int, r1: Int) -> Double {
        guard !cols.isEmpty, r1 > r0 else { return 0 }
        let bins = a.bins, binStep = max(1, cols.count / 32)
        var diff = 0
        a.sig.withUnsafeBufferPointer { pa in
            b.sig.withUnsafeBufferPointer { pb in
                for r in r0..<r1 where rowDiff(pa, pb, r, r, bins: bins, cols: cols, step: binStep) > 4.0 { diff += 1 }
            }
        }
        return Double(diff) / Double(r1 - r0)
    }

    /// Robust score: mean of the best `keep` fraction of the given per-row differences.
    private static func trimmedMean(_ d: [Double], keep: Double = 0.75) -> Double {
        guard !d.isEmpty else { return .infinity }
        let sorted = d.sorted()
        let n = max(1, Int(Double(sorted.count) * keep))
        return sorted.prefix(n).reduce(0, +) / Double(n)
    }

    /// Per-row differences between src rows (r+dy) and dst rows r, for r in rowStart..<(rowEnd-dy)
    /// (rowEnd defaults to the frame height).
    private static func rowDiffs(src: Analysis, dst: Analysis, dy: Int, cols: [Int],
                                 rowStep: Int = 1, binStep: Int = 1, rowStart: Int = 0, rowEnd: Int? = nil) -> [Double] {
        let bins = dst.bins
        var out: [Double] = []
        let end = min(dst.h, rowEnd ?? dst.h) - dy
        src.sig.withUnsafeBufferPointer { ps in
            dst.sig.withUnsafeBufferPointer { pd in
                var r = rowStart
                while r < end {
                    out.append(rowDiff(ps, pd, r + dy, r, bins: bins, cols: cols, step: binStep))
                    r += rowStep
                }
            }
        }
        return out
    }

    /// Header/footer bands of the overlap that don't match at this shift (translucent header, overlay
    /// scroll bar...). A band is anchored to its edge: it must start with a run of >= 3 mismatching rows
    /// within `gap` rows of the top (header) or bottom (footer), and it extends inward across mismatching
    /// rows, so a few clean rows under an overlay bar (gaps up to `gap`) don't stop the detection.
    /// Scattered mismatching rows in the middle of the overlap (sub-pixel text rendering differences on
    /// real captures) are not a band: treating them as one cut away the overlap and rejected the right shift.
    static func bands(_ d: [Double], rowTol: Double, maxHeader: Int, maxFooter: Int) -> (Int, Int) {
        let gap = 16
        func isRun(_ i: Int) -> Bool { i >= 0 && i + 2 < d.count && d[i] > rowTol && d[i + 1] > rowTol && d[i + 2] > rowTol }
        var hdr = 0
        let hLimit = min(maxHeader, d.count / 2)
        if (0..<min(gap, hLimit)).contains(where: isRun) {
            var last = -1, clean = 0, i = 0
            while i < hLimit {
                if d[i] > rowTol { last = i; clean = 0 } else { clean += 1; if clean > gap { break } }
                i += 1
            }
            hdr = last + 1
            while hdr < d.count, d[hdr] > rowTol { hdr += 1 }
        }
        var ftr = 0
        let fStart = max(hdr, d.count - min(maxFooter, d.count / 2))
        if (max(fStart, d.count - gap - 2)..<max(fStart, d.count - 2)).contains(where: isRun) {
            var first = d.count, clean = 0, j = d.count - 1
            while j >= fStart {
                if d[j] > rowTol { first = j; clean = 0 } else { clean += 1; if clean > gap { break } }
                j -= 1
            }
            ftr = d.count - first
        }
        // Safety margin for anti-aliased overlay edges that fall under the tolerance.
        let pad = 4
        if hdr > 0 { hdr = min(hdr + pad, d.count) }
        if ftr > 0 { ftr = min(ftr + pad, d.count - hdr) }
        return (hdr, ftr)
    }

    // MARK: - Relation between two frames

    func relate(_ a: Analysis, _ b: Analysis, canTrimFooter: Bool) -> Relation {
        let h = a.h
        let cols = Self.activeColumns(a, b)
        // Almost nothing changed between the two frames: a static view, just capture noise.
        if cols.count < max(4, Self.usableBins(a) / 8) { return .identical }

        // Skip a static top band (fixed toolbar/URL bar) when scoring: included, it matches at zero shift
        // (hiding a real scroll) and swamps the header trim at the right shift, so frames got appended whole.
        let rowStart = Self.activeRows(a, b, cols: cols).r0

        // Quality of the zero-shift alignment, over the scrolling columns only.
        let score0 = Self.trimmedMean(Self.rowDiffs(src: a, dst: b, dy: 0, cols: cols, rowStep: 2, binStep: 2,
                                                    rowStart: rowStart), keep: 0.9)
        if score0 <= identicalThreshold { return .identical }

        // A localized change (hover/selection highlight over an unchanged view) is not a scroll: only a small
        // fraction of rows differ, whereas any real scroll displaces content across most of the height.
        if Self.differingRowFraction(a, b, cols: cols, r0: 0, r1: h) < 0.15 { return .identical }

        let minOv = max(16, Int(Double(h) * minOverlapFraction))
        if let m = bestShift(src: a, dst: b, minOv: minOv, cols: cols) {
            // Sliding the frame doesn't align it meaningfully better than leaving it in place: the content
            // didn't really scroll (per-frame noise). Drop it instead of duplicating a screen.
            if score0 <= m.score + identicalThreshold { return .identical }
            return .shifted(dy: m.dy, ftr: canTrimFooter ? m.ftr : 0)
        }
        if bestShift(src: b, dst: a, minOv: minOv, cols: cols) != nil { return .scrolledUp }
        return .unmatched
    }

    func bestShift(src: Analysis, dst: Analysis, minOv: Int) -> (dy: Int, ftr: Int, score: Double)? {
        bestShift(src: src, dst: dst, minOv: minOv, cols: Self.activeColumns(src, dst))
    }

    /// Phase-correlation estimate of the vertical scroll from `src` to `dst`, computed over the moving
    /// content box only (scrolling columns x scrolling rows), plus an alternative candidate for
    /// periodic/repeating content.
    func phaseGuess(src: Analysis, dst: Analysis, cols: [Int]) -> (dy: Int, response: Double, altDy: Int, altResponse: Double) {
        let ac = cols.count
        guard src.h > 1, ac > 0 else { return (0, 0, 0, 0) }
        let (r0, r1) = Self.activeRows(src, dst, cols: cols)
        let rh = r1 - r0
        guard rh > 1 else { return (0, 0, 0, 0) }
        var fa = [Float](repeating: 0, count: rh * ac), fb = [Float](repeating: 0, count: rh * ac)
        for y in 0..<rh {
            let oa = (y + r0) * src.bins, ob = (y + r0) * dst.bins, o = y * ac
            for k in 0..<ac { fa[o + k] = Float(src.sig[oa + cols[k]]); fb[o + k] = Float(dst.sig[ob + cols[k]]) }
        }
        return PhaseCorrelation.detectVerticalScrollWithAlternative(fa, fb, h: rh, w: ac)
    }

    /// Finds dy >= 1 such that src row (r+dy) == dst row r over the overlap, tolerating a translucent or
    /// sticky header, an overlay footer (e.g. scroll bar) and a few disturbed rows.
    /// Returns the shift and the height of the bottom band that doesn't match (footer overlay).
    func bestShift(src: Analysis, dst: Analysis, minOv: Int, cols: [Int]) -> (dy: Int, ftr: Int, score: Double)? {
        let h = dst.h
        guard !cols.isEmpty else { return nil }
        let bins = dst.bins
        let rowTol = 4.0
        // The scrolling region: rows that change between the two frames. A static band above it (toolbar)
        // or below it (a docked panel, e.g. an editor's terminal under a scrolling preview, even half the
        // frame tall) is left out of the matching, and the bottom one is returned as part of the footer.
        // Only a substantial still band counts (>= 1/8 of the frame): a few blank rows that happen to sit at
        // the same place in both frames are scrolling content, and cutting them shrinks the overlap.
        let (rowStart, activeEnd) = Self.activeRows(src, dst, cols: cols)
        let rowEnd = h - activeEnd >= h / 8 ? activeEnd : h
        let staticBottom = h - rowEnd
        let maxDy = min(h, rowEnd) - rowStart - minOv
        guard maxDy >= 1 else { return nil }

        func verify(_ dy: Int) -> (ftr: Int, score: Double, cut: Int)? {
            let d = Self.rowDiffs(src: src, dst: dst, dy: dy, cols: cols, rowStart: rowStart, rowEnd: rowEnd)
            let (hdr, ftr) = Self.bands(d, rowTol: rowTol, maxHeader: h / 3, maxFooter: h / 5)
            let coreCount = d.count - ftr - hdr
            // Reject tiny cores: a large-dy candidate whose few rows align by chance on noisy content would
            // otherwise beat the real, smaller shift.
            guard coreCount >= minOv, coreCount >= d.count * 3 / 5 else { return nil }
            return (ftr + staticBottom, Self.trimmedMean(Array(d[hdr..<(hdr + coreCount)]), keep: 0.9), hdr + ftr)
        }

        // A shift accepted only relative to the mismatch level must be a sharp minimum: the real alignment
        // degrades quickly a couple of rows away, whereas a tiny shift of unrelated frames (1-2 px, close to
        // "not moved") scores about as well as its neighbours and would otherwise be taken as a match.
        func isSharpMinimum(_ dy: Int, _ score: Double) -> Bool {
            let sides = [dy - 2, dy + 2].filter { $0 >= 0 && $0 <= maxDy }.compactMap { verify($0)?.score }
            guard let nearest = sides.min() else { return true }
            return score <= nearest * 0.5
        }

        // Phase-correlation candidates (a few neighbouring shifts: the signature is downsampled).
        let pg = phaseGuess(src: src, dst: dst, cols: cols)
        var phaseDys: [Int] = []
        func addPhaseBand(_ center: Int) {
            let lo = max(1, center - 2), hi = min(maxDy, center + 2)
            guard lo <= hi else { return }
            for d0 in lo...hi where !phaseDys.contains(d0) { phaseDys.append(d0) }
        }
        if pg.dy >= 1 && pg.response >= phaseConfidence {
            addPhaseBand(pg.dy)
            if pg.altDy >= 1 && pg.altResponse >= phaseConfidence { addPhaseBand(pg.altDy) }
            var phaseBest: (dy: Int, ftr: Int, score: Double)? = nil
            var phaseCut = Int.max
            for d0 in phaseDys {
                guard let v = verify(d0) else { continue }
                let s0 = phaseBest?.score ?? .infinity
                if v.score < s0 - 0.001 || (v.score < s0 + 0.001 && v.cut < phaseCut) {
                    phaseBest = (d0, v.ftr, v.score); phaseCut = v.cut
                }
            }
            // Fast path: a confident phase shift that aligns (near) exactly skips the O(maxDy·H) coarse scan.
            // Only a near-exact score: on sparse line-periodic text (a terminal) a shift off by whole lines
            // still scores under `matchThreshold`, and must lose to the real one in the full scan below.
            if let pb = phaseBest, pb.score <= 1.5 { return pb }
        }

        // Coarse scan over every candidate offset: sampled rows/columns, robust trimmed score.
        let rowStep = max(2, h / 160), binStep = max(1, cols.count / 32)
        var coarse: [(dy: Int, score: Double)] = []
        coarse.reserveCapacity(maxDy)
        var buf = [Double](); buf.reserveCapacity(h / rowStep + 1)
        src.sig.withUnsafeBufferPointer { ps in
            dst.sig.withUnsafeBufferPointer { pd in
                for dy in 1...maxDy {
                    buf.removeAll(keepingCapacity: true)
                    var r = rowStart
                    while r < rowEnd - dy {
                        buf.append(Self.rowDiff(ps, pd, r + dy, r, bins: bins, cols: cols, step: binStep))
                        r += rowStep
                    }
                    coarse.append((dy, Self.trimmedMean(buf, keep: 0.7)))
                }
            }
        }
        coarse.sort { $0.score != $1.score ? $0.score < $1.score : $0.dy < $1.dy }
        // Typical mismatch level: the median coarse score. The right shift is a strong outlier below it.
        let baseline = coarse[coarse.count / 2].score
        let relLimit = baseline * relativeMatchRatio

        var candidates: [(dy: Int, phase: Bool)] = phaseDys.map { ($0, true) }
        for c in coarse.prefix(16) where !phaseDys.contains(c.dy) { candidates.append((c.dy, false)) }

        var best: (dy: Int, ftr: Int, score: Double)? = nil
        var bestEff = Double.infinity, bestCut = Int.max
        for (dy, phase) in candidates {
            guard let v = verify(dy) else { continue }
            let score = v.score
            let relative = (score <= relLimit && score <= baseline - matchThreshold)
                || (phase && score <= baseline - matchThreshold)
            guard score <= matchThreshold || (relative && isSharpMinimum(dy, score)) else { continue }
            // Lowest score wins; among near-ties prefer a phase-confirmed shift, then the one that had to
            // discard fewer rows as header/footer (a shift a few rows off can hide its mismatching edge rows
            // in the bands and tie the real one).
            let eff = score - (phase ? 0.05 : 0)
            if eff < bestEff - 0.001 || (eff < bestEff + 0.001 && v.cut < bestCut) {
                best = (dy, v.ftr, score); bestEff = eff; bestCut = v.cut
            }
        }
        // Local refinement: on sparse, line-periodic text the coarse scan ties many offsets at ~0 (blank rows
        // dominate its trimmed score), so the exact shift may be missing from the candidates while one a few
        // rows off was accepted. Any neighbour that verifies strictly better is the real alignment.
        if var b = best {
            var cut = bestCut
            var improved = true
            while improved {
                improved = false
                for d0 in max(1, b.dy - 3)...min(maxDy, b.dy + 3) where d0 != b.dy {
                    guard let v = verify(d0) else { continue }
                    if v.score < b.score - 0.001 || (v.score < b.score + 0.001 && v.cut < cut) {
                        b = (d0, v.ftr, v.score); cut = v.cut; improved = true
                    }
                }
            }
            best = b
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
