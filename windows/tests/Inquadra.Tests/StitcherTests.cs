using Inquadra.Core;
using Xunit;

namespace Inquadra.Tests;

public class StitcherTests
{
    const int W = 400, H = 600, TOTAL = 3000;

    static List<PixelImage> Windows(Pix src, int[] ys, int h, Pix? header = null, Pix? footer = null)
    {
        var outList = new List<PixelImage>();
        foreach (var y in ys)
        {
            var f = src.Rows(y, h);
            if (header != null) f.Paint(0, header.H, header);
            if (footer != null) f.Paint(h - footer.H, footer.H, footer);
            outList.Add(f.Image());
        }
        return outList;
    }

    static void AssertEqual(PixelImage? outImg, Pix expected)
    {
        Assert.NotNull(outImg);
        Assert.Equal(expected.W, outImg!.Width);
        Assert.Equal(expected.H, outImg.Height);
        Assert.True(Pix.Read(outImg).SameBytes(expected), "pixels differ");
    }

    [Fact]
    public void EmptyAndSingle()
    {
        var s = new OverlapStitcher();
        Assert.Null(s.Stitch(new List<PixelImage>()));
        var img = Pix.Tall(50, 80, 1).Image();
        var outImg = s.Stitch(new List<PixelImage> { img });
        Assert.Equal(50, outImg!.Width);
        Assert.Equal(80, outImg.Height);
    }

    [Fact]
    public void EvenSteps()
    {
        var src = Pix.Tall(W, TOTAL, 7);
        var ys = Range(0, TOTAL - H, 200);
        AssertEqual(new OverlapStitcher().Stitch(Windows(src, ys, H)), src);
    }

    [Fact]
    public void UnevenStepsTextLike()
    {
        var src = Pix.Tall(W, TOTAL, 11, textLike: true);
        var ys = new[] { 0, 150, 450, 500, 920, 930, 1400, 1700, 2000, 2150, 2400 };
        AssertEqual(new OverlapStitcher().Stitch(Windows(src, ys, H)), src.Rows(0, 2400 + H));
    }

    [Fact]
    public void RepeatedIdenticalFrame()
    {
        var src = Pix.Tall(W, TOTAL, 13);
        var ys = new[] { 0, 200, 200, 200, 500, 500, 900 };
        AssertEqual(new OverlapStitcher().Stitch(Windows(src, ys, H)), src.Rows(0, 900 + H));
    }

    [Fact]
    public void StickyHeader()
    {
        var src = Pix.Tall(W, TOTAL, 17);
        var header = Pix.Tall(W, 40, 99);
        var ys = new[] { 0, 120, 300, 700, 1000, 1100, 1500 };
        var expected = src.Rows(0, 1500 + H);
        expected.Paint(0, 40, header);
        AssertEqual(new OverlapStitcher().Stitch(Windows(src, ys, H, header: header)), expected);
    }

    [Fact]
    public void StickyHeaderAndFooter()
    {
        var src = Pix.Tall(W, TOTAL, 19, textLike: true);
        var header = Pix.Tall(W, 40, 5);
        var footer = Pix.Tall(W, 30, 6);
        var ys = new[] { 0, 100, 250, 600, 900, 1300 };
        var expected = src.Rows(0, 1300 + H);
        expected.Paint(0, 40, header);
        expected.Paint(expected.H - 30, 30, footer);
        AssertEqual(new OverlapStitcher().Stitch(Windows(src, ys, H, header: header, footer: footer)), expected);
    }

    [Fact]
    public void ScrollBackUpIsSkipped()
    {
        var src = Pix.Tall(W, TOTAL, 23);
        var ys = new[] { 0, 300, 600, 250, 900, 1200 };
        AssertEqual(new OverlapStitcher().Stitch(Windows(src, ys, H)), src.Rows(0, 1200 + H));
    }

    [Fact]
    public void FallbackAppendsWholeFrameWithoutOverlap()
    {
        var src = Pix.Tall(W, TOTAL, 29);
        var ys = new[] { 0, 1000, 1300 };
        var wins = Windows(src, ys, H);
        var outImg = new OverlapStitcher().Stitch(wins);
        Assert.Equal(H + H + 300, outImg!.Height);
        var full = Pix.Read(outImg);
        Assert.True(full.D.AsSpan(0, H * W * 4).SequenceEqual(src.Rows(0, H).D));
        Assert.True(full.D.AsSpan(H * W * 4).SequenceEqual(src.Rows(1000, 900).D));
    }

    [Fact]
    public void MismatchedFrameSkipped()
    {
        var src = Pix.Tall(W, TOTAL, 31);
        var wins = Windows(src, new[] { 0, 200, 400 }, H);
        wins.Insert(2, src.Rows(0, 300).Image());
        AssertEqual(new OverlapStitcher().Stitch(wins), src.Rows(0, 400 + H));
    }

    [Fact]
    public void MaxHeightClamp()
    {
        var s = new OverlapStitcher { MaxOutputHeight = 1500 };
        var src = Pix.Tall(W, TOTAL, 37);
        var ys = Range(0, TOTAL - H, 200);
        AssertEqual(s.Stitch(Windows(src, ys, H)), src.Rows(0, 1500));
    }

    [Fact]
    public void Performance60Frames()
    {
        int w = 2000, h = 1500;
        var src = Pix.Tall(w, h + 59 * 100, 41, textLike: true);
        var ys = new int[60];
        for (int i = 0; i < 60; i++) ys[i] = i * 100;
        var wins = Windows(src, ys, h);
        var t0 = DateTime.UtcNow;
        var outImg = new OverlapStitcher().Stitch(wins);
        var dt = (DateTime.UtcNow - t0).TotalSeconds;
        Assert.Equal(h + 59 * 100, outImg!.Height);
        Assert.True(dt < 30, $"stitch too slow: {dt}s");
    }

    static int[] Range(int from, int through, int by)
    {
        var list = new List<int>();
        for (int v = from; v <= through; v += by) list.Add(v);
        return list.ToArray();
    }
}
