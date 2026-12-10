namespace Inquadra.Core;

/// Stitches consecutive vertical-scroll snapshots by matching row signatures of the overlapping area.
/// Faithful C# port of the macOS OverlapStitcher. Composition copies rows from the original full-resolution
/// frames, so when the matching decisions agree the output is pixel-identical to the macOS result.
public sealed class OverlapStitcher : IImageStitching
{
    public int MaxOutputHeight { get; set; } = 30_000;
    public double MinOverlapFraction { get; set; } = 0.15;
    public double MatchThreshold { get; set; } = 6.0;
    public double IdenticalThreshold { get; set; } = 1.0;
    public double StickyRowTolerance { get; set; } = 1.0;
    /// A shift is also accepted when its score is this fraction (or less) of the typical mismatch score,
    /// even above MatchThreshold. Real screenshots carry per-frame noise, so the correct alignment rarely
    /// scores near zero; what matters is that it stands out far below every wrong shift.
    public double RelativeMatchRatio { get; set; } = 0.5;
    /// Minimum phase-correlation peak response (0..1) for a FFT-detected shift to be trusted on noisy or
    /// sparse content even when its row-difference score is above the absolute MatchThreshold. Phase
    /// correlation recovers the true scroll amount from the cross-power spectrum peak (Snagit's technique),
    /// which is robust exactly where the row-difference scan is weakest (mostly-white pages, heavy noise).
    public double PhaseConfidence { get; set; } = 0.30;

    public sealed class Analysis
    {
        public int W, H, Bins;
        public byte[] Sig = Array.Empty<byte>();   // H*Bins
    }

    private struct Slice { public int Frame; public int Y; public int N; }

    private enum RelationKind { Identical, ScrolledUp, Shifted, Unmatched }
    private readonly record struct Relation(RelationKind Kind, int Dy, int Ftr);

    public PixelImage? Stitch(IReadOnlyList<PixelImage> frames)
    {
        if (frames.Count == 0) return null;
        var first = frames[0];
        if (frames.Count == 1) return first;
        int w = first.Width, h = first.Height;
        var prev = Analyze(first);
        if (w <= 0 || h <= 0 || prev == null) return first;

        var imgs = new List<PixelImage> { first };
        var slices = new List<Slice> { new() { Frame = 0, Y = 0, N = Math.Min(h, MaxOutputHeight) } };
        int total = slices[0].N;
        Slice? pending = null;

        void Append(Slice s)
        {
            int n = Math.Min(s.N, MaxOutputHeight - total);
            if (n <= 0) return;
            slices.Add(new Slice { Frame = s.Frame, Y = s.Y, N = n });
            total += n;
        }

        for (int fi = 1; fi < frames.Count; fi++)
        {
            if (total >= MaxOutputHeight) break;
            var f = frames[fi];
            if (f.Width != w || f.Height != h) continue;
            var cur = Analyze(f);
            if (cur == null) continue;

            bool canTrim;
            if (pending != null) canTrim = true;
            else if (slices.Count > 0)
            {
                var last = slices[^1];
                canTrim = last.Y + last.N == h && last.Frame == imgs.Count - 1;
            }
            else canTrim = false;

            var rel = Relate(prev!, cur, canTrimFooter: pending != null || canTrim);
            switch (rel.Kind)
            {
                case RelationKind.Identical:
                case RelationKind.ScrolledUp:
                    continue;
                case RelationKind.Unmatched:
                    if (pending is Slice pu) { Append(pu); pending = null; }
                    imgs.Add(f);
                    Append(new Slice { Frame = imgs.Count - 1, Y = 0, N = h });
                    prev = cur;
                    break;
                case RelationKind.Shifted:
                    imgs.Add(f);
                    int idx = imgs.Count - 1;
                    if (rel.Ftr > 0)
                    {
                        if (pending == null && slices.Count > 0)
                        {
                            var last = slices[^1];
                            last.N -= rel.Ftr;
                            total -= rel.Ftr;
                            slices[^1] = last;
                        }
                        pending = new Slice { Frame = idx, Y = h - rel.Ftr, N = rel.Ftr };
                    }
                    else if (pending is Slice ps) { Append(ps); pending = null; }
                    Append(new Slice { Frame = idx, Y = h - rel.Ftr - rel.Dy, N = rel.Dy });
                    prev = cur;
                    break;
            }
        }
        if (pending is Slice pf) Append(pf);
        if (slices.Count == 1 && slices[0].N == h) return first;
        return Compose(slices, imgs, w, total);
    }

