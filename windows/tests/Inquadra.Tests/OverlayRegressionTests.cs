using Inquadra.Core;
using Xunit;

namespace Inquadra.Tests;

/// Regression: real apps show a translucent header (differs every frame) and an overlay scroll bar near the
/// bottom while scrolling. Frames must still match and the bar must not be copied into every seam.
public class OverlayRegressionTests
{
    static byte[] MakeContent(int width, int height, Rng g)
    {
        var px = new byte[width * height];
        Array.Fill(px, (byte)255);
        for (int row = 0; row < height / 40; row++)
        {
            byte bas = row % 2 == 0 ? (byte)245 : (byte)255;
            for (int y = row * 40; y < row * 40 + 40; y++)
                for (int x = 0; x < width; x++) px[y * width + x] = bas;
            int xx = 20;
            while (xx < width - 40)
            {
                int w = (int)(g.Next() % 25) + 6;              // 6...30
                byte shade = (byte)(g.Next() % 101 + 20);      // 20...120
                for (int y = row * 40 + 12; y < row * 40 + 28; y++)
                    for (int x2 = xx; x2 < Math.Min(xx + w, width); x2++) px[y * width + x2] = shade;
                xx += w + (int)(g.Next() % 17) + 4;            // 4...20
            }
        }
        return px;
    }

    static PixelImage GrayImage(byte[] px, int width, int height)
    {
        var rgba = new byte[width * height * 4];
        for (int i = 0; i < px.Length; i++)
        {
            int o = i * 4;
            rgba[o] = rgba[o + 1] = rgba[o + 2] = px[i];
            rgba[o + 3] = 255;
        }
        return new PixelImage(width, height, rgba);
    }

    [Fact]
    public void TranslucentHeaderAndOverlayBar()
    {
        int Wd = 400, Hd = 3000, FH = 600, header = 50;
        var g = new Rng(0xA17C0DE);
        var content = MakeContent(Wd, Hd, g);
        var frames = new List<PixelImage>();
        int y = 0;
        var steps = new[] { 44, 31, 82, 139, 56, 125, 200, 90 };
        for (int i = 0; i <= steps.Length; i++)
        {
            var f = new byte[FH * Wd];
            Array.Copy(content, y * Wd, f, 0, FH * Wd);
            for (int r = 0; r < header; r++)
                for (int x = 0; x < Wd; x++) f[r * Wd + x] = (byte)(g.Next() % 31 + 200);  // 200...230
            if (i > 0 && i < steps.Length)
                for (int r = FH - 34; r < FH - 12; r++)
                    for (int x = 6; x < Wd - 30; x++) f[r * Wd + x] = 90;
            frames.Add(GrayImage(f, Wd, FH));
            if (i < steps.Length) y += steps[i];
        }
        var outImg = new OverlapStitcher().Stitch(frames);
        Assert.NotNull(outImg);
        int expected = FH + steps.Sum();
        Assert.True(Math.Abs(outImg!.Height - expected) < 60, $"height {outImg.Height} vs expected ~{expected}");

        int barRows = 0;
        for (int r = 0; r < outImg.Height - 40; r++)
        {
            int dark = 0;
            for (int x = 6; x < Wd - 30; x++)
                if (outImg.Rgba[(r * Wd + x) * 4] == 90) dark++;
            if (dark > (Wd - 36) * 9 / 10) barRows++;
        }
        Assert.Equal(0, barRows);
    }

    static PixelImage GrayImageNoisy(byte[] px, int width, int height, Rng g, int amp)
    {
        var rgba = new byte[width * height * 4];
        for (int i = 0; i < px.Length; i++)
        {
            int n = (int)(g.Next() % (uint)(2 * amp + 1)) - amp;
            int v = Math.Clamp(px[i] + n, 0, 255);
            int o = i * 4;
            rgba[o] = rgba[o + 1] = rgba[o + 2] = (byte)v;
            rgba[o + 3] = 255;
        }
        return new PixelImage(width, height, rgba);
    }

    /// Real screenshots differ slightly every frame (subpixel text, caret, compression). With per-frame noise
    /// across the whole body the correct shift scores above the absolute match threshold; the stitcher must
    /// still align the frames instead of appending each one whole ("multiplied screens").
    [Fact]
    public void NoisyBodyStillStitches()
    {
        int Wd = 220, Hd = 2400, FH = 240;
        var g = new Rng(0x5EED42);
        var content = MakeContent(Wd, Hd, g);
        var frames = new List<PixelImage>();
        var steps = new[] { 48, 36, 60, 52, 44, 58, 40 };
        int y = 0;
        for (int i = 0; i <= steps.Length; i++)
        {
            var f = new byte[FH * Wd];
            Array.Copy(content, y * Wd, f, 0, FH * Wd);
            frames.Add(GrayImageNoisy(f, Wd, FH, g, 6));   // +/-6 per-pixel noise, fresh each frame
            if (i < steps.Length) y += steps[i];
        }
        var outImg = new OverlapStitcher().Stitch(frames);
        Assert.NotNull(outImg);
        int expected = FH + steps.Sum();
        // Must NOT append frames whole ("multiplied screens" ~ frames.Count * FH).
        Assert.True(outImg!.Height < expected + FH, $"frames were appended whole: height {outImg.Height}");
        Assert.True(Math.Abs(outImg.Height - expected) < FH / 2, $"height {outImg.Height} vs expected ~{expected}");
    }

