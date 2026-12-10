using Inquadra.Core;
using Inquadra.Core.Editor;
using Xunit;

namespace Inquadra.Tests;

public class EditorModelTests
{
    [Fact]
    public void EveryKindRoundTrips()
    {
        var doc = new Document(new SizeD(300, 200), new RectD(10, 20, 100, 80));
        foreach (AnnotationKind k in Enum.GetValues<AnnotationKind>())
        {
            doc.Annotations.Add(new Annotation(k)
            {
                Start = new PointD(1, 2), End = new PointD(30, 40),
                Points = k == AnnotationKind.Highlight ? new List<PointD> { new(1, 1), new(5, 9) } : new List<PointD>(),
                Color = RgbaColor.Blue, StrokeWidth = 7, Filled = true, Text = "Ciao è", FontSize = 31,
                TextBackground = true, BlurMode = BlurMode.Gaussian, BlurAmount = 9, Number = 4,
            });
        }
        var data = doc.Encoded();
        var back = Document.Decode(data);
        Assert.NotNull(back);
        Assert.True(back!.Equals(doc));
        Assert.Equal(Enum.GetValues<AnnotationKind>().ToHashSet(), back.Annotations.Select(a => a.Kind).ToHashSet());
        Assert.Null(Document.Decode(System.Text.Encoding.UTF8.GetBytes("garbage")));
    }

    [Fact]
    public void StepAutoIncrement()
    {
        var doc = new Document(new SizeD(10, 10));
        Assert.Equal(1, doc.NextStepNumber);
        doc.Annotations.Add(new Annotation(AnnotationKind.Step) { Number = doc.NextStepNumber });
        doc.Annotations.Add(new Annotation(AnnotationKind.Rectangle));
        doc.Annotations.Add(new Annotation(AnnotationKind.Step) { Number = doc.NextStepNumber });
        Assert.Equal(3, doc.NextStepNumber);
        doc.Annotations.RemoveAll(a => a.Kind == AnnotationKind.Step && a.Number == 1);
        Assert.Equal(3, doc.NextStepNumber);
    }

    [Fact]
    public void HitTesting()
    {
        var line = new Annotation(AnnotationKind.Line) { Start = new PointD(0, 0), End = new PointD(100, 0), StrokeWidth = 4 };
        Assert.True(line.HitTest(new PointD(50, 5), 4));
        Assert.False(line.HitTest(new PointD(50, 20), 4));

        var rect = new Annotation(AnnotationKind.Rectangle) { Start = new PointD(10, 10), End = new PointD(110, 110), StrokeWidth = 4 };
        Assert.True(rect.HitTest(new PointD(10, 60), 3));
        Assert.False(rect.HitTest(new PointD(60, 60), 3));          // hollow interior
        var filled = rect.Clone(); filled.Filled = true;
        Assert.True(filled.HitTest(new PointD(60, 60), 3));

        var ell = new Annotation(AnnotationKind.Ellipse) { Start = new PointD(0, 0), End = new PointD(100, 50), StrokeWidth = 4 };
        Assert.True(ell.HitTest(new PointD(100, 25), 3));
        Assert.False(ell.HitTest(new PointD(50, 25), 3));
        Assert.False(ell.HitTest(new PointD(2, 2), 3));             // bbox corner, outside ellipse

        var step = new Annotation(AnnotationKind.Step) { Start = new PointD(50, 50), StrokeWidth = 4 }; // radius 18
        Assert.True(step.HitTest(new PointD(60, 50), 0));
        Assert.False(step.HitTest(new PointD(90, 50), 2));

        var free = new Annotation(AnnotationKind.Highlight) { Points = new List<PointD> { new(0, 0), new(100, 0) }, StrokeWidth = 4 };
        Assert.True(free.HitTest(new PointD(50, 5), 0));
        Assert.False(free.HitTest(new PointD(50, 30), 0));

        var text = new Annotation(AnnotationKind.Text) { Start = new PointD(10, 10), Text = "Ciao", FontSize = 20 };
        Assert.True(text.HitTest(new PointD(15, 15), 0));
        Assert.False(text.HitTest(new PointD(5, 5), 0));
    }