    // MARK: Analysis

    public Analysis? Analyze(PixelImage image)
    {
        int w = image.Width, h = image.Height;
        if (w <= 0 || h <= 0) return null;
        // Fewer, wider bins average more pixels per column, which suppresses per-frame capture noise so the
        // correct shift scores distinctly low on real screenshots.
        int bins = Math.Min(w, 96);
        return new Analysis { W = w, H = h, Bins = bins, Sig = image.GrayRowSignature(bins) };
    }

    // MARK: Matching

    /// Columns used for matching: the rightmost ~4% is skipped (overlay scroll bars live there).
    private static int UsableBins(Analysis a) => Math.Max(1, a.Bins - Math.Max(1, a.Bins * 4 / 100));

    /// Mean absolute difference between row `rs` of the source signature and row `rd` of the destination,
    /// over the given set of column (bin) indices, subsampled by `step`.
    private static double RowDiff(byte[] ps, byte[] pd, int rs, int rd, int bins, int[] cols, int step)
    {
        int so = rs * bins, d0 = rd * bins;
        int sum = 0, n = 0;
        for (int k = 0; k < cols.Length; k += step) { int c = cols[k]; sum += Math.Abs(ps[so + c] - pd[d0 + c]); n++; }
        return (double)sum / Math.Max(n, 1);
    }

    /// Columns (bin indices) that actually change between the two frames — the scrolling content. A column
    /// that is (near) identical at zero shift is static chrome (a sidebar/toolbar) or an empty margin, and is
    /// excluded so that a region which scrolls in only part of its width still aligns. Unlike per-row column
    /// trimming this keeps the whitespace of a sparse page (that whitespace still differs frame-to-frame as
    /// text scrolls through it), so a mostly-white document is not mistaken for a static view.
    private static int[] ActiveColumns(Analysis a, Analysis b)
    {
        int bins = a.Bins, used = UsableBins(a), h = a.H;
        int rowStep = Math.Max(1, h / 200);
        var colDiff = new double[used];
        double max = 0;
        for (int c = 0; c < used; c++)
        {
            long s = 0; int n = 0;
            for (int r = 0; r < h; r += rowStep) { s += Math.Abs(a.Sig[r * bins + c] - b.Sig[r * bins + c]); n++; }
            double d = (double)s / Math.Max(n, 1);
            colDiff[c] = d;
            if (d > max) max = d;
        }
        double thr = Math.Max(2.0, max * 0.2);
        var list = new List<int>(used);
        for (int c = 0; c < used; c++) if (colDiff[c] >= thr) list.Add(c);
        return list.ToArray();
    }

    /// Vertical span [r0, r1) of rows that actually change between the two frames — the moving content box.
    /// The complementary leading/trailing rows are a static TOP band (toolbar/title) or BOTTOM band
    /// (status bar) that stays put while the middle scrolls. This is the row-wise analogue of
    /// <see cref="ActiveColumns"/>; together they bound Snagit's "content box" on all four sides. It is used
    /// to feed phase correlation only the moving region, so the FFT peak is not diluted by large static
    /// chrome. (Composition still relies on the header/footer band + pending mechanism, which these bounds
    /// never contradict.)
    private static (int r0, int r1) ActiveRows(Analysis a, Analysis b, int[] cols)
    {
        int bins = a.Bins, h = a.H;
        if (cols.Length == 0) return (0, h);
        int colStep = Math.Max(1, cols.Length / 48);
        var rowChanges = new bool[h];
        for (int r = 0; r < h; r++)
        {
            long s = 0; int n = 0;
            int o = r * bins;
            for (int k = 0; k < cols.Length; k += colStep) { s += Math.Abs(a.Sig[o + cols[k]] - b.Sig[o + cols[k]]); n++; }
            rowChanges[r] = (double)s / Math.Max(n, 1) >= 2.0;
        }
        int r0 = 0;
        while (r0 < h && !rowChanges[r0]) r0++;
        int r1 = h;
        while (r1 > r0 && !rowChanges[r1 - 1]) r1--;
        if (r1 - r0 < Math.Max(8, h / 8)) return (0, h);   // too little moving content detected: trust nothing
        return (r0, r1);
    }

