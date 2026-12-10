namespace Inquadra.Core;

/// Pure-C# FFT phase correlation for inter-frame translation detection.
///
/// This mirrors the technique TechSmith Snagit uses in its native
/// `PhaseCorrelationTranslationDetector` (built on cv::phaseCorrelate): the vertical scroll amount
/// between two consecutive frames is recovered from the peak of the normalized cross-power spectrum,
/// which is far more robust on noisy, sparse (mostly-white) or partial-width content than a direct
/// row-by-row difference search. Reimplemented independently with no native/OpenCV dependency, so the
/// app stays small and fast (an FFT is O(N log N), cheaper than the O(N^2) shift scan on large frames).
public static class PhaseCorrelation
{
    /// Detects the dominant translation between two equal-size grayscale matrices `a` and `b`
    /// (row-major, `h` rows x `w` columns, values 0..255). Returns the signed shift and a response in
    /// roughly [0,1] that acts as a confidence (1 ≈ a clean single peak, near 0 ≈ no agreement).
    ///
    /// Sign: a positive `shiftY` peak at index s means b(y) ≈ a(y - s). A downward scroll (content of
    /// `a` reappearing higher up in `b`) therefore shows as a negative raw peak; callers that only care
    /// about the magnitude of a downward scroll use |shiftY|.
    public static (int shiftY, int shiftX, double response) Detect(float[] a, float[] b, int h, int w)
    {
        var c = DetectCore(a, b, h, w);
        return (c.Sy, c.Sx, c.Response);
    }

    /// One translation candidate: signed shift and a confidence in roughly [0,1].
    public readonly record struct Candidate(int Dy, int Dx, double Response);

    /// Like <see cref="DetectVerticalScroll"/> but also returns a disambiguating ALTERNATIVE candidate —
    /// the second-strongest, well-separated peak of the correlation surface. This mirrors Snagit's native
    /// `DetectTranslationWithAlternative`: on repeating or periodic content (a long table, a list of equal
    /// rows) the cross-power spectrum shows several comparable peaks, and the tallest is not always the real
    /// scroll. The caller can verify both candidates against the actual pixels and keep whichever truly
    /// aligns, instead of blindly trusting an ambiguous winner. The alternative's response is 0 when none
    /// stands out.
    public static (int dy, double response, int altDy, double altResponse)
        DetectVerticalScrollWithAlternative(float[] a, float[] b, int h, int w)
    {
        var c = DetectCore(a, b, h, w);
        return (Math.Abs(c.Sy), c.Response, Math.Abs(c.AltSy), c.AltResponse);
    }

    private readonly record struct CoreResult(int Sy, int Sx, double Response, int AltSy, int AltSx, double AltResponse);

    private static CoreResult DetectCore(float[] a, float[] b, int h, int w)
    {
        if (h <= 1 || w <= 0 || a.Length < h * w || b.Length < h * w)
            return new CoreResult(0, 0, 0, 0, 0, 0);

        int ph = NextPow2(h);
        int pw = NextPow2(Math.Max(2, w));

        // Tukey windows damp only the outer edges (cosine taper over the outer ~25% each side, flat in the
        // middle) so the FFT does not see a hard wrap-around step, while still preserving enough of the
        // overlap for large shifts — a full Hann window attenuates the matching content too much when the
        // scroll step approaches half the frame height.
        var winY = Tukey(h, ph);
        var winX = Tukey(w, pw);

        var (ar, ai) = ToComplexWindowed(a, h, w, ph, pw, winY, winX);
        var (br, bi) = ToComplexWindowed(b, h, w, ph, pw, winY, winX);

        Fft2(ar, ai, ph, pw, false);
        Fft2(br, bi, ph, pw, false);

        // Cross-power spectrum R = (A · conj(B)) / |A · conj(B)|. Plain division makes every frequency unit
        // magnitude, which on mostly-white or noisy content amplifies the tiny, noise-dominated low-energy
        // frequencies and produces a spurious peak at zero shift (the "kept only the first frame" bug). A
        // regularization term proportional to the strongest frequency keeps weak, unreliable frequencies
        // from being amplified, so only genuinely shared structure drives the peak.
        int n = ph * pw;
        var crossRe = new double[n];
        var crossIm = new double[n];
        var mag = new double[n];
        double maxMag = 0;
        for (int i = 0; i < n; i++)
        {
            double re = ar[i] * br[i] + ai[i] * bi[i];      // real(A * conj(B))
            double im = ai[i] * br[i] - ar[i] * bi[i];      // imag(A * conj(B))
            crossRe[i] = re; crossIm[i] = im;
            double m = Math.Sqrt(re * re + im * im);
            mag[i] = m;
            if (m > maxMag) maxMag = m;
        }
        double eps = maxMag * 1e-3 + 1e-12;
        for (int i = 0; i < n; i++)
        {
            double denom = mag[i] + eps;
            ar[i] = crossRe[i] / denom;
            ai[i] = crossIm[i] / denom;
        }

        Fft2(ar, ai, ph, pw, true);

        // Global peak of the correlation surface.
        double peak = double.NegativeInfinity;
        int peakIdx = 0;
        for (int i = 0; i < n; i++)
            if (ar[i] > peak) { peak = ar[i]; peakIdx = i; }

        int py = peakIdx / pw;
        int px = peakIdx % pw;

        // Confidence = how much the peak dominates the next-best, unrelated peak. Scan for the largest value
        // outside a small neighbourhood of the main peak: a single consistent shift leaves one tall spike
        // (second peak ≪ peak → response →1); ambiguous, periodic or unrelated content leaves several
        // comparable spikes (second peak ≈ peak → response →0).
        double second = 0;
        int secondIdx = -1;
        for (int yy = 0; yy < ph; yy++)
        {
            int dyr = Math.Abs(yy - py); dyr = Math.Min(dyr, ph - dyr);
            for (int xx = 0; xx < pw; xx++)
            {
                int dxr = Math.Abs(xx - px); dxr = Math.Min(dxr, pw - dxr);
                if (dyr <= 2 && dxr <= 2) continue;
                double v = ar[yy * pw + xx];
                if (v > second) { second = v; secondIdx = yy * pw + xx; }
            }
        }

        int sy = py > ph / 2 ? py - ph : py;
        int sx = px > pw / 2 ? px - pw : px;

        double response = peak > 1e-12 ? 1.0 - Math.Max(0, second) / peak : 0;

        // The alternative candidate is the second peak itself; its own strength relative to the main peak is
        // its confidence (a tall, well-separated runner-up is a serious alternative; a low one is noise).
        int altSy = 0, altSx = 0;
        double altResp = 0;
        if (secondIdx >= 0 && peak > 1e-12)
        {
            int apy = secondIdx / pw, apx = secondIdx % pw;
            altSy = apy > ph / 2 ? apy - ph : apy;
            altSx = apx > pw / 2 ? apx - pw : apx;
            altResp = Math.Clamp(second / peak, 0, 1);
        }
        return new CoreResult(sy, sx, Math.Clamp(response, 0, 1), altSy, altSx, altResp);
    }

