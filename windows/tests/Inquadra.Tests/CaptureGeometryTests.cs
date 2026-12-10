using Inquadra.Core;
using Xunit;

namespace Inquadra.Tests;

public class CaptureGeometryTests
{
    [Fact]
    public void NormalizedRectAnyDirection()
    {
        var r = new RectD(10, 20, 30, 40);
        Assert.Equal(r, CaptureGeometry.NormalizedRect(new PointD(10, 20), new PointD(40, 60)));
        Assert.Equal(r, CaptureGeometry.NormalizedRect(new PointD(40, 60), new PointD(10, 20)));
        Assert.Equal(r, CaptureGeometry.NormalizedRect(new PointD(40, 20), new PointD(10, 60)));
        Assert.Equal(SizeD.Zero, CaptureGeometry.NormalizedRect(PointD.Zero, PointD.Zero).Size);
    }

    [Fact]
    public void MonitorLocalRectTopLeft()
    {
        // Monitor to the right and lower on the virtual desktop; local coords are plain subtraction (no Y flip).
        var monitor = new RectD(1440, 200, 1920, 1080);
        var local = CaptureGeometry.MonitorLocalRect(new RectD(1540, 300, 400, 300), monitor);
        Assert.Equal(new RectD(100, 100, 400, 300), local);
    }

    [Fact]
    public void PixelRectRetinaScale()
    {
        var monitor = new RectD(0, 0, 1440, 900);
        var p = CaptureGeometry.PixelRect(new RectD(10, 50, 100, 50), monitor, 2);
        Assert.Equal(new RectD(20, 100, 200, 100), p);
    }

    [Fact]
    public void PixelRectClampedAndEmpty()
    {
        var monitor = new RectD(0, 0, 100, 100);
        var p = CaptureGeometry.PixelRect(new RectD(50, 50, 200, 200), monitor, 2);
        Assert.Equal(new RectD(100, 100, 100, 100), p);
        Assert.Null(CaptureGeometry.PixelRect(new RectD(500, 500, 10, 10), monitor, 2));
    }

    [Fact]
    public void SizeLabelAndHitTest()
    {
        Assert.Equal("201×100 px", CaptureGeometry.SizeLabel(new SizeD(100.5, 50), 2));
        var frames = new List<RectD> { new(0, 0, 50, 50), new(0, 0, 200, 200) };
        Assert.Equal(0, CaptureGeometry.FirstIndex(new PointD(10, 10), frames));
        Assert.Equal(1, CaptureGeometry.FirstIndex(new PointD(100, 100), frames));
        Assert.Null(CaptureGeometry.FirstIndex(new PointD(300, 300), frames));
    }
}

public class FrameDedupeTests
{
    static PixelImage GrayImage(byte gray, bool stripe = false)
    {
        int w = 200, h = 300;
        var rgba = new byte[w * h * 4];
        for (int y = 0; y < h; y++)
            for (int x = 0; x < w; x++)
            {
                int o = (y * w + x) * 4;
                byte v = (stripe && y >= 100 && y < 160) ? (byte)0 : gray;
                rgba[o] = rgba[o + 1] = rgba[o + 2] = v;
                rgba[o + 3] = 255;
            }
        return new PixelImage(w, h, rgba);
    }

    [Fact]
    public void IdenticalFrames()
    {
        var a = FrameDedupe.Signature(GrayImage(200))!;
        var b = FrameDedupe.Signature(GrayImage(200))!;
        Assert.Equal(FrameDedupe.Side * FrameDedupe.Side, a.Length);
        Assert.True(FrameDedupe.AreIdentical(a, b));
    }

    [Fact]
    public void DifferentFrames()
    {
        var a = FrameDedupe.Signature(GrayImage(200))!;
        Assert.False(FrameDedupe.AreIdentical(a, FrameDedupe.Signature(GrayImage(200, stripe: true))!));
        Assert.False(FrameDedupe.AreIdentical(a, FrameDedupe.Signature(GrayImage(100))!));
    }

    [Fact]
    public void MismatchedOrEmpty()
    {
        Assert.False(FrameDedupe.AreIdentical(Array.Empty<byte>(), Array.Empty<byte>()));
        Assert.False(FrameDedupe.AreIdentical(new byte[] { 1, 2 }, new byte[] { 1 }));
        Assert.True(FrameDedupe.AreIdentical(new byte[] { 1, 2, 3 }, new byte[] { 1, 2, 3 }, 0));
    }
}
