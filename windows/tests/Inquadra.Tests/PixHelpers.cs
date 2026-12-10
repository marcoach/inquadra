using Inquadra.Core;

namespace Inquadra.Tests;

/// Deterministic LCG, byte-for-byte equivalent to the Swift test RNG.
public struct Rng
{
    public ulong S;
    public Rng(ulong s) { S = s; }
    public ulong Next()
    {
        unchecked { S = S * 6364136223846793005UL + 1442695040888963407UL; }
        return S >> 33;
    }
}

/// RGBA opaque byte buffer, row-major top-down. Mirrors the Swift `Pix` test helper exactly, including the
/// order of RNG draws (Swift `&&` short-circuits, so non-text-like runs skip the band/blank draws).
public sealed class Pix
{
    public int W, H;
    public byte[] D;
    public Pix(int w, int h, byte[] d) { W = w; H = h; D = d; }

    public static Pix Tall(int w, int h, ulong seed, bool textLike = false)
    {
        var r = new Rng(seed);
        var d = new byte[w * h * 4];
        Array.Fill(d, (byte)255);
        int y = 0;
        while (y < h)
        {
            int band = textLike ? (int)(r.Next() % 14) + 6 : 1;
            bool blank = textLike && r.Next() % 3 == 0;
            for (int yy = y; yy < Math.Min(h, y + band); yy++)
            {
                if (blank) continue;
                byte tint = (byte)(r.Next() % 256);
                for (int x = 0; x < w; x++)
                {
                    int o = (yy * w + x) * 4;
                    bool on = !textLike || (x / 7) % 3 != 0;
                    d[o] = on ? (byte)(r.Next() % 256) : (byte)255;
                    d[o + 1] = on ? tint : (byte)255;
                    d[o + 2] = on ? (byte)(r.Next() % 256) : (byte)255;
                    d[o + 3] = 255;
                }
            }
            y += band;
        }
        return new Pix(w, h, d);
    }

    public Pix Rows(int y, int n)
    {
        var sub = new byte[W * n * 4];
        Array.Copy(D, y * W * 4, sub, 0, W * n * 4);
        return new Pix(W, n, sub);
    }

    public void Paint(int y, int n, Pix src)
    {
        Array.Copy(src.D, 0, D, y * W * 4, n * W * 4);
    }

    public PixelImage Image() => new(W, H, (byte[])D.Clone());

    public static Pix Read(PixelImage img) => new(img.Width, img.Height, (byte[])img.Rgba.Clone());

    public bool SameBytes(Pix o) => W == o.W && H == o.H && D.AsSpan().SequenceEqual(o.D);
}