    /// Fraction of content-box rows [r0,r1) that differ (beyond capture noise) between the two frames at zero
    /// shift, measured over the scrolling columns. Near 0 means the frames are the same view with at most a
    /// localized change (hover highlight); a real scroll pushes this high because almost every row changes.
    private static double DifferingRowFraction(Analysis a, Analysis b, int[] cols, int r0, int r1)
    {
        if (cols.Length == 0 || r1 <= r0) return 0;
        int bins = a.Bins, binStep = Math.Max(1, cols.Length / 32);
        const double tol = 4.0;
        int diff = 0, total = 0;
        for (int r = r0; r < r1; r++)
        {
            if (RowDiff(a.Sig, b.Sig, r, r, bins, cols, binStep) > tol) diff++;
            total++;
        }
        return total == 0 ? 0 : (double)diff / total;
    }

    private static double TrimmedMean(List<double> d, double keep = 0.75)
    {
        if (d.Count == 0) return double.PositiveInfinity;
        var sorted = new List<double>(d);
        sorted.Sort();
        int n = Math.Max(1, (int)(sorted.Count * keep));
        double sum = 0;
        for (int i = 0; i < n; i++) sum += sorted[i];
        return sum / n;
    }

    private static List<double> RowDiffs(Analysis src, Analysis dst, int dy, int[] cols, int rowStep = 1, int binStep = 1, int rowStart = 0)
    {
        int bins = dst.Bins;
        var outList = new List<double>();
        int r = rowStart;
        while (r < dst.H - dy)
        {
            outList.Add(RowDiff(src.Sig, dst.Sig, r + dy, r, bins, cols, binStep));
            r += rowStep;
        }
        return outList;
    }

    /// Header/footer bands of the overlap that don't match at this shift.
    public static (int hdr, int ftr) Bands(List<double> d, double rowTol, int maxHeader, int maxFooter)
    {
        bool IsRun(int i) => i + 2 < d.Count && d[i] > rowTol && d[i + 1] > rowTol && d[i + 2] > rowTol;
        int hdr = 0;
        int hLimit = Math.Min(maxHeader, d.Count / 2);
        int i = 0;
        while (i < hLimit)
        {
            if (IsRun(i)) { hdr = Math.Min(i + 3, d.Count); i += 1; while (hdr < d.Count && d[hdr] > rowTol) hdr += 1; }
            else i += 1;
        }
        int ftr = 0;
        int fStart = Math.Max(hdr, d.Count - Math.Min(maxFooter, d.Count / 2));
        int j = fStart;
        while (j < d.Count - 2) { if (IsRun(j)) { ftr = d.Count - j; break; } j += 1; }
        const int pad = 4;
        if (hdr > 0) hdr = Math.Min(hdr + pad, d.Count);
        if (ftr > 0) ftr = Math.Min(ftr + pad, d.Count - hdr);
        return (hdr, ftr);
    }

    private Relation Relate(Analysis a, Analysis b, bool canTrimFooter)
    {
        int h = a.H;
        var cols = ActiveColumns(a, b);
        // Almost nothing changed between the two frames: same content (a static view, just capture noise).
        if (cols.Length < Math.Max(4, UsableBins(a) / 8))
            return new Relation(RelationKind.Identical, 0, 0);

        // Skip a static TOP band (a fixed toolbar/URL bar) when scoring: included, it both matches at zero
        // shift (hiding a real scroll) and swamps the header trim at the correct shift, so a large fixed top
        // menu made every frame look unmatched and got appended whole ("repeated screenshots").
        int rowStart = ActiveRows(a, b, cols).r0;

        // Quality of the zero-shift alignment (no scrolling at all), over the scrolling columns only.
        double score0 = TrimmedMean(RowDiffs(a, b, 0, cols, 2, 2, rowStart), 0.9);
        if (score0 <= IdenticalThreshold)
            return new Relation(RelationKind.Identical, 0, 0);

        // A localized change — a hover/selection highlight recoloring part of an otherwise unchanged view —
        // is NOT a scroll. Measured over the FULL height, only a small fraction of rows differ at zero shift,
        // whereas any real scroll (even a sparse, mostly-white page, where whitespace still matches) displaces
        // content across most of the height. Without this, such a frame finds no valid shift and was appended
        // whole, duplicating the image below. Dropping it (Identical) is correct.
        if (DifferingRowFraction(a, b, cols, 0, h) < 0.15)
            return new Relation(RelationKind.Identical, 0, 0);

        int minOv = Math.Max(16, (int)(h * MinOverlapFraction));
        var m = BestShift(a, b, minOv, cols);
        if (m != null)
        {
            // If sliding the frame down doesn't align it meaningfully better than leaving it in place, the
            // content didn't really scroll (just per-frame noise) — drop it instead of duplicating a screen.
            if (score0 <= m.Value.score + IdenticalThreshold)
                return new Relation(RelationKind.Identical, 0, 0);
            return new Relation(RelationKind.Shifted, m.Value.dy, canTrimFooter ? m.Value.ftr : 0);
        }
        if (BestShift(b, a, minOv, cols) != null)
            return new Relation(RelationKind.ScrolledUp, 0, 0);
        return new Relation(RelationKind.Unmatched, 0, 0);
    }

