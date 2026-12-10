namespace Inquadra.Core.Editor;

public enum Handle { TopLeft, Top, TopRight, Right, BottomRight, Bottom, BottomLeft, Left, LineStart, LineEnd }

public static class EditorGeometry
{
    public const double TextPadding = 5;

    public static double StepRadius(double strokeWidth) => 10 + strokeWidth * 2;
    public static double HighlightWidth(double strokeWidth) => Math.Max(10, strokeWidth * 4);
    public static double ArrowHeadLength(double strokeWidth) => Math.Max(12, strokeWidth * 4.5);

    /// Text box size (including padding). Overridden by the WPF app with a real measurer; the default is a
    /// heuristic that keeps the pure logic deterministic and testable without a graphics stack.
    public static Func<string, double, SizeD> TextBoxSize { get; set; } = DefaultTextBoxSize;

    public static SizeD DefaultTextBoxSize(string text, double fontSize)
    {
        var s = string.IsNullOrEmpty(text) ? "M" : text;
        var lines = s.Split('\n');
        int maxLen = lines.Max(l => l.Length);
        double w = Math.Ceiling(maxLen * fontSize * 0.6);
        double h = Math.Ceiling(lines.Length * fontSize * 1.3);
        return new SizeD(w + TextPadding * 2, h + TextPadding * 2);
    }

    public static RectD RectFrom(PointD a, PointD b) => RectD.FromPoints(a, b);

    public static double DistanceToSegment(PointD p, PointD a, PointD b)
    {
        double dx = b.X - a.X, dy = b.Y - a.Y;
        double len2 = dx * dx + dy * dy;
        if (len2 == 0) return p.Hypot(a);
        double t = Math.Max(0, Math.Min(1, ((p.X - a.X) * dx + (p.Y - a.Y) * dy) / len2));
        return p.Hypot(new PointD(a.X + t * dx, a.Y + t * dy));
    }

    public static IReadOnlyList<(Handle, PointD)> HandlePoints(RectD rect) => new (Handle, PointD)[]
    {
        (Handle.TopLeft, new PointD(rect.MinX, rect.MinY)), (Handle.Top, new PointD(rect.MidX, rect.MinY)),
        (Handle.TopRight, new PointD(rect.MaxX, rect.MinY)), (Handle.Right, new PointD(rect.MaxX, rect.MidY)),
        (Handle.BottomRight, new PointD(rect.MaxX, rect.MaxY)), (Handle.Bottom, new PointD(rect.MidX, rect.MaxY)),
        (Handle.BottomLeft, new PointD(rect.MinX, rect.MaxY)), (Handle.Left, new PointD(rect.MinX, rect.MidY)),
    };

    public static Handle? HandleHit(IReadOnlyList<(Handle h, PointD p)> handles, PointD p, double radius)
    {
        (Handle h, double d)? best = null;
        foreach (var (h, hp) in handles)
        {
            double d = p.Hypot(hp);
            if (d <= radius && (best == null || d < best.Value.d)) best = (h, d);
        }
        return best?.h;
    }

    /// Moves the dragged edge(s) of `rect` to `p`; result normalised (dragging past the opposite edge flips).
    public static RectD ResizedRect(RectD rect, Handle handle, PointD p)
    {
        double l = rect.MinX, r = rect.MaxX, t = rect.MinY, b = rect.MaxY;
        switch (handle)
        {
            case Handle.TopLeft: l = p.X; t = p.Y; break;
            case Handle.Top: t = p.Y; break;
            case Handle.TopRight: r = p.X; t = p.Y; break;
            case Handle.Right: r = p.X; break;
            case Handle.BottomRight: r = p.X; b = p.Y; break;
            case Handle.Bottom: b = p.Y; break;
            case Handle.BottomLeft: l = p.X; b = p.Y; break;
            case Handle.Left: l = p.X; break;
            case Handle.LineStart: case Handle.LineEnd: break;
        }
        return new RectD(Math.Min(l, r), Math.Min(t, b), Math.Abs(r - l), Math.Abs(b - t));
    }
}

public static class AnnotationGeometry
{
    public static bool IsRectLike(this Annotation a) => a.Kind switch
    {
        AnnotationKind.Rectangle or AnnotationKind.Ellipse or AnnotationKind.Blur => true,
        AnnotationKind.Highlight => a.Points.Count < 2,
        _ => false,
    };

    public static bool IsLineLike(this Annotation a) => a.Kind is AnnotationKind.Arrow or AnnotationKind.Line;
    public static bool IsFreehand(this Annotation a) => a.Kind == AnnotationKind.Highlight && a.Points.Count >= 2;

