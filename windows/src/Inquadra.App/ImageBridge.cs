using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Inquadra.Core;

namespace Inquadra.App;

/// Converts between the pure PixelImage buffer and WPF BitmapSource, and encodes/decodes image files.
public static class ImageBridge
{
    public static BitmapSource ToBitmapSource(PixelImage img)
    {
        int stride = img.Width * 4;
        var bgra = new byte[img.Rgba.Length];
        for (int i = 0; i < img.Rgba.Length; i += 4)
        {
            bgra[i] = img.Rgba[i + 2];      // B
            bgra[i + 1] = img.Rgba[i + 1];  // G
            bgra[i + 2] = img.Rgba[i];      // R
            bgra[i + 3] = img.Rgba[i + 3];  // A
        }
        var bmp = BitmapSource.Create(img.Width, img.Height, 96, 96, PixelFormats.Bgra32, null, bgra, stride);
        bmp.Freeze();
        return bmp;
    }

    public static PixelImage ToPixelImage(BitmapSource src)
    {
        var fmt = new FormatConvertedBitmap(src, PixelFormats.Bgra32, null, 0);
        int w = fmt.PixelWidth, h = fmt.PixelHeight, stride = w * 4;
        var bgra = new byte[h * stride];
        fmt.CopyPixels(bgra, stride, 0);
        var rgba = new byte[bgra.Length];
        for (int i = 0; i < bgra.Length; i += 4)
        {
            rgba[i] = bgra[i + 2];      // R
            rgba[i + 1] = bgra[i + 1];  // G
            rgba[i + 2] = bgra[i];      // B
            rgba[i + 3] = bgra[i + 3];  // A
        }
        return new PixelImage(w, h, rgba);
    }

    public static byte[] Encode(BitmapSource img, ExportFormat format, double jpegQuality = 0.9)
    {
        switch (format)
        {
            case ExportFormat.Png:
            {
                var enc = new PngBitmapEncoder();
                enc.Frames.Add(BitmapFrame.Create(img));
                using var ms = new MemoryStream();
                enc.Save(ms);
                return ms.ToArray();
            }
            case ExportFormat.Jpeg:
                return EncodeJpeg(Flatten(img), (int)Math.Round(Math.Clamp(jpegQuality, 0, 1) * 100));
            case ExportFormat.Pdf:
                return PdfWriter.FromImage(Flatten(img));
            default:
                throw new ArgumentOutOfRangeException(nameof(format));
        }
    }

    public static byte[] EncodeJpeg(BitmapSource img, int quality)
    {
        var enc = new JpegBitmapEncoder { QualityLevel = Math.Clamp(quality, 1, 100) };
        enc.Frames.Add(BitmapFrame.Create(img));
        using var ms = new MemoryStream();
        enc.Save(ms);
        return ms.ToArray();
    }

    /// Flattens any transparency onto opaque white (JPEG/PDF have no alpha).
    public static BitmapSource Flatten(BitmapSource img)
    {
        var dv = new DrawingVisual();
        using (var dc = dv.RenderOpen())
        {
            dc.DrawRectangle(Brushes.White, null, new Rect(0, 0, img.PixelWidth, img.PixelHeight));
            dc.DrawImage(img, new Rect(0, 0, img.PixelWidth, img.PixelHeight));
        }
        var rtb = new RenderTargetBitmap(img.PixelWidth, img.PixelHeight, 96, 96, PixelFormats.Pbgra32);
        rtb.Render(dv);
        rtb.Freeze();
        return rtb;
    }

    public static void WriteFile(BitmapSource img, ExportFormat format, string path, double jpegQuality = 0.9)
        => File.WriteAllBytes(path, Encode(img, format, jpegQuality));

    public static BitmapSource? LoadFile(string path)
    {
        try
        {
            using var fs = File.OpenRead(path);
            var dec = BitmapDecoder.Create(fs, BitmapCreateOptions.PreservePixelFormat, BitmapCacheOption.OnLoad);
            var frame = dec.Frames[0];
            frame.Freeze();
            return frame;
        }
        catch { return null; }
    }

    public static BitmapSource Thumbnail(BitmapSource src, int maxPixel)
    {
        double scale = Math.Min(1.0, (double)maxPixel / Math.Max(src.PixelWidth, src.PixelHeight));
        if (scale >= 1.0) { return src; }
        var tb = new TransformedBitmap(src, new ScaleTransform(scale, scale));
        tb.Freeze();
        return tb;
    }

    public static void CopyToClipboard(BitmapSource img)
    {
        var data = new DataObject();
        data.SetImage(img);
        using var ms = new MemoryStream(Encode(img, ExportFormat.Png));
        data.SetData("PNG", ms);
        try { Clipboard.SetDataObject(data, true); }
        catch { try { Clipboard.SetImage(img); } catch { /* clipboard busy */ } }
    }
}
