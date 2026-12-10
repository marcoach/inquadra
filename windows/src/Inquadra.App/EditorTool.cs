using Inquadra.Core.Editor;

namespace Inquadra.App;

public enum EditorTool { Select, Arrow, Rectangle, Ellipse, Line, Text, Highlight, Blur, Step, Crop }

public static class EditorToolInfo
{
    public static string Title(this EditorTool t) => t switch
    {
        EditorTool.Select => "Selezione",
        EditorTool.Arrow => "Freccia",
        EditorTool.Rectangle => "Rettangolo",
        EditorTool.Ellipse => "Ellisse",
        EditorTool.Line => "Linea",
        EditorTool.Text => "Testo",
        EditorTool.Highlight => "Evidenziatore",
        EditorTool.Blur => "Sfocatura",
        EditorTool.Step => "Passo numerato",
        EditorTool.Crop => "Ritaglio",
        _ => t.ToString(),
    };

    public static string Key(this EditorTool t) => t switch
    {
        EditorTool.Select => "v", EditorTool.Arrow => "a", EditorTool.Rectangle => "r",
        EditorTool.Ellipse => "o", EditorTool.Line => "l", EditorTool.Text => "t",
        EditorTool.Highlight => "h", EditorTool.Blur => "b", EditorTool.Step => "n", EditorTool.Crop => "c",
        _ => "",
    };

    public static string Glyph(this EditorTool t) => t switch
    {
        EditorTool.Select => "↖",      // arrow
        EditorTool.Arrow => "↗",
        EditorTool.Rectangle => "▭",
        EditorTool.Ellipse => "◯",
        EditorTool.Line => "╱",
        EditorTool.Text => "T",
        EditorTool.Highlight => "✎",
        EditorTool.Blur => "▦",
        EditorTool.Step => "①",
        EditorTool.Crop => "✂",
        _ => "?",
    };

    public static EditorTool? ForKey(string k)
    {
        foreach (EditorTool t in Enum.GetValues<EditorTool>())
            if (t.Key() == k.ToLowerInvariant()) return t;
        return null;
    }
}

public sealed class ToolSettings
{
    public RgbaColor Color = RgbaColor.Red;
    public double StrokeWidth = 4;
    public double FontSize = 28;
    public bool Fill;
    public BlurMode BlurMode = BlurMode.Pixelate;
    public bool HighlightFreehand = true;
}