    public (int dy, int ftr, double score)? BestShift(Analysis src, Analysis dst, int minOv) =>
        BestShift(src, dst, minOv, ActiveColumns(src, dst));

    /// Phase-correlation estimate of the vertical scroll (in rows) from `src` to `dst`, computed over the
    /// moving content box only — the scrolling columns (<see cref="ActiveColumns"/>) intersected with the
    /// scrolling rows (<see cref="ActiveRows"/>), so large static chrome on any of the four sides does not
    /// dilute the FFT peak. Returns the best shift magnitude with its confidence, plus a disambiguating
    /// ALTERNATIVE shift (Snagit's `DetectTranslationWithAlternative`) for periodic/repeating content.
    public (int dy, double response, int altDy, double altResponse) PhaseGuess(Analysis src, Analysis dst, int[] cols)
    {
        int ac = cols.Length;
        if (src.H <= 1 || ac == 0) return (0, 0, 0, 0);
        var (r0, r1) = ActiveRows(src, dst, cols);
        int rh = r1 - r0;
        if (rh <= 1) return (0, 0, 0, 0);
        int bs = src.Bins, bd = dst.Bins;
        var fa = new float[rh * ac];
        var fb = new float[rh * ac];
        for (int y = 0; y < rh; y++)
        {
            int oa = (y + r0) * bs, ob = (y + r0) * bd, o = y * ac;
            for (int k = 0; k < ac; k++) { fa[o + k] = src.Sig[oa + cols[k]]; fb[o + k] = dst.Sig[ob + cols[k]]; }
        }
        return PhaseCorrelation.DetectVerticalScrollWithAlternative(fa, fb, rh, ac);
    }

