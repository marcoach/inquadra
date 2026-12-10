using System.Windows.Automation;
using Inquadra.Core;

namespace Inquadra.App;

/// Reads container frames from the UI Automation tree at a point, mapping control types to the same role
/// tokens the pure SuggestionBuilder expects. All rectangles are physical pixels (our global space).
public static class UiaProbe
{
    public static List<RawElementFrame> ElementsAt(PointD globalPhysical)
    {
        var outList = new List<RawElementFrame>();
        try
        {
            var el = AutomationElement.FromPoint(new System.Windows.Point(globalPhysical.X, globalPhysical.Y));
            var walker = TreeWalker.ControlViewWalker;
            int depth = 0;
            while (el != null && depth < 16)
            {
                depth++;
                ControlType? ct = null;
                try { ct = el.Current.ControlType; } catch { }
                if (ct == ControlType.Window || ct == ControlType.TitleBar) break;

                var role = RoleFor(el, ct);
                if (role != null)
                {
                    try
                    {
                        var r = el.Current.BoundingRectangle;
                        if (!r.IsEmpty && r.Width > 0 && r.Height > 0 && !double.IsInfinity(r.X))
                            outList.Add(new RawElementFrame(role, new RectD(r.X, r.Y, r.Width, r.Height)));
                    }
                    catch { }
                }
                try { el = walker.GetParent(el); } catch { break; }
            }
        }
        catch { /* UIA can throw on protected or transient elements */ }
        return outList;
    }

    private static string? RoleFor(AutomationElement el, ControlType? ct)
    {
        // A scrollable element is the most useful suggestion for a scrolling capture.
        try
        {
            if (el.TryGetCurrentPattern(ScrollPattern.Pattern, out _)) return "AXScrollArea";
        }
        catch { }

        if (ct == null) return null;
        if (ct == ControlType.Document) return "AXWebArea";
        if (ct == ControlType.List) return "AXList";
        if (ct == ControlType.DataGrid || ct == ControlType.Table) return "AXTable";
        if (ct == ControlType.Tree) return "AXOutline";
        if (ct == ControlType.Edit) return "AXTextArea";
        if (ct == ControlType.Image) return "AXImage";
        if (ct == ControlType.Tab) return "AXTabGroup";
        if (ct == ControlType.ToolBar) return "AXToolbar";
        if (ct == ControlType.Group || ct == ControlType.Pane) return "AXGroup";
        return null;
    }
}
