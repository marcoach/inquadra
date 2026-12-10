namespace Inquadra.Core;

// Pure, headless-testable logic for the smart selection and the capture panel placement.
// Coordinates are TOP-LEFT global (virtual desktop) points, matching Windows.

public abstract record SuggestionKind
{
    public sealed record Element(string Role) : SuggestionKind;
    public sealed record Window : SuggestionKind;
    public sealed record Screen : SuggestionKind;
}

/// A region the overlay can propose. `Rect` is in global (virtual-desktop) coordinates.
public readonly record struct RegionSuggestion(SuggestionKind Kind, RectD Rect, string Title)
{
    /// e.g. "Finestra · 1280×800 px"
    public string Label(double scale) => $"{Title} · {CaptureGeometry.SizeLabel(Rect.Size, scale)}";
}

/// A UI-element frame already in global top-left coordinates.
public readonly record struct RawElementFrame(string Role, RectD Rect);

public static class SuggestionBuilder
{
    public static readonly SizeD MinSize = new(60, 40);
    public const double DedupeTolerance = 4;

    /// Role tokens kept identical to the macOS set so UI Automation control types map onto them.
    public static readonly HashSet<string> UsefulRoles = new()
    {
        "AXScrollArea", "AXWebArea", "AXGroup", "AXSplitGroup", "AXTable", "AXOutline", "AXList",
        "AXTextArea", "AXImage", "AXTabGroup", "AXToolbar", "AXBrowser", "AXCollection",
    };

    public static string TitleForRole(string role) => role switch
    {
        "AXScrollArea" => "Area scorrevole",
        "AXWebArea" => "Contenuto web",
        "AXGroup" => "Gruppo",
        "AXSplitGroup" => "Pannelli",
        "AXTable" => "Tabella",
        "AXOutline" => "Struttura",
        "AXList" => "Elenco",
        "AXTextArea" => "Testo",
        "AXImage" => "Immagine",
        "AXTabGroup" => "Schede",
        "AXToolbar" => "Barra strumenti",
        "AXBrowser" => "Browser",
        "AXCollection" => "Raccolta",
        _ => "Elemento",
    };

    /// True when every edge of the two rects is within `tolerance`.
    public static bool IsSimilar(RectD a, RectD b, double tolerance = DedupeTolerance) =>
        Math.Abs(a.MinX - b.MinX) <= tolerance && Math.Abs(a.MinY - b.MinY) <= tolerance
        && Math.Abs(a.MaxX - b.MaxX) <= tolerance && Math.Abs(a.MaxY - b.MaxY) <= tolerance;

    /// Suggestions ordered from finest (index 0) to coarsest: elements (smallest first), window, screen.
    public static List<RegionSuggestion> Build(IReadOnlyList<RawElementFrame> elements, RectD? window, RectD screen)
    {
        var outList = new List<RegionSuggestion>();
        RectD? windowRect = null;
        if (window is RectD w)
        {
            var c = w.Intersection(screen);
            if (!c.IsNull && c.Width > 0 && c.Height > 0) windowRect = c;
        }
        if (windowRect is RectD wr)
        {
            var candidates = new List<(int idx, RegionSuggestion s)>();
            for (int i = 0; i < elements.Count; i++)
            {
                var e = elements[i];
                if (!UsefulRoles.Contains(e.Role)) continue;
                var r = e.Rect.Intersection(wr);
                if (r.IsNull || r.Width < MinSize.Width || r.Height < MinSize.Height) continue;
                candidates.Add((i, new RegionSuggestion(new SuggestionKind.Element(e.Role), r, TitleForRole(e.Role))));
            }
            candidates.Sort((x, y) =>
            {
                double a0 = x.s.Rect.Width * x.s.Rect.Height, a1 = y.s.Rect.Width * y.s.Rect.Height;
                if (a0 != a1) return a0.CompareTo(a1);
                return x.idx.CompareTo(y.idx);
            });
            foreach (var c in candidates)
            {
                if (outList.Any(o => IsSimilar(o.Rect, c.s.Rect))) continue;
                if (IsSimilar(c.s.Rect, wr)) continue;
                outList.Add(c.s);
            }
            outList.Add(new RegionSuggestion(new SuggestionKind.Window(), wr, "Finestra"));
        }
        if (outList.Count > 0 && IsSimilar(outList[^1].Rect, screen)) return outList;
        outList.Add(new RegionSuggestion(new SuggestionKind.Screen(), screen, "Schermo"));
        return outList;
    }
}

public static class SuggestionLevel
{
    /// Index 0 is the finest level, so "up" (larger/parent) increments. Clamped to 0..<count.
    public static int Step(int current, bool up, int count)
    {
        if (count <= 0) return 0;
        return Math.Min(Math.Max(current + (up ? 1 : -1), 0), count - 1);
    }
}

public static class ClickDrag
{
    public const double Threshold = 4;
    /// A press/release pair is a click when the pointer moved less than `Threshold` points.
    public static bool IsClick(PointD a, PointD b) => a.Hypot(b) < Threshold;
}

public static class PanelPlacement
{
    /// Frame (TOP-LEFT global coords) for the floating panel: below the region, else above, else beside,
    /// horizontally clamped to `visible`. As a last resort (region fills the screen) it is clamped inside
    /// the screen and may overlap the region.
    public static RectD Frame(SizeD s, RectD region, RectD visible, double gap = 12)
    {
        double ClampX(double x) => Math.Min(Math.Max(x, visible.MinX), Math.Max(visible.MinX, visible.MaxX - s.Width));
        double ClampY(double y) => Math.Min(Math.Max(y, visible.MinY), Math.Max(visible.MinY, visible.MaxY - s.Height));
        double cx = ClampX(region.MidX - s.Width / 2);

        double below = region.MaxY + gap;
        if (below + s.Height <= visible.MaxY) return new RectD(cx, below, s.Width, s.Height);
        double above = region.MinY - gap - s.Height;
        if (above >= visible.MinY) return new RectD(cx, above, s.Width, s.Height);
        double cy = ClampY(region.MidY - s.Height / 2);
        double right = region.MaxX + gap;
        if (right + s.Width <= visible.MaxX) return new RectD(right, cy, s.Width, s.Height);
        double left = region.MinX - gap - s.Width;
        if (left >= visible.MinX) return new RectD(left, cy, s.Width, s.Height);
        return new RectD(cx, ClampY(visible.MinY + gap), s.Width, s.Height);
    }
}
