using System.Text.Json.Serialization;

namespace Inquadra.Core;

// Lightweight geometry primitives mirroring CoreGraphics CGPoint/CGSize/CGRect semantics,
// so the ported pure logic has no UI-framework dependency and runs headless.

public readonly record struct PointD(double X, double Y)
{
    public static readonly PointD Zero = new(0, 0);
    public double Hypot(PointD o) => Math.Sqrt((X - o.X) * (X - o.X) + (Y - o.Y) * (Y - o.Y));
}

public readonly record struct SizeD(double Width, double Height)
{
    public static readonly SizeD Zero = new(0, 0);
}

/// Rect with a TOP-LEFT origin convention by default; matches CGRect helpers used by the Swift code.
public readonly record struct RectD(double X, double Y, double Width, double Height)
{
    public static readonly RectD Zero = new(0, 0, 0, 0);
    /// CGRectNull: origin at +infinity. Any op with it stays null.
    public static readonly RectD Null = new(double.PositiveInfinity, double.PositiveInfinity, 0, 0);

    [JsonIgnore] public double MinX => X;
    [JsonIgnore] public double MinY => Y;
    [JsonIgnore] public double MaxX => X + Width;
    [JsonIgnore] public double MaxY => Y + Height;
    [JsonIgnore] public double MidX => X + Width / 2;
    [JsonIgnore] public double MidY => Y + Height / 2;
    [JsonIgnore] public PointD Origin => new(X, Y);
    [JsonIgnore] public SizeD Size => new(Width, Height);

    [JsonIgnore] public bool IsNull => double.IsInfinity(X) || double.IsInfinity(Y);
    [JsonIgnore] public bool IsEmpty => IsNull || Width <= 0 || Height <= 0;

    public static RectD FromPoints(PointD a, PointD b) =>
        new(Math.Min(a.X, b.X), Math.Min(a.Y, b.Y), Math.Abs(a.X - b.X), Math.Abs(a.Y - b.Y));

    public bool Contains(PointD p) =>
        !IsNull && p.X >= MinX && p.X < MaxX && p.Y >= MinY && p.Y < MaxY;

    /// True when `o` lies entirely within this rect (inclusive edges), like CGRectContainsRect.
    public bool ContainsRect(RectD o)
    {
        if (IsNull || o.IsNull) return false;
        var a = Standardized();
        var b = o.Standardized();
        return a.MinX <= b.MinX && a.MinY <= b.MinY && a.MaxX >= b.MaxX && a.MaxY >= b.MaxY;
    }

    /// Normalizes negative width/height into a positive-size rect.
    public RectD Standardized()
    {
        if (IsNull) return this;
        double x = Width < 0 ? X + Width : X;
        double y = Height < 0 ? Y + Height : Y;
        return new RectD(x, y, Math.Abs(Width), Math.Abs(Height));
    }

    /// Smallest integral rect containing this one (floor origin, ceil far edges).
    public RectD Integral()
    {
        if (IsNull) return this;
        var s = Standardized();
        double x = Math.Floor(s.MinX), y = Math.Floor(s.MinY);
        double mx = Math.Ceiling(s.MaxX), my = Math.Ceiling(s.MaxY);
        return new RectD(x, y, mx - x, my - y);
    }

    public RectD InsetBy(double dx, double dy)
    {
        if (IsNull) return this;
        return new RectD(X + dx, Y + dy, Width - 2 * dx, Height - 2 * dy);
    }

    public RectD OffsetBy(double dx, double dy) => IsNull ? this : new RectD(X + dx, Y + dy, Width, Height);

    public RectD Intersection(RectD o)
    {
        if (IsNull || o.IsNull) return Null;
        var a = Standardized();
        var b = o.Standardized();
        double x1 = Math.Max(a.MinX, b.MinX), y1 = Math.Max(a.MinY, b.MinY);
        double x2 = Math.Min(a.MaxX, b.MaxX), y2 = Math.Min(a.MaxY, b.MaxY);
        if (x2 <= x1 || y2 <= y1) return Null;
        return new RectD(x1, y1, x2 - x1, y2 - y1);
    }

    public bool Intersects(RectD o) => !Intersection(o).IsNull;
}