    [Fact]
    public void TopmostHitWins()
    {
        var doc = new Document(new SizeD(100, 100));
        doc.Annotations.Add(new Annotation(AnnotationKind.Rectangle) { Start = PointD.Zero, End = new PointD(50, 50), Filled = true });
        doc.Annotations.Add(new Annotation(AnnotationKind.Blur) { Start = PointD.Zero, End = new PointD(50, 50) });
        Assert.Equal(1, doc.HitIndex(new PointD(25, 25), 2));
        Assert.Null(doc.HitIndex(new PointD(90, 90), 2));
    }

    [Fact]
    public void ResizeMath()
    {
        var r = new RectD(10, 10, 100, 50);
        Assert.Equal(new RectD(10, 10, 190, 90), EditorGeometry.ResizedRect(r, Handle.BottomRight, new PointD(200, 100)));
        Assert.Equal(new RectD(0, 0, 110, 60), EditorGeometry.ResizedRect(r, Handle.TopLeft, new PointD(0, 0)));
        Assert.Equal(new RectD(10, 10, 50, 50), EditorGeometry.ResizedRect(r, Handle.Right, new PointD(60, 999)));
        Assert.Equal(new RectD(110, 10, 40, 50), EditorGeometry.ResizedRect(r, Handle.Left, new PointD(150, 0)));

        var a = new Annotation(AnnotationKind.Rectangle) { Start = new PointD(10, 10), End = new PointD(110, 60) };
        a = a.Resized(Handle.Bottom, new PointD(0, 160));
        Assert.Equal(new RectD(10, 10, 100, 150), a.Bounds());

        var l = new Annotation(AnnotationKind.Arrow) { Start = PointD.Zero, End = new PointD(10, 10) };
        l = l.Resized(Handle.LineEnd, new PointD(50, 5));
        Assert.Equal(new PointD(50, 5), l.End);
        Assert.Equal(PointD.Zero, l.Start);
    }

    [Fact]
    public void HandleHitAndMove()
    {
        var a = new Annotation(AnnotationKind.Rectangle) { Start = PointD.Zero, End = new PointD(100, 100) };
        Assert.Equal(Handle.TopRight, EditorGeometry.HandleHit(a.Handles(), new PointD(98, 3), 8));
        Assert.Equal(Handle.Bottom, EditorGeometry.HandleHit(a.Handles(), new PointD(50, 99), 8));
        Assert.Null(EditorGeometry.HandleHit(a.Handles(), new PointD(50, 50), 8));
        var m = a.Moved(new SizeD(5, -3));
        Assert.Equal(new PointD(5, -3), m.Start);
        Assert.Equal(new PointD(105, 97), m.End);
    }

    [Fact]
    public void UndoRedoAndDirty()
    {
        var s = new EditorSession(new Document(new SizeD(10, 10)));
        Assert.False(s.IsDirty); Assert.False(s.CanUndo);
        s.Mutate(d => d.Annotations.Add(new Annotation(AnnotationKind.Rectangle)));
        Assert.True(s.IsDirty); Assert.Single(s.Document.Annotations);
        s.MarkSaved(); Assert.False(s.IsDirty);
        s.Mutate(d => d.Annotations.Add(new Annotation(AnnotationKind.Line)));
        Assert.True(s.IsDirty);
        s.Undo(); Assert.Single(s.Document.Annotations); Assert.False(s.IsDirty);
        s.Undo(); Assert.Empty(s.Document.Annotations); Assert.True(s.IsDirty);
        s.Redo(); s.Redo(); Assert.Equal(2, s.Document.Annotations.Count);
        s.Undo(); s.Mutate(d => d.Annotations.Clear());
        Assert.False(s.CanRedo);
        s.Checkpoint(); s.Document.CropRect = new RectD(0, 0, 5, 5); s.CancelCheckpoint();
        Assert.Null(s.Document.CropRect);
    }
}

public class OcrOrderingTests
{
    [Fact]
    public void OrdersTopToBottomAndJoins()
    {
        var lines = new[]
        {
            new OcrOrdering.Line("terza", 300),
            new OcrOrdering.Line("prima", 10),
            new OcrOrdering.Line("seconda", 120),
        };
        Assert.Equal("prima\nseconda\nterza", OcrOrdering.Order(lines));
        Assert.Equal("", OcrOrdering.Order(Array.Empty<OcrOrdering.Line>()));
    }
}
