using System.Globalization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Inquadra.Core;
using Inquadra.Core.Editor;

namespace Inquadra.App;

/// Draws a Document (original image + annotations) onto a WPF DrawingContext in image-pixel space
/// (1 unit = 1 pixel, top-left origin). The same code backs the live canvas and the exporter.
public static class DocumentRenderer
{
    private static readonly Typeface Face = new(new FontFamily("Segoe UI"), FontStyles.Normal, FontWeights.Medium, FontStretches.Normal);
    private static readonly Dictionary<string, BitmapSource> BlurCache = new();

    /// Call once at startup so annotation bounds match on-screen text metrics.
    public static void InstallTextMeasurer()
    {
        EditorGeometry.TextBoxSize = (text, fontSize) =>
        {
            var ft = Make(string.IsNullOrEmpty(text) ? "M" : text, fontSize, Colors.Black);
            return new SizeD(Math.Ceiling(ft.WidthIncludingTrailingWhitespace) + EditorGeometry.TextPadding * 2,
                             Math.Ceiling(ft.Height) + EditorGeometry.TextPadding * 2);
        };
    }

    private static FormattedText Make(string s, double fontSize, Color color) =>
        new(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, Face, fontSize, new SolidColorBrush(color), 1.0);

    public static Color ToColor(RgbaColor c) =>
        Color.FromArgb((byte)Math.Round(Math.Clamp(c.A, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.R, 0, 1) * 255),
                       (byte)Math.Round(Math.Clamp(c.G, 0, 1) * 255), (byte)Math.Round(Math.Clamp(c.B, 0, 1) * 255));

    private static SolidColorBrush Brush(RgbaColor c) { var b = new SolidColorBrush(ToColor(c)); b.Freeze(); return b; }

    public static void DrawDocument(DrawingContext dc, BitmapSource original, PixelImage originalPixels,
        IReadOnlyList<Annotation> annotations, Guid? skipId = null)
    {
        dc.DrawImage(original, new Rect(0, 0, original.PixelWidth, original.PixelHeight));
        foreach (var a in annotations)
        {
            if (skipId is Guid g && a.Id == g) continue;
            DrawAnnotation(dc, a, originalPixels);
        }
    }

    private static void DrawAnnotation(DrawingContext dc, Annotation a, PixelImage original)
    {
        var color = ToColor(a.Color);
        switch (a.Kind)
        {
            case AnnotationKind.Line:
            {
                var pen = new Pen(Brush(a.Color), a.StrokeWidth) { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round };
                dc.DrawLine(pen, P(a.Start), P(a.End));
                break;
            }
            case AnnotationKind.Arrow:
                DrawArrow(dc, a);
                break;
            case AnnotationKind.Rectangle:
            case AnnotationKind.Ellipse:
            {
                var r = EditorGeometry.RectFrom(a.Start, a.End);
                var rect = R(r);
                Brush? fill = a.Filled ? Brush(a.Color.WithAlpha(0.3 * a.Color.A)) : null;
                var pen = new Pen(Brush(a.Color), a.StrokeWidth) { LineJoin = PenLineJoin.Miter };
                if (a.Kind == AnnotationKind.Rectangle) dc.DrawRectangle(fill, pen, rect);
                else dc.DrawEllipse(fill, pen, new Point(rect.X + rect.Width / 2, rect.Y + rect.Height / 2), rect.Width / 2, rect.Height / 2);
                break;
            }
            case AnnotationKind.Highlight:
            {
                // WPF has no multiply blend; a translucent marker colour approximates it.
                var hl = a.Color.WithAlpha(Math.Min(a.Color.A, 0.4));
                if (a.IsFreehand())
                {
                    var pen = new Pen(Brush(hl), EditorGeometry.HighlightWidth(a.StrokeWidth))
                    { StartLineCap = PenLineCap.Round, EndLineCap = PenLineCap.Round, LineJoin = PenLineJoin.Round };
                    var geo = new StreamGeometry();
                    using (var ctx = geo.Open())
                    {
                        ctx.BeginFigure(P(a.Points[0]), false, false);
                        for (int i = 1; i < a.Points.Count; i++) ctx.LineTo(P(a.Points[i]), true, true);
                    }
                    geo.Freeze();
                    dc.DrawGeometry(null, pen, geo);
                }
                else dc.DrawRectangle(Brush(hl), null, R(EditorGeometry.RectFrom(a.Start, a.End)));
                break;
            }
            case AnnotationKind.Blur:
                DrawBlur(dc, a, original);
                break;
            case AnnotationKind.Text:
                DrawText(dc, a);
                break;
            case AnnotationKind.Step:
                DrawStep(dc, a);
                break;
        }
    }