    /// Convenience for vertical scroll: returns the magnitude of the detected vertical shift (>=0) and
    /// its confidence. Horizontal drift is tolerated but ignored.
    public static (int dy, double response) DetectVerticalScroll(float[] a, float[] b, int h, int w)
    {
        var (sy, _, r) = Detect(a, b, h, w);
        return (Math.Abs(sy), r);
    }

    // ---- FFT internals (iterative radix-2 Cooley–Tukey) ----

    private static int NextPow2(int v)
    {
        int p = 1;
        while (p < v) p <<= 1;
        return p;
    }

    private static double[] Tukey(int len, int padded, double alpha = 0.5)
    {
        var win = new double[padded];
        if (len <= 1) { if (padded > 0) win[0] = 1; return win; }
        int taper = (int)(alpha * (len - 1) / 2.0);
        for (int i = 0; i < len; i++)
        {
            double v;
            if (i < taper) v = 0.5 * (1 + Math.Cos(Math.PI * ((double)i / taper - 1)));
            else if (i >= len - taper) v = 0.5 * (1 + Math.Cos(Math.PI * ((double)(i - (len - 1 - taper)) / taper)));
            else v = 1.0;
            win[i] = v;
        }
        return win;
    }

    private static (double[] re, double[] im) ToComplexWindowed(
        float[] src, int h, int w, int ph, int pw, double[] winY, double[] winX)
    {
        var re = new double[ph * pw];
        var im = new double[ph * pw];
        // Mean-subtract so the DC term does not dominate the correlation surface.
        double mean = 0;
        for (int i = 0; i < h * w; i++) mean += src[i];
        mean /= Math.Max(1, h * w);
        for (int y = 0; y < h; y++)
        {
            int so = y * w, doff = y * pw;
            double wy = winY[y];
            for (int x = 0; x < w; x++)
                re[doff + x] = (src[so + x] - mean) * wy * winX[x];
        }
        return (re, im);
    }

    private static void Fft2(double[] re, double[] im, int rows, int cols, bool inverse)
    {
        var rr = new double[cols];
        var ri = new double[cols];
        // Rows.
        for (int y = 0; y < rows; y++)
        {
            int o = y * cols;
            Array.Copy(re, o, rr, 0, cols);
            Array.Copy(im, o, ri, 0, cols);
            Fft1(rr, ri, inverse);
            Array.Copy(rr, 0, re, o, cols);
            Array.Copy(ri, 0, im, o, cols);
        }
        var cr = new double[rows];
        var ci = new double[rows];
        // Columns.
        for (int x = 0; x < cols; x++)
        {
            for (int y = 0; y < rows; y++) { cr[y] = re[y * cols + x]; ci[y] = im[y * cols + x]; }
            Fft1(cr, ci, inverse);
            for (int y = 0; y < rows; y++) { re[y * cols + x] = cr[y]; im[y * cols + x] = ci[y]; }
        }
        if (inverse)
        {
            double scale = 1.0 / ((double)rows * cols);
            for (int i = 0; i < re.Length; i++) { re[i] *= scale; im[i] *= scale; }
        }
    }

    private static void Fft1(double[] re, double[] im, bool inverse)
    {
        int n = re.Length;
        // Bit-reversal permutation.
        for (int i = 1, j = 0; i < n; i++)
        {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) { (re[i], re[j]) = (re[j], re[i]); (im[i], im[j]) = (im[j], im[i]); }
        }
        for (int len = 2; len <= n; len <<= 1)
        {
            double ang = (inverse ? 2.0 : -2.0) * Math.PI / len;
            double wr = Math.Cos(ang), wi = Math.Sin(ang);
            for (int i = 0; i < n; i += len)
            {
                double cur_r = 1, cur_i = 0;
                int half = len >> 1;
                for (int k = 0; k < half; k++)
                {
                    int a = i + k, b = i + k + half;
                    double ur = re[a], ui = im[a];
                    double vr = re[b] * cur_r - im[b] * cur_i;
                    double vi = re[b] * cur_i + im[b] * cur_r;
                    re[a] = ur + vr; im[a] = ui + vi;
                    re[b] = ur - vr; im[b] = ui - vi;
                    double nr = cur_r * wr - cur_i * wi;
                    cur_i = cur_r * wi + cur_i * wr;
                    cur_r = nr;
                }
            }
        }
    }
}
