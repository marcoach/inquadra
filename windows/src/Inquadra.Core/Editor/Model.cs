using System.Text.Json;
using System.Text.Json.Serialization;

namespace Inquadra.Core.Editor;

/// Colour stored as plain sRGB components so it is serializable and platform independent.
public readonly record struct RgbaColor(double R, double G, double B, double A = 1)
{
    public RgbaColor WithAlpha(double alpha) => new(R, G, B, alpha);
    /// Perceived luminance 0..1.
    [JsonIgnore] public double Luminance => 0.299 * R + 0.587 * G + 0.114 * B;

    public static readonly RgbaColor Red = new(0.93, 0.17, 0.17);
    public static readonly RgbaColor Orange = new(1.0, 0.58, 0.0);
    public static readonly RgbaColor Yellow = new(1.0, 0.9, 0.0);
    public static readonly RgbaColor Green = new(0.20, 0.74, 0.30);
    public static readonly RgbaColor Blue = new(0.0, 0.48, 1.0);
    public static readonly RgbaColor Black = new(0, 0, 0);
    public static readonly RgbaColor White = new(1, 1, 1);
    public static readonly RgbaColor[] Palette = { Red, Orange, Yellow, Green, Blue, Black };
}

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum AnnotationKind { Arrow, Line, Rectangle, Ellipse, Text, Highlight, Blur, Step }

[JsonConverter(typeof(JsonStringEnumConverter))]
public enum BlurMode { Pixelate, Gaussian }

public static class BlurModeExtensions
{
    public static string DisplayName(this BlurMode m) => m == BlurMode.Pixelate ? "Pixel" : "Sfocatura";
}

/// One annotation, in image PIXEL coordinates with the origin at the TOP-LEFT.
public sealed class Annotation : IEquatable<Annotation>
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public AnnotationKind Kind { get; set; }
    public PointD Start { get; set; } = PointD.Zero;
    public PointD End { get; set; } = PointD.Zero;
    public List<PointD> Points { get; set; } = new();
    public RgbaColor Color { get; set; } = RgbaColor.Red;
    public double StrokeWidth { get; set; } = 4;
    public bool Filled { get; set; }
    public string Text { get; set; } = "";
    public double FontSize { get; set; } = 28;
    public bool TextBackground { get; set; }
    public BlurMode BlurMode { get; set; } = BlurMode.Pixelate;
    public double BlurAmount { get; set; } = 12;
    public int Number { get; set; } = 1;

    public Annotation() { }

    public Annotation(AnnotationKind kind) { Kind = kind; }

    public Annotation Clone() => new()
    {
        Id = Id, Kind = Kind, Start = Start, End = End, Points = new List<PointD>(Points), Color = Color,
        StrokeWidth = StrokeWidth, Filled = Filled, Text = Text, FontSize = FontSize,
        TextBackground = TextBackground, BlurMode = BlurMode, BlurAmount = BlurAmount, Number = Number,
    };

    public bool Equals(Annotation? o)
    {
        if (o is null) return false;
        return Id == o.Id && Kind == o.Kind && Start == o.Start && End == o.End
            && Points.SequenceEqual(o.Points) && Color == o.Color && StrokeWidth == o.StrokeWidth
            && Filled == o.Filled && Text == o.Text && FontSize == o.FontSize
            && TextBackground == o.TextBackground && BlurMode == o.BlurMode && BlurAmount == o.BlurAmount
            && Number == o.Number;
    }
    public override bool Equals(object? obj) => Equals(obj as Annotation);
    public override int GetHashCode() => HashCode.Combine(Id, Kind, Start, End, Text, Number);
}

public sealed class Document : IEquatable<Document>
{
    public int Version { get; set; } = 1;
    public SizeD CanvasSize { get; set; }
    public RectD? CropRect { get; set; }
    public List<Annotation> Annotations { get; set; } = new();

    public Document() { }
    public Document(SizeD canvasSize, RectD? cropRect = null)
    {
        CanvasSize = canvasSize; CropRect = cropRect;
    }

    /// Number for the next numbered step: highest existing + 1.
    [JsonIgnore] public int NextStepNumber =>
        (Annotations.Where(a => a.Kind == AnnotationKind.Step).Select(a => a.Number).DefaultIfEmpty(0).Max()) + 1;

    /// Rect of the output image in pixel coordinates (crop clamped to the canvas, integral).
    [JsonIgnore] public RectD OutputRect
    {
        get
        {
            var full = new RectD(0, 0, CanvasSize.Width, CanvasSize.Height);
            if (CropRect is not RectD c) return full;
            var r = c.Standardized().Intersection(full).Integral().Intersection(full);
            return (r.IsNull || r.Width < 1 || r.Height < 1) ? full : r;
        }
    }

    public Document Clone() => new()
    {
        Version = Version, CanvasSize = CanvasSize, CropRect = CropRect,
        Annotations = Annotations.Select(a => a.Clone()).ToList(),
    };

    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        DefaultIgnoreCondition = JsonIgnoreCondition.Never,
    };

    public byte[] Encoded() => JsonSerializer.SerializeToUtf8Bytes(this, JsonOpts);

    public static Document? Decode(byte[] data)
    {
        try { return JsonSerializer.Deserialize<Document>(data, JsonOpts); }
        catch { return null; }
    }

    public bool Equals(Document? o)
    {
        if (o is null) return false;
        return Version == o.Version && CanvasSize == o.CanvasSize && Nullable.Equals(CropRect, o.CropRect)
            && Annotations.Count == o.Annotations.Count
            && Annotations.Zip(o.Annotations).All(p => p.First.Equals(p.Second));
    }
    public override bool Equals(object? obj) => Equals(obj as Document);
    public override int GetHashCode() => HashCode.Combine(Version, CanvasSize, CropRect, Annotations.Count);
}

/// Snapshot-based undo/redo plus dirty tracking. Pure data, no UI.
public sealed class EditorSession
{
    public Document Document { get; set; }
    private readonly List<Document> _undo = new();
    private readonly List<Document> _redo = new();
    private int _revision;
    private int _savedRevision;

    public EditorSession(Document document) { Document = document; }

    public bool CanUndo => _undo.Count > 0;
    public bool CanRedo => _redo.Count > 0;
    public bool IsDirty => _revision != _savedRevision;

    /// Call BEFORE mutating `Document`.
    public void Checkpoint()
    {
        _undo.Add(Document.Clone());
        _redo.Clear();
        _revision += 1;
    }

    /// Drops the most recent checkpoint (e.g. a gesture that ended up changing nothing).
    public void CancelCheckpoint()
    {
        if (_undo.Count == 0) return;
        Document = _undo[^1];
        _undo.RemoveAt(_undo.Count - 1);
        _revision -= 1;
    }

    public void Mutate(Action<Document> block) { Checkpoint(); block(Document); }

    public void Undo()
    {
        if (_undo.Count == 0) return;
        var prev = _undo[^1]; _undo.RemoveAt(_undo.Count - 1);
        _redo.Add(Document);
        Document = prev;
        _revision -= 1;
    }

    public void Redo()
    {
        if (_redo.Count == 0) return;
        var next = _redo[^1]; _redo.RemoveAt(_redo.Count - 1);
        _undo.Add(Document);
        Document = next;
        _revision += 1;
    }

    public void MarkSaved() => _savedRevision = _revision;
}
