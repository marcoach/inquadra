import Accelerate
import Foundation

/// FFT phase correlation for inter-frame translation detection (port of the Windows `PhaseCorrelation.cs`).
///
/// The vertical scroll amount between two consecutive frames is recovered from the peak of the normalized
/// cross-power spectrum, which is far more robust on noisy, sparse (mostly-white) or partial-width content
/// than a direct row-by-row difference search. The FFT itself runs on Accelerate (vDSP).
public enum PhaseCorrelation {
    /// One translation candidate: signed shifts and a confidence in roughly [0,1].
    struct Core { var sy = 0, sx = 0; var response = 0.0; var altSy = 0, altSx = 0; var altResponse = 0.0 }

    /// Detects the dominant translation between two equal-size grayscale matrices `a` and `b`
    /// (row-major, `h` rows x `w` columns, values 0...255). Returns the signed shift and a response in
    /// roughly [0,1] that acts as a confidence (1 ≈ one clean peak, near 0 ≈ no agreement).
    /// A downward scroll (content of `a` reappearing higher up in `b`) shows as a negative `shiftY`.
    public static func detect(_ a: [Float], _ b: [Float], h: Int, w: Int) -> (shiftY: Int, shiftX: Int, response: Double) {
        let c = core(a, b, h: h, w: w)
        return (c.sy, c.sx, c.response)
    }

    /// Magnitude of the vertical shift (>= 0) and its confidence. Horizontal drift is tolerated but ignored.
    public static func detectVerticalScroll(_ a: [Float], _ b: [Float], h: Int, w: Int) -> (dy: Int, response: Double) {
        let c = core(a, b, h: h, w: w)
        return (abs(c.sy), c.response)
    }

    /// Like `detectVerticalScroll`, plus an ALTERNATIVE candidate: the second-strongest, well-separated peak
    /// of the correlation surface. On repeating content (long tables, lists of equal rows) the tallest peak
    /// is not always the real scroll, so the caller verifies both against the pixels.
    public static func detectVerticalScrollWithAlternative(_ a: [Float], _ b: [Float], h: Int, w: Int)
        -> (dy: Int, response: Double, altDy: Int, altResponse: Double) {
        let c = core(a, b, h: h, w: w)
        return (abs(c.sy), c.response, abs(c.altSy), c.altResponse)
    }

    // MARK: - Internals

