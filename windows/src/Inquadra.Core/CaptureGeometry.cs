namespace Inquadra.Core;

/// Pure geometry helpers for selection and capture. Windows uses a TOP-LEFT origin throughout, so there
/// are none of the macOS AppKit Y-flips here — coordinates are virtual-desktop device-independent points
/// with (0,0) at the top-left of the primary monitor.
public static class CaptureGeometry
{
    /// Rect spanned by two drag points, regardless of drag direction.
    public static RectD NormalizedRect(PointD a, PointD b) => RectD.FromPoints(a, b);

    /// Global rect -> monitor-local rect in points (top-left origin within the monitor).
    public static RectD MonitorLocalRect(RectD global, RectD monitorBounds) =>
        new(global.MinX - monitorBounds.MinX, global.MinY - monitorBounds.MinY, global.Width, global.Height);

    /// Global rect -> integral pixel rect within the monitor (top-left origin), clamped. Null if empty.
    public static RectD? PixelRect(RectD global, RectD monitorBounds, double scale)
    {
        var local = MonitorLocalRect(global, monitorBounds);
        double x0 = Math.Max(0, Math.Round(local.MinX * scale));
        double y0 = Math.Max(0, Math.Round(local.MinY * scale));
        double x1 = Math.Min(Math.Round(monitorBounds.Width * scale), Math.Round(local.MaxX * scale));
        double y1 = Math.Min(Math.Round(monitorBounds.Height * scale), Math.Round(local.MaxY * scale));
        if (x1 <= x0 || y1 <= y0) return null;
        return new RectD(x0, y0, x1 - x0, y1 - y0);
    }

    /// Text for the live size label, in pixels.
    public static string SizeLabel(SizeD pointSize, double scale) =>
        $"{(int)Math.Round(pointSize.Width * scale)}×{(int)Math.Round(pointSize.Height * scale)} px";

    /// Index of the first frame (front-to-back order) containing the point.
    public static int? FirstIndex(PointD p, IReadOnlyList<RectD> frames)
    {
        for (int i = 0; i < frames.Count; i++)
            if (frames[i].Contains(p)) return i;
        return null;
    }
}

/// Cheap frame comparison for the scrolling capture.
public static class FrameDedupe
{
    public const int Side = 64;

    /// Downsampled grayscale signature (Side x Side bytes).
    public static byte[]? Signature(PixelImage image)
    {
        if (image.Width <= 0 || image.Height <= 0) return null;
        return image.GrayDownsample(Side, Side);
    }

    /// True when the mean absolute difference between two signatures is within tolerance.
    public static bool AreIdentical(byte[] a, byte[] b, double meanTolerance = 0.2)
    {
        if (a.Length != b.Length || a.Length == 0) return false;
        long sum = 0;
        for (int i = 0; i < a.Length; i++) sum += Math.Abs(a[i] - b[i]);
        return (double)sum / a.Length <= meanTolerance;
    }
}