    private static void DrawArrow(DrawingContext dc, Annotation a)
    {
        double dx = a.End.X - a.Start.X, dy = a.End.Y - a.Start.Y;
        double len = Math.Sqrt(dx * dx + dy * dy);
        if (len <= 0.5) return;
        double ux = dx / len, uy = dy / len;
        double head = Math.Min(EditorGeometry.ArrowHeadLength(a.StrokeWidth), len);
        double halfW = head * 0.45;
        var baseP = new PointD(a.End.X - ux * head, a.End.Y - uy * head);
        var pen = new Pen(Brush(a.Color), a.StrokeWidth) { StartLineCap = PenLineCap.Flat, EndLineCap = PenLineCap.Flat };
        dc.DrawLine(pen, P(a.Start), new Point(baseP.X + ux, baseP.Y + uy));
        var geo = new StreamGeometry();
        using (var ctx = geo.Open())
        {
            ctx.BeginFigure(P(a.End), true, true);
            ctx.LineTo(new Point(baseP.X - uy * halfW, baseP.Y + ux * halfW), true, true);
            ctx.LineTo(new Point(baseP.X + uy * halfW, baseP.Y - ux * halfW), true, true);
        }
        geo.Freeze();
        dc.DrawGeometry(Brush(a.Color), null, geo);
    }

    private static void DrawText(DrawingContext dc, Annotation a)
    {
        var box = a.Bounds();
        if (a.TextBackground)
        {
            var bg = a.Color.Luminance > 0.6 ? new RgbaColor(0, 0, 0, 0.75) : new RgbaColor(1, 1, 1, 0.88);
            dc.DrawRoundedRectangle(Brush(bg), null, R(box), 4, 4);
        }
        var ft = Make(a.Text, a.FontSize, ToColor(a.Color));
        dc.DrawText(ft, new Point(box.MinX + EditorGeometry.TextPadding, box.MinY + EditorGeometry.TextPadding));
    }

    private static void DrawStep(DrawingContext dc, Annotation a)
    {
        double r = EditorGeometry.StepRadius(a.StrokeWidth);
        var center = P(a.Start);
        dc.DrawEllipse(Brush(a.Color), null, center, r, r);
        var ring = new Pen(new SolidColorBrush(Color.FromArgb(230, 255, 255, 255)), Math.Max(1.5, r * 0.08));
        dc.DrawEllipse(null, ring, center, r * (1 - 0.08), r * (1 - 0.08));
        string label = a.Number.ToString(CultureInfo.InvariantCulture);
        double fs = r * (label.Length > 1 ? 0.95 : 1.15);
        var fg = a.Color.Luminance > 0.6 ? Colors.Black : Colors.White;
        var ft = Make(label, fs, fg);
        dc.DrawText(ft, new Point(center.X - ft.Width / 2, center.Y - ft.Height / 2));
    }

    private static void DrawBlur(DrawingContext dc, Annotation a, PixelImage original)
    {
        var full = new RectD(0, 0, original.Width, original.Height);
        var r = EditorGeometry.RectFrom(a.Start, a.End).Integral().Intersection(full);
        if (r.IsNull || r.Width < 1 || r.Height < 1) return;
        int x = (int)r.MinX, y = (int)r.MinY, w = (int)r.Width, h = (int)r.Height;
        string key = $"{x},{y},{w},{h},{a.BlurMode},{a.BlurAmount}";
        if (!BlurCache.TryGetValue(key, out var bmp))
        {
            var region = original.Crop(x, y, w, h);
            var blurred = a.BlurMode == BlurMode.Pixelate
                ? Pixelate(region, (int)Math.Max(2, a.BlurAmount))
                : BoxBlur(region, (int)Math.Max(1, a.BlurAmount));
            bmp = ImageBridge.ToBitmapSource(blurred);
            if (BlurCache.Count > 64) BlurCache.Clear();
            BlurCache[key] = bmp;
        }
        dc.DrawImage(bmp, new Rect(x, y, w, h));
    }