    static func core(_ a: [Float], _ b: [Float], h: Int, w: Int) -> Core {
        guard h > 1, w > 0, a.count >= h * w, b.count >= h * w else { return Core() }
        let ph = nextPow2(h), pw = nextPow2(max(2, w))
        let log2r = vDSP_Length(ph.trailingZeroBitCount), log2c = vDSP_Length(pw.trailingZeroBitCount)
        guard let setup = vDSP_create_fftsetupD(max(log2r, log2c), FFTRadix(kFFTRadix2)) else { return Core() }
        defer { vDSP_destroy_fftsetupD(setup) }

        // Tukey windows damp only the outer edges so the FFT does not see a hard wrap-around step, while
        // still preserving enough of the overlap for large shifts.
        let winY = tukey(h, ph), winX = tukey(w, pw)
        let n = ph * pw
        var ar = windowed(a, h: h, w: w, pw: pw, n: n, winY: winY, winX: winX)
        var br = windowed(b, h: h, w: w, pw: pw, n: n, winY: winY, winX: winX)
        var ai = [Double](repeating: 0, count: n), bi = [Double](repeating: 0, count: n)

        func fft(_ re: inout [Double], _ im: inout [Double], _ dir: FFTDirection) {
            re.withUnsafeMutableBufferPointer { pr in
                im.withUnsafeMutableBufferPointer { pi in
                    var split = DSPDoubleSplitComplex(realp: pr.baseAddress!, imagp: pi.baseAddress!)
                    vDSP_fft2d_zipD(setup, &split, 1, 0, log2c, log2r, dir)
                }
            }
        }
        fft(&ar, &ai, FFTDirection(kFFTDirection_Forward))
        fft(&br, &bi, FFTDirection(kFFTDirection_Forward))

        // Cross-power spectrum (A·conj(B)) / (|A·conj(B)| + eps). The eps, proportional to the strongest
        // frequency, keeps noise-dominated weak frequencies from being amplified into a spurious peak at
        // zero shift on mostly-white or noisy content.
        var cr = [Double](repeating: 0, count: n), ci = [Double](repeating: 0, count: n)
        var mag = [Double](repeating: 0, count: n)
        var peak = -Double.infinity, peakIdx = 0, second = 0.0, secondIdx = -1
        ar.withUnsafeMutableBufferPointer { par in ai.withUnsafeMutableBufferPointer { pai in
        br.withUnsafeMutableBufferPointer { pbr in bi.withUnsafeMutableBufferPointer { pbi in
        cr.withUnsafeMutableBufferPointer { pcr in ci.withUnsafeMutableBufferPointer { pci in
        mag.withUnsafeMutableBufferPointer { pm in
            var A = DSPDoubleSplitComplex(realp: par.baseAddress!, imagp: pai.baseAddress!)
            var B = DSPDoubleSplitComplex(realp: pbr.baseAddress!, imagp: pbi.baseAddress!)
            var C = DSPDoubleSplitComplex(realp: pcr.baseAddress!, imagp: pci.baseAddress!)
            let len = vDSP_Length(n)
            vDSP_zvmulD(&B, 1, &A, 1, &C, 1, len, -1)          // C = A * conj(B)
            vDSP_zvabsD(&C, 1, pm.baseAddress!, 1, len)
            var maxMag = 0.0
            vDSP_maxvD(pm.baseAddress!, 1, &maxMag, len)
            var eps = maxMag * 1e-3 + 1e-12
            vDSP_vsaddD(pm.baseAddress!, 1, &eps, pm.baseAddress!, 1, len)
            vDSP_vdivD(pm.baseAddress!, 1, pcr.baseAddress!, 1, pcr.baseAddress!, 1, len)
            vDSP_vdivD(pm.baseAddress!, 1, pci.baseAddress!, 1, pci.baseAddress!, 1, len)
            vDSP_fft2d_zipD(setup, &C, 1, 0, log2c, log2r, FFTDirection(kFFTDirection_Inverse))  // unscaled

            var pv = 0.0; var pi: vDSP_Length = 0
            vDSP_maxviD(pcr.baseAddress!, 1, &pv, &pi, len)
            peak = pv; peakIdx = Int(pi)
            // Confidence = how much the peak dominates the next-best peak outside its small neighbourhood.
            let py = peakIdx / pw, px = peakIdx % pw
            let c = pcr.baseAddress!
            for yy in 0..<ph {
                var dyr = abs(yy - py); dyr = min(dyr, ph - dyr)
                let o = yy * pw
                for xx in 0..<pw {
                    let v = c[o + xx]
                    if v <= second { continue }
                    if dyr <= 2 {
                        var dxr = abs(xx - px); dxr = min(dxr, pw - dxr)
                        if dxr <= 2 { continue }
                    }
                    second = v; secondIdx = o + xx
                }
            }
        } } } } } } }
        let py = peakIdx / pw, px = peakIdx % pw
        var c = Core()
        c.sy = py > ph / 2 ? py - ph : py
        c.sx = px > pw / 2 ? px - pw : px
        c.response = peak > 1e-12 ? min(1, max(0, 1 - max(0, second) / peak)) : 0
        if secondIdx >= 0, peak > 1e-12 {
            let apy = secondIdx / pw, apx = secondIdx % pw
            c.altSy = apy > ph / 2 ? apy - ph : apy
            c.altSx = apx > pw / 2 ? apx - pw : apx
            c.altResponse = min(1, max(0, second / peak))
        }
        return c
    }

    static func nextPow2(_ v: Int) -> Int { var p = 1; while p < v { p <<= 1 }; return p }

    static func tukey(_ len: Int, _ padded: Int, alpha: Double = 0.5) -> [Double] {
        var win = [Double](repeating: 0, count: padded)
        guard len > 1 else { if padded > 0 { win[0] = 1 }; return win }
        let taper = Int(alpha * Double(len - 1) / 2)
        for i in 0..<len {
            if i < taper {
                win[i] = 0.5 * (1 + cos(Double.pi * (Double(i) / Double(taper) - 1)))
            } else if i >= len - taper {
                win[i] = 0.5 * (1 + cos(Double.pi * (Double(i - (len - 1 - taper)) / Double(taper))))
            } else {
                win[i] = 1
            }
        }
        return win
    }

    /// Mean-subtracted, windowed copy of `src` (h x w) into a zero-padded (ph x pw) real plane.
    static func windowed(_ src: [Float], h: Int, w: Int, pw: Int, n: Int, winY: [Double], winX: [Double]) -> [Double] {
        var mean = 0.0
        for i in 0..<(h * w) { mean += Double(src[i]) }
        mean /= Double(max(1, h * w))
        var re = [Double](repeating: 0, count: n)
        for y in 0..<h {
            let so = y * w, d0 = y * pw, wy = winY[y]
            for x in 0..<w { re[d0 + x] = (Double(src[so + x]) - mean) * wy * winX[x] }
        }
        return re
    }
}