    /// Bounding box in image pixel coordinates (not including stroke thickness).
    public static RectD Bounds(this Annotation a)
    {
        switch (a.Kind)
        {
            case AnnotationKind.Arrow:
            case AnnotationKind.Line:
            case AnnotationKind.Rectangle:
            case AnnotationKind.Ellipse:
            case AnnotationKind.Blur:
                return EditorGeometry.RectFrom(a.Start, a.End);
            case AnnotationKind.Highlight:
                if (a.Points.Count >= 2)
                {
                    double minX = double.PositiveInfinity, minY = double.PositiveInfinity;
                    double maxX = double.NegativeInfinity, maxY = double.NegativeInfinity;
                    foreach (var p in a.Points)
                    {
                        minX = Math.Min(minX, p.X); minY = Math.Min(minY, p.Y);
                        maxX = Math.Max(maxX, p.X); maxY = Math.Max(maxY, p.Y);
                    }
                    return new RectD(minX, minY, maxX - minX, maxY - minY);
                }
                return EditorGeometry.RectFrom(a.Start, a.End);
            case AnnotationKind.Text:
                var sz = EditorGeometry.TextBoxSize(a.Text, a.FontSize);
                return new RectD(a.Start.X, a.Start.Y, sz.Width, sz.Height);
            case AnnotationKind.Step:
                double r = EditorGeometry.StepRadius(a.StrokeWidth);
                return new RectD(a.Start.X - r, a.Start.Y - r, 2 * r, 2 * r);
            default:
                return RectD.Zero;
        }
    }

    public static Annotation Moved(this Annotation a, SizeD d)
    {
        var c = a.Clone();
        c.Start = new PointD(a.Start.X + d.Width, a.Start.Y + d.Height);
        c.End = new PointD(a.End.X + d.Width, a.End.Y + d.Height);
        c.Points = a.Points.Select(p => new PointD(p.X + d.Width, p.Y + d.Height)).ToList();
        return c;
    }

    public static bool HitTest(this Annotation a, PointD p, double tol)
    {
        switch (a.Kind)
        {
            case AnnotationKind.Arrow:
            case AnnotationKind.Line:
            {
                double reach = Math.Max(a.StrokeWidth, 2) / 2 + tol;
                if (a.Kind == AnnotationKind.Arrow) reach += a.StrokeWidth;
                return EditorGeometry.DistanceToSegment(p, a.Start, a.End) <= reach;
            }
            case AnnotationKind.Rectangle:
            {
                var r = EditorGeometry.RectFrom(a.Start, a.End);
                if (a.Filled) return r.InsetBy(-tol, -tol).Contains(p);
                double half = a.StrokeWidth / 2 + tol;
                return r.InsetBy(-half, -half).Contains(p) && !r.InsetBy(half, half).Contains(p);
            }
            case AnnotationKind.Ellipse:
            {
                var r = EditorGeometry.RectFrom(a.Start, a.End);
                double aa = Math.Max(r.Width / 2, 1), bb = Math.Max(r.Height / 2, 1);
                double dx = (p.X - r.MidX) / aa, dy = (p.Y - r.MidY) / bb;
                double n = Math.Sqrt(dx * dx + dy * dy);
                if (a.Filled) return (n - 1) * Math.Min(aa, bb) <= tol;
                return Math.Abs(n - 1) * Math.Min(aa, bb) <= a.StrokeWidth / 2 + tol;
            }
            case AnnotationKind.Highlight:
                if (a.IsFreehand())
                {
                    double reach = EditorGeometry.HighlightWidth(a.StrokeWidth) / 2 + tol;
                    for (int i = 1; i < a.Points.Count; i++)
                        if (EditorGeometry.DistanceToSegment(p, a.Points[i - 1], a.Points[i]) <= reach) return true;
                    return false;
                }
                return EditorGeometry.RectFrom(a.Start, a.End).InsetBy(-tol, -tol).Contains(p);
            case AnnotationKind.Blur:
                return EditorGeometry.RectFrom(a.Start, a.End).InsetBy(-tol, -tol).Contains(p);
            case AnnotationKind.Text:
                return a.Bounds().InsetBy(-tol, -tol).Contains(p);
            case AnnotationKind.Step:
                return p.Hypot(a.Start) <= EditorGeometry.StepRadius(a.StrokeWidth) + tol;
            default:
                return false;
        }
    }

    /// Handles shown when selected (empty for text / step / freehand highlight).
    public static IReadOnlyList<(Handle, PointD)> Handles(this Annotation a)
    {
        if (a.IsLineLike()) return new[] { (Handle.LineStart, a.Start), (Handle.LineEnd, a.End) };
        if (a.IsRectLike()) return EditorGeometry.HandlePoints(a.Bounds());
        return Array.Empty<(Handle, PointD)>();
    }

    public static Annotation Resized(this Annotation a, Handle handle, PointD p)
    {
        var c = a.Clone();
        if (a.IsLineLike())
        {
            if (handle == Handle.LineStart) c.Start = p;
            else if (handle == Handle.LineEnd) c.End = p;
        }
        else if (a.IsRectLike())
        {
            var r = EditorGeometry.ResizedRect(a.Bounds(), handle, p);
            c.Start = r.Origin;
            c.End = new PointD(r.MaxX, r.MaxY);
        }
        return c;
    }
}

public static class DocumentGeometry
{
    /// Index of the topmost annotation hit by `p` (later annotations draw on top).
    public static int? HitIndex(this Document doc, PointD p, double tolerance)
    {
        for (int i = doc.Annotations.Count - 1; i >= 0; i--)
            if (doc.Annotations[i].HitTest(p, tolerance)) return i;
        return null;
    }
}