    public (int dy, int ftr, double score)? BestShift(Analysis src, Analysis dst, int minOv, int[] cols)
    {
        int h = dst.H;
        int maxDy = h - minOv;
        if (maxDy < 1 || cols.Length == 0) return null;
        int bins = dst.Bins;
        const double rowTol = 4.0;
        // Exclude a static top band from scoring (see Relate): the row-difference scan starts below it.
        int rowStart = ActiveRows(src, dst, cols).r0;

        (int ftr, double score)? Verify(int dy)
        {
            var d = RowDiffs(src, dst, dy, cols, 1, 1, rowStart);
            var (hdr, ftr) = Bands(d, rowTol, h / 3, h / 5);
            int coreCount = d.Count - ftr - hdr;
            // Reject tiny cores: a trustworthy match keeps most of the overlap after band trimming. Without
            // this, a large-dy candidate (small overlap) whose few rows align by chance on noisy content
            // scores artificially low and beats the real, smaller shift.
            if (coreCount < minOv || coreCount < d.Count * 3 / 5) return null;
            var core = d.GetRange(hdr, coreCount);
            return (ftr, TrimmedMean(core, 0.9));
        }

        // Phase-correlation estimate (FFT) — Snagit's technique. On clean content it agrees with the coarse
        // scan; on noisy/sparse/partial-width content, where the scan's correct candidate can be buried or
        // its score sits between the relative and absolute limits, this surfaces the right dy with a
        // confidence that lets us trust it. A few neighbouring shifts are probed (signature is downsampled).
        var (pdy, presp, altDy, altResp) = PhaseGuess(src, dst, cols);
        var phaseDys = new List<int>();
        void AddPhaseBand(int center)
        {
            for (int d0 = Math.Max(1, center - 2); d0 <= Math.Min(maxDy, center + 2); d0++)
                if (!phaseDys.Contains(d0)) phaseDys.Add(d0);
        }
        (int dy, int ftr, double score)? phaseBest = null;
        if (pdy >= 1 && presp >= PhaseConfidence)
        {
            AddPhaseBand(pdy);
            // Probe the alternative candidate too (periodic content): its true pixels may align better than
            // the nominally-stronger primary peak.
            if (altDy >= 1 && altResp >= PhaseConfidence) AddPhaseBand(altDy);
            double bs = double.PositiveInfinity;
            foreach (var d0 in phaseDys)
            {
                var vp = Verify(d0);
                if (vp != null && vp.Value.score < bs) { bs = vp.Value.score; phaseBest = (d0, vp.Value.ftr, vp.Value.score); }
            }
            // Fast path: a confident phase shift that already aligns the rows well (absolute match) is
            // trusted without the O(maxDy·H) coarse scan — faster on large frames.
            if (phaseBest != null && phaseBest.Value.score <= MatchThreshold)
                return phaseBest;
        }

        int rowStep = Math.Max(2, h / 160), binStep = Math.Max(1, cols.Length / 32);
        var coarse = new List<(int dy, double score)>(maxDy);
        var buf = new List<double>(h / rowStep + 1);
        for (int dy = 1; dy <= maxDy; dy++)
        {
            buf.Clear();
            int r = rowStart;
            while (r < h - dy)
            {
                buf.Add(RowDiff(src.Sig, dst.Sig, r + dy, r, bins, cols, binStep));
                r += rowStep;
            }
            coarse.Add((dy, TrimmedMean(buf, 0.7)));
        }
        coarse.Sort((x, y) => x.score != y.score ? x.score.CompareTo(y.score) : x.dy.CompareTo(y.dy));
        // Typical mismatch level: the median coarse score. The correct shift is a strong outlier below it,
        // so we can accept a match on noisy real content even when its absolute score exceeds MatchThreshold.
        double baseline = coarse[coarse.Count / 2].score;
        double relLimit = baseline * RelativeMatchRatio;

        (int dy, int ftr, double score)? best = null;
        double bestEff = double.PositiveInfinity;

        // Evaluate the phase candidates first, then the best coarse candidates.
        var candidates = new List<(int dy, bool phase)>();
        foreach (var d0 in phaseDys) candidates.Add((d0, true));
        int take = Math.Min(16, coarse.Count);
        for (int ci = 0; ci < take; ci++)
            if (!phaseDys.Contains(coarse[ci].dy)) candidates.Add((coarse[ci].dy, false));

        foreach (var (dy, phase) in candidates)
        {
            var v = Verify(dy);
            if (v == null) continue;
            double score = v.Value.score;
            bool accept = score <= MatchThreshold
                          || (score <= relLimit && score <= baseline - MatchThreshold)
                          // A confident phase-correlation shift that is clearly better than the typical
                          // mismatch is trusted even if its absolute score stays above MatchThreshold.
                          || (phase && score <= baseline - MatchThreshold);
            if (!accept) continue;
            // Prefer the lowest score; among near-ties, prefer a phase-confirmed shift.
            double eff = score - (phase ? 0.05 : 0.0);
            if (eff < bestEff - 0.001) { best = (dy, v.Value.ftr, score); bestEff = eff; }
        }
        return best;
    }

    // MARK: Composition

    private PixelImage? Compose(List<Slice> slices, List<PixelImage> images, int width, int height)
    {
        if (height <= 0) return null;
        var outImg = new PixelImage(width, height);
        int offset = 0;
        foreach (var s in slices)
        {
            if (s.N <= 0) continue;
            var src = images[s.Frame];
            // Copy rows [s.Y, s.Y+s.N) of the source frame to output rows [offset, offset+s.N).
            Array.Copy(src.Rgba, s.Y * width * 4, outImg.Rgba, offset * width * 4, s.N * width * 4);
            offset += s.N;
        }
        return outImg;
    }
}
