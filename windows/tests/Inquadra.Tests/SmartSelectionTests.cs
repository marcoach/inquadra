using Inquadra.Core;
using Xunit;

namespace Inquadra.Tests;

public class SmartSelectionTests
{
    static readonly RectD Screen = new(0, 0, 1440, 900);
    static readonly RectD Window = new(100, 100, 1000, 700);

    [Fact]
    public void OrderingFinestToCoarsest()
    {
        var els = new List<RawElementFrame>
        {
            new("AXScrollArea", new RectD(100, 100, 900, 600)),
            new("AXImage", new RectD(200, 200, 100, 80)),
            new("AXGroup", new RectD(150, 150, 400, 300)),
        };
        var s = SuggestionBuilder.Build(els, Window, Screen);
        Assert.Collection(s.Select(x => x.Kind),
            k => Assert.Equal(new SuggestionKind.Element("AXImage"), k),
            k => Assert.Equal(new SuggestionKind.Element("AXGroup"), k),
            k => Assert.Equal(new SuggestionKind.Element("AXScrollArea"), k),
            k => Assert.IsType<SuggestionKind.Window>(k),
            k => Assert.IsType<SuggestionKind.Screen>(k));
        Assert.Equal("Immagine", s[0].Title);
        Assert.Equal("Finestra · 2000×1400 px", s[3].Label(2));
    }

    [Fact]
    public void DedupeSmallAndRoleFiltering()
    {
        var els = new List<RawElementFrame>
        {
            new("AXGroup", new RectD(200, 200, 300, 200)),
            new("AXScrollArea", new RectD(202, 198, 301, 203)),  // within 4pt of the group
            new("AXGroup", new RectD(300, 300, 59, 100)),         // too narrow
            new("AXGroup", new RectD(300, 300, 100, 39)),         // too short
            new("AXButton", new RectD(300, 300, 100, 100)),       // not a container
            new("AXGroup", Window.InsetBy(2, 2)),                 // == window
        };
        var s = SuggestionBuilder.Build(els, Window, Screen);
        Assert.Equal(3, s.Count);
        Assert.Equal(new SuggestionKind.Element("AXGroup"), s[0].Kind);
        Assert.IsType<SuggestionKind.Window>(s[1].Kind);
        Assert.IsType<SuggestionKind.Screen>(s[2].Kind);
    }

    [Fact]
    public void ClippingAndNoWindow()
    {
        var els = new List<RawElementFrame> { new("AXGroup", new RectD(0, 0, 5000, 5000)) };
        var s = SuggestionBuilder.Build(els, Window, Screen);
        Assert.Equal(2, s.Count);                 // clipped element == window -> dropped
        Assert.Equal(Window, s[0].Rect);

        var none = SuggestionBuilder.Build(els, null, Screen);
        Assert.Single(none);
        Assert.IsType<SuggestionKind.Screen>(none[0].Kind);

        var full = SuggestionBuilder.Build(new List<RawElementFrame>(), Screen.InsetBy(-50, -50), Screen);
        Assert.Single(full);
        Assert.IsType<SuggestionKind.Window>(full[0].Kind);
    }

    [Fact]
    public void LevelSteppingClamped()
    {
        Assert.Equal(0, SuggestionLevel.Step(0, false, 4));
        Assert.Equal(1, SuggestionLevel.Step(0, true, 4));
        Assert.Equal(3, SuggestionLevel.Step(3, true, 4));
        Assert.Equal(2, SuggestionLevel.Step(3, false, 4));
        Assert.Equal(0, SuggestionLevel.Step(0, true, 0));
    }

    [Fact]
    public void ClickVsDrag()
    {
        Assert.True(ClickDrag.IsClick(PointD.Zero, new PointD(2, 2)));
        Assert.True(ClickDrag.IsClick(PointD.Zero, new PointD(3.9, 0)));
        Assert.False(ClickDrag.IsClick(PointD.Zero, new PointD(4, 0)));
        Assert.False(ClickDrag.IsClick(PointD.Zero, new PointD(3, 3)));   // ~4.24
    }

    [Fact]
    public void PanelPlacementTopLeft()
    {
        var vis = new RectD(0, 0, 1440, 875);
        var size = new SizeD(340, 120);
        // below the region (top-left: larger Y)
        var f = PanelPlacement.Frame(size, new RectD(500, 300, 300, 200), vis);
        Assert.Equal(512, f.MinY);        // 300+200+12
        Assert.Equal(650, f.MidX);
        // no room below -> above
        var region = new RectD(500, 620, 300, 200);
        f = PanelPlacement.Frame(size, region, vis);
        Assert.True(f.MaxY <= region.MinY);
        Assert.False(f.Intersects(region));
        // clamped horizontally at the edges
        f = PanelPlacement.Frame(size, new RectD(0, 300, 100, 100), vis);
        Assert.Equal(0, f.MinX);
        f = PanelPlacement.Frame(size, new RectD(1380, 300, 60, 100), vis);
        Assert.Equal(1440, f.MaxX);
        // tall region: beside
        var tall = new RectD(100, 0, 400, 875);
        f = PanelPlacement.Frame(size, tall, vis);
        Assert.False(f.Intersects(tall));
        Assert.True(vis.ContainsRect(f));
        // full screen: stays on screen
        f = PanelPlacement.Frame(size, vis, vis);
        Assert.True(vis.ContainsRect(f));
    }
}