    /// A mostly-white page (a document or file list) with sparse text, scrolling across its full width. The
    /// white background matches at every shift, so naive per-row column trimming would call every frame
    /// "identical" and keep only the first screenshot. The stitcher must still detect the scroll.
    [Fact]
    public void SparseWhitePageScrolls()
    {
        int Wd = 300, Hd = 2400, FH = 300;
        var g = new Rng(0xB1A0C);
        var page = new byte[Wd * Hd];
        Array.Fill(page, (byte)255);                                   // white background
        for (int line = 0; line * 14 < Hd; line++)                     // a text line every 14 px (document density)
        {
            int y = line * 14 + 4;
            if (y >= Hd) break;
            int x = 16;
            // a row of "words" across most of the width
            while (x < Wd - 30)
            {
                int w = 12 + (int)(g.Next() % 40);
                byte shade = (byte)(30 + g.Next() % 70);
                for (int yy = y; yy < Math.Min(y + 6, Hd); yy++)
                    for (int xx = x; xx < Math.Min(x + w, Wd - 10); xx++) page[yy * Wd + xx] = shade;
                x += w + 6 + (int)(g.Next() % 14);
            }
        }
        var frames = new List<PixelImage>();
        var steps = new[] { 40, 32, 48, 36, 44, 38 };
        int yy2 = 0;
        for (int i = 0; i <= steps.Length; i++)
        {
            var f = new byte[FH * Wd];
            Array.Copy(page, yy2 * Wd, f, 0, FH * Wd);
            frames.Add(GrayImageNoisy(f, Wd, FH, g, 3));
            if (i < steps.Length) yy2 += steps[i];
        }
        var outImg = new OverlapStitcher().Stitch(frames);
        Assert.NotNull(outImg);
        int expected = FH + steps.Sum();
        Assert.True(outImg!.Height > FH + 20, $"only the first frame was kept: height {outImg.Height}");
        Assert.True(Math.Abs(outImg.Height - expected) < FH / 2, $"height {outImg.Height} vs expected ~{expected}");
    }

    /// Only part of the captured width scrolls: a window with a static left sidebar and a static top toolbar
    /// beside a scrolling list (e.g. File Explorer). Matching must ignore the static columns and still align
    /// the scrolling area, otherwise every frame is appended whole.
    [Fact]
    public void PartialWidthScrollWithStaticSidebar()
    {
        int Wd = 240, Hd = 2400, FH = 240, sidebarW = 70, topH = 24;
        var g = new Rng(0x5A1DEB);
        var doc = MakeContent(Wd, Hd, g);               // the scrolling list (full width source)
        var sidebar = MakeContent(Wd, FH, g);           // fixed, identical every frame
        var toolbar = MakeContent(Wd, topH, g);         // fixed top band every frame
        var frames = new List<PixelImage>();
        var steps = new[] { 46, 38, 58, 50, 42, 54 };
        int y = 0;
        for (int i = 0; i <= steps.Length; i++)
        {
            var f = new byte[FH * Wd];
            Array.Copy(doc, y * Wd, f, 0, FH * Wd);                       // scrolling content
            for (int r = 0; r < FH; r++)                                   // paste static sidebar (left columns)
                for (int x = 0; x < sidebarW; x++) f[r * Wd + x] = sidebar[r * Wd + x];
            for (int r = 0; r < topH; r++)                                 // paste static toolbar (top rows)
                for (int x = 0; x < Wd; x++) f[r * Wd + x] = toolbar[r * Wd + x];
            frames.Add(GrayImageNoisy(f, Wd, FH, g, 4));
            if (i < steps.Length) y += steps[i];
        }
        var outImg = new OverlapStitcher().Stitch(frames);
        Assert.NotNull(outImg);
        int expected = FH + steps.Sum();
        Assert.True(outImg!.Height < expected + FH, $"static sidebar blocked matching: height {outImg.Height}");
        Assert.True(Math.Abs(outImg.Height - expected) < FH / 2, $"height {outImg.Height} vs expected ~{expected}");
    }

