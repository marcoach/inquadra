using Inquadra.Core;
using Xunit;

namespace Inquadra.Tests;

/// Validates the FFT phase-correlation translation detector (the technique Snagit uses in its native
/// PhaseCorrelationTranslationDetector) independently of the stitching pipeline.
public class PhaseCorrelationTests
{
    // Structured grayscale content: horizontal bands with sparse marks, deterministic per seed.
    static float[] Content(int w, int h, Rng g)
    {
        var px = new float[w * h];
        for (int i = 0; i < px.Length; i++) px[i] = 255;
        for (int y = 0; y < h; y++)
        {
            if (y % 13 != 0) continue;
            int x = 8;
            while (x < w - 10)
            {
                int ww = 6 + (int)(g.Next() % 24);
                float shade = 20 + g.Next() % 120;
                for (int xx = x; xx < Math.Min(x + ww, w); xx++) px[y * w + xx] = shade;
                x += ww + 4 + (int)(g.Next() % 10);
            }
        }
        return px;
    }

    static float[] Window(float[] src, int w, int srcH, int y0, int h)
    {
        var d = new float[w * h];
        Array.Copy(src, y0 * w, d, 0, w * h);
        return d;
    }

    static float[] AddNoise(float[] src, Rng g, int amp)
    {
        var d = (float[])src.Clone();
        for (int i = 0; i < d.Length; i++)
            d[i] = Math.Clamp(d[i] + (int)(g.Next() % (uint)(2 * amp + 1)) - amp, 0, 255);
        return d;
    }

    [Theory]
    [InlineData(37)]
    [InlineData(64)]
    [InlineData(120)]
    public void DetectsKnownShiftExactly(int step)
    {
        int w = 80, h = 256, src = h + step + 8;
        var g = new Rng(0xC0FFEE);
        var content = Content(w, src, g);
        var a = Window(content, w, src, 0, h);
        var b = Window(content, w, src, step, h);
        var (dy, resp) = PhaseCorrelation.DetectVerticalScroll(a, b, h, w);
        Assert.True(Math.Abs(dy - step) <= 1, $"dy {dy} vs step {step}");
        Assert.True(resp > 0.1, $"response {resp} too low for a clean match");
    }

    [Fact]
    public void DetectsShiftUnderHeavyNoise()
    {
        int w = 80, h = 256, step = 53, src = h + step + 8;
        var g = new Rng(0x5EED99);
        var content = Content(w, src, g);
        var a = AddNoise(Window(content, w, src, 0, h), g, 10);
        var b = AddNoise(Window(content, w, src, step, h), g, 10);
        var (dy, resp) = PhaseCorrelation.DetectVerticalScroll(a, b, h, w);
        Assert.True(Math.Abs(dy - step) <= 2, $"dy {dy} vs step {step} (resp {resp})");
    }

    [Fact]
    public void DetectsShiftOnMostlyWhiteSparsePage()
    {
        int w = 96, h = 256, step = 44, src = h + step + 8;
        var g = new Rng(0xB1A0C);
        // very sparse: a mark line only every 18 px
        var px = new float[w * src];
        for (int i = 0; i < px.Length; i++) px[i] = 255;
        // Non-periodic line spacing (real documents are not perfectly periodic, which would alias the shift).
        var sp = new Rng(0x7733);
        for (int y = 0; y < src; y += 12 + (int)(sp.Next() % 10))
            for (int x = 10 + (int)(sp.Next() % 5); x < w - 10; x += 6 + (int)(sp.Next() % 4))
                px[y * w + Math.Min(x, w - 1)] = 40;
        var a = AddNoise(Window(px, w, src, 0, h), g, 3);
        var b = AddNoise(Window(px, w, src, step, h), g, 3);
        var (dy, resp) = PhaseCorrelation.DetectVerticalScroll(a, b, h, w);
        Assert.True(Math.Abs(dy - step) <= 2, $"dy {dy} vs step {step} (resp {resp})");
    }

    [Fact]
    public void IdenticalFramesReportZeroShiftHighConfidence()
    {
        int w = 80, h = 256;
        var g = new Rng(0x1234);
        var a = Content(w, h, g);
        var (dy, resp) = PhaseCorrelation.DetectVerticalScroll(a, (float[])a.Clone(), h, w);
        Assert.Equal(0, dy);
        Assert.True(resp > 0.5, $"identical frames should be high confidence, got {resp}");
    }

    [Fact]
    public void SurfacesAlternativeCandidateOnPeriodicContent()
    {
        int w = 80, h = 256, period = 40, step = 24, src = h + step + 8;
        // Strictly periodic rows: one band pattern tiled every `period` rows. The correlation surface then
        // has several comparable peaks (at step, step±period, …), so a single winner is unreliable — the
        // detector must surface a real second candidate for the caller to verify against the pixels. This is
        // Snagit's DetectTranslationWithAlternative case (repeating tables/lists).
        var g = new Rng(0x9E1D0);
        var proto = new float[w * period];
        for (int i = 0; i < proto.Length; i++) proto[i] = 255;
        for (int y = 2; y < period; y += 7)
        {
            int x = 6;
            while (x < w - 8)
            {
                int ww = 5 + (int)(g.Next() % 10);
                float sh = 30 + g.Next() % 100;
                for (int xx = x; xx < Math.Min(x + ww, w); xx++) proto[y * w + xx] = sh;
                x += ww + 5;
            }
        }
        var px = new float[w * src];
        for (int y = 0; y < src; y++) Array.Copy(proto, (y % period) * w, px, y * w, w);
        var a = Window(px, w, src, 0, h);
        var b = Window(px, w, src, step, h);
        var (dy, resp, altDy, altResp) = PhaseCorrelation.DetectVerticalScrollWithAlternative(a, b, h, w);
        Assert.True(altResp > 0.3, $"expected a strong alternative on periodic content, altResp {altResp}");
        Assert.True(Math.Abs(altDy - dy) >= 5, $"alternative {altDy} should be well separated from primary {dy}");
    }

    [Fact]
    public void UnrelatedFramesReportLowConfidence()
    {
        int w = 80, h = 256;
        var ga = new Rng(0xAAAA);
        var gb = new Rng(0xBBBB);
        var a = Content(w, h, ga);
        var b = Content(w, h, gb);   // independent content, no shared shift
        var (_, resp) = PhaseCorrelation.DetectVerticalScroll(a, b, h, w);
        Assert.True(resp < 0.3, $"unrelated frames should be low confidence, got {resp}");
    }
}