    // MARK: pixel operations for blur/pixelate

    private static PixelImage Pixelate(PixelImage img, int block)
    {
        var o = new byte[img.Rgba.Length];
        for (int by = 0; by < img.Height; by += block)
            for (int bx = 0; bx < img.Width; bx += block)
            {
                long r = 0, g = 0, b = 0; int n = 0;
                int ex = Math.Min(bx + block, img.Width), ey = Math.Min(by + block, img.Height);
                for (int yy = by; yy < ey; yy++)
                    for (int xx = bx; xx < ex; xx++)
                    {
                        int p = (yy * img.Width + xx) * 4;
                        r += img.Rgba[p]; g += img.Rgba[p + 1]; b += img.Rgba[p + 2]; n++;
                    }
                byte ar = (byte)(r / n), ag = (byte)(g / n), ab = (byte)(b / n);
                for (int yy = by; yy < ey; yy++)
                    for (int xx = bx; xx < ex; xx++)
                    {
                        int p = (yy * img.Width + xx) * 4;
                        o[p] = ar; o[p + 1] = ag; o[p + 2] = ab; o[p + 3] = 255;
                    }
            }
        return new PixelImage(img.Width, img.Height, o);
    }

    private static PixelImage BoxBlur(PixelImage img, int radius)
    {
        // Two box passes approximate a Gaussian. Separable (horizontal then vertical).
        var tmp = BoxPass(img.Rgba, img.Width, img.Height, radius, true);
        var v1 = BoxPass(tmp, img.Width, img.Height, radius, false);
        var h2 = BoxPass(v1, img.Width, img.Height, radius, true);
        var v2 = BoxPass(h2, img.Width, img.Height, radius, false);
        return new PixelImage(img.Width, img.Height, v2);
    }

    private static byte[] BoxPass(byte[] src, int w, int h, int radius, bool horizontal)
    {
        var dst = new byte[src.Length];
        int window = radius * 2 + 1;
        if (horizontal)
        {
            for (int y = 0; y < h; y++)
                for (int x = 0; x < w; x++)
                {
                    long r = 0, g = 0, b = 0; int n = 0;
                    for (int k = -radius; k <= radius; k++)
                    {
                        int sx = Math.Clamp(x + k, 0, w - 1);
                        int p = (y * w + sx) * 4;
                        r += src[p]; g += src[p + 1]; b += src[p + 2]; n++;
                    }
                    int o = (y * w + x) * 4;
                    dst[o] = (byte)(r / n); dst[o + 1] = (byte)(g / n); dst[o + 2] = (byte)(b / n); dst[o + 3] = 255;
                }
        }
        else
        {
            for (int x = 0; x < w; x++)
                for (int y = 0; y < h; y++)
                {
                    long r = 0, g = 0, b = 0; int n = 0;
                    for (int k = -radius; k <= radius; k++)
                    {
                        int sy = Math.Clamp(y + k, 0, h - 1);
                        int p = (sy * w + x) * 4;
                        r += src[p]; g += src[p + 1]; b += src[p + 2]; n++;
                    }
                    int o = (y * w + x) * 4;
                    dst[o] = (byte)(r / n); dst[o + 1] = (byte)(g / n); dst[o + 2] = (byte)(b / n); dst[o + 3] = 255;
                }
        }
        _ = window;
        return dst;
    }

    /// Flattens original + annotations into a new bitmap at pixel size, applying the crop. Used by export,
    /// clipboard, thumbnail and library saves.
    public static BitmapSource Render(BitmapSource original, PixelImage originalPixels, Document document)
    {
        var outRect = document.OutputRect;
        int w = Math.Max(1, (int)outRect.Width), h = Math.Max(1, (int)outRect.Height);
        var dv = new DrawingVisual();
        using (var dc = dv.RenderOpen())
        {
            dc.PushTransform(new TranslateTransform(-outRect.MinX, -outRect.MinY));
            DrawDocument(dc, original, originalPixels, document.Annotations);
            dc.Pop();
        }
        var rtb = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
        rtb.Render(dv);
        rtb.Freeze();
        return rtb;
    }

    private static Point P(PointD p) => new(p.X, p.Y);
    private static Rect R(RectD r) => new(r.MinX, r.MinY, Math.Max(0, r.Width), Math.Max(0, r.Height));
}
