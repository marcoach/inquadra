namespace Inquadra.Core;

/// A plain RGBA8888 image buffer, row-major, top-down (row 0 is the top). Platform independent so the
/// stitcher and dedupe can run headlessly. 4 bytes per pixel: R,G,B,A.
public sealed class PixelImage
{
    public int Width { get; }
    public int Height { get; }
    public byte[] Rgba { get; }   // length Width*Height*4

    public PixelImage(int width, int height, byte[] rgba)
    {
        if (rgba.Length != width * height * 4)
            throw new ArgumentException($"rgba length {rgba.Length} != {width}x{height}x4");
        Width = width; Height = height; Rgba = rgba;
    }

    public PixelImage(int width, int height) : this(width, height, new byte[width * height * 4]) { }

    /// Copies `count` rows starting at `y` into a new image (same width).
    public PixelImage Rows(int y, int count)
    {
        var d = new byte[Width * count * 4];
        Array.Copy(Rgba, y * Width * 4, d, 0, Width * count * 4);
        return new PixelImage(Width, count, d);
    }

    /// Crops a sub-rectangle (integer pixels, must be inside the image).
    public PixelImage Crop(int x, int y, int w, int h)
    {
        var d = new byte[w * h * 4];
        for (int row = 0; row < h; row++)
            Array.Copy(Rgba, ((y + row) * Width + x) * 4, d, row * w * 4, w * 4);
        return new PixelImage(w, h, d);
    }

    /// Rec.601 luma of a pixel, 0..255.
    public byte Luma(int x, int y)
    {
        int o = (y * Width + x) * 4;
        return (byte)Math.Round(0.299 * Rgba[o] + 0.587 * Rgba[o + 1] + 0.114 * Rgba[o + 2]);
    }

    /// Area-averaged grayscale downsample to `dw`x`dh` bytes (row-major). Box filter per output cell.
    public byte[] GrayDownsample(int dw, int dh)
    {
        var outBuf = new byte[dw * dh];
        for (int oy = 0; oy < dh; oy++)
        {
            int sy0 = (int)((long)oy * Height / dh);
            int sy1 = (int)((long)(oy + 1) * Height / dh);
            if (sy1 <= sy0) sy1 = sy0 + 1;
            if (sy1 > Height) sy1 = Height;
            for (int ox = 0; ox < dw; ox++)
            {
                int sx0 = (int)((long)ox * Width / dw);
                int sx1 = (int)((long)(ox + 1) * Width / dw);
                if (sx1 <= sx0) sx1 = sx0 + 1;
                if (sx1 > Width) sx1 = Width;
                double sum = 0; int n = 0;
                for (int sy = sy0; sy < sy1; sy++)
                    for (int sx = sx0; sx < sx1; sx++)
                    {
                        int o = (sy * Width + sx) * 4;
                        sum += 0.299 * Rgba[o] + 0.587 * Rgba[o + 1] + 0.114 * Rgba[o + 2];
                        n++;
                    }
                outBuf[oy * dw + ox] = (byte)Math.Round(sum / Math.Max(1, n));
            }
        }
        return outBuf;
    }

    /// Grayscale downsample keeping full height, horizontally box-averaging each row to `bins` samples.
    public byte[] GrayRowSignature(int bins)
    {
        var outBuf = new byte[Height * bins];
        for (int y = 0; y < Height; y++)
        {
            int rowBase = y * Width * 4;
            for (int k = 0; k < bins; k++)
            {
                int sx0 = (int)((long)k * Width / bins);
                int sx1 = (int)((long)(k + 1) * Width / bins);
                if (sx1 <= sx0) sx1 = sx0 + 1;
                if (sx1 > Width) sx1 = Width;
                double sum = 0; int n = 0;
                for (int sx = sx0; sx < sx1; sx++)
                {
                    int o = rowBase + sx * 4;
                    sum += 0.299 * Rgba[o] + 0.587 * Rgba[o + 1] + 0.114 * Rgba[o + 2];
                    n++;
                }
                outBuf[y * bins + k] = (byte)Math.Round(sum / Math.Max(1, n));
            }
        }
        return outBuf;
    }
}