    /// Phase correlation must lock onto the MOVING content box even when large static chrome — a tall top
    /// toolbar and a bottom status bar — fills most of the frame. Fed the full height, the identical bands
    /// dominate the cross-power spectrum and peak at zero shift; ActiveRows trims them to the scrolling
    /// band so the real scroll amount is recovered. This is the vertical half of Snagit's 4-side content-box
    /// detection (ActiveColumns is the horizontal half).
    [Fact]
    public void PhaseGuessIgnoresLargeStaticTopAndBottomBands()
    {
        int Wd = 200, Hd = 2000, FH = 600, topH = 220, botH = 180, step = 120;
        var g = new Rng(0x4B0DED);
        var doc = MakeContent(Wd, Hd, g);
        var topBand = MakeContent(Wd, topH, g);        // fixed, identical in both frames
        var botBand = MakeContent(Wd, botH, g);
        byte[] Frame(int y0)
        {
            var f = new byte[FH * Wd];
            Array.Copy(doc, y0 * Wd, f, 0, FH * Wd);
            for (int r = 0; r < topH; r++) for (int x = 0; x < Wd; x++) f[r * Wd + x] = topBand[r * Wd + x];
            for (int r = 0; r < botH; r++) for (int x = 0; x < Wd; x++) f[(FH - botH + r) * Wd + x] = botBand[r * Wd + x];
            return f;
        }
        var st = new OverlapStitcher();
        var a = st.Analyze(GrayImage(Frame(0), Wd, FH))!;
        var b = st.Analyze(GrayImage(Frame(step), Wd, FH))!;
        var cols = new int[a.Bins];
        for (int i = 0; i < cols.Length; i++) cols[i] = i;
        var (dy, resp, _, _) = st.PhaseGuess(a, b, cols);
        Assert.True(Math.Abs(dy - step) <= 3, $"dy {dy} vs step {step} (resp {resp}) — static bands not trimmed");
        Assert.True(resp > 0.1, $"response {resp} too low for a clean moving box");
    }

    /// The reported bug: capturing a browser region that includes the fixed top toolbar/URL bar. The toolbar
    /// stays put while the page body scrolls. Matching must stitch the moving body and NOT append every frame
    /// whole (which "repeats all the screenshots"). The static top band is a large fraction of the frame here.
    [Theory]
    [InlineData(96)]
    [InlineData(160)]
    [InlineData(240)]
    public void ScrollWithFixedTopMenuStitches(int topH)
    {
        int Wd = 420, Hd = 3000, FH = 640;
        var g = new Rng(0x111 + (uint)topH);
        var doc = MakeContent(Wd, Hd, g);
        var menu = MakeContent(Wd, topH, g);     // fixed top toolbar/URL bar, identical every frame
        var frames = new List<PixelImage>();
        var steps = new[] { 52, 44, 63, 48, 57, 50 };
        int y = 0;
        for (int i = 0; i <= steps.Length; i++)
        {
            var f = new byte[FH * Wd];
            Array.Copy(doc, y * Wd, f, 0, FH * Wd);                  // scrolling page body
            for (int r = 0; r < topH; r++)                           // overwrite the fixed top band
                for (int x = 0; x < Wd; x++) f[r * Wd + x] = menu[r * Wd + x];
            frames.Add(GrayImageNoisy(f, Wd, FH, g, 4));
            if (i < steps.Length) y += steps[i];
        }
        var outImg = new OverlapStitcher().Stitch(frames);
        Assert.NotNull(outImg);
        int expected = FH + steps.Sum();
        Assert.True(outImg!.Height < expected + FH, $"topH {topH}: frames appended whole (repeated screenshots): height {outImg.Height} vs ~{expected}");
        Assert.True(Math.Abs(outImg.Height - expected) < FH / 2, $"topH {topH}: height {outImg.Height} vs expected ~{expected}");
    }

    /// The reported bug: during an area/region capture the view does not scroll, but a hover/selection
    /// highlight recolours a row band (the mouse moving over list items). Those frames are not identical, yet
    /// no scroll happened — the stitcher must drop them, not append each whole frame below (duplicating the
    /// image). Output must stay one frame tall.
    [Fact]
    public void HoverHighlightIsNotScrolledAndAppended()
    {
        int Wd = 400, FH = 500, bandH = 40;
        var g = new Rng(0x404F12);
        var basePx = MakeContent(Wd, FH, g);
        var frames = new List<PixelImage> { GrayImage(basePx, Wd, FH) };   // frame 0: no highlight
        // Same view, a highlight band at a different row each time (mouse hovering different items).
        foreach (var top in new[] { 120, 220, 320, 400, 160 })
        {
            var f = (byte[])basePx.Clone();
            for (int r = top; r < Math.Min(top + bandH, FH); r++)
                for (int x = 0; x < Wd; x++) f[r * Wd + x] = (byte)Math.Min(255, f[r * Wd + x] + 70);
            frames.Add(GrayImage(f, Wd, FH));
        }
        var outImg = new OverlapStitcher().Stitch(frames);
        Assert.NotNull(outImg);
        Assert.True(outImg!.Height <= FH + bandH, $"hover highlights were appended as scrolls: height {outImg.Height} vs ~{FH}");
    }
}
