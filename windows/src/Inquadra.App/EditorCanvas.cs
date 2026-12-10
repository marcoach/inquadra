using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Inquadra.Core;
using Inquadra.Core.Editor;

namespace Inquadra.App;

public enum EditorCommand { Save, Copy, ZoomIn, ZoomOut, Fit, ActualSize }

/// Interactive annotation canvas. Draws through DocumentRenderer — the same code the exporter uses.
public sealed class EditorCanvas : Canvas
{
    private readonly BitmapSource _original;
    private readonly PixelImage _originalPixels;
    public EditorSession Session { get; }
    public ToolSettings Settings { get; } = new();

    public event Action? OnChange;
    public event Action<Annotation?>? OnSelectionChange;
    public event Action<EditorTool>? OnToolRequest;
    public event Action<EditorCommand>? OnCommand;

    public double Zoom { get; private set; } = 1;

    private EditorTool _tool = EditorTool.Select;
    public EditorTool Tool
    {
        get => _tool;
        set
        {
            if (_tool == value) return;
            CommitEditing();
            var old = _tool;
            _tool = value;
            if (value == EditorTool.Crop) _cropDraft = Session.Document.CropRect;
            else if (old == EditorTool.Crop) _cropDraft = null;
            RefreshLayout();
        }
    }

    private Guid? _selectedId;
    public Guid? SelectedId
    {
        get => _selectedId;
        private set { _selectedId = value; OnSelectionChange?.Invoke(SelectedAnnotation); InvalidateVisual(); }
    }

    public Annotation? SelectedAnnotation => _selectedId is Guid id ? Session.Document.Annotations.FirstOrDefault(a => a.Id == id) : null;

    private RectD? _cropDraft;

    private abstract record Drag
    {
        public sealed record None : Drag;
        public sealed record Creating(Guid Id) : Drag;
        public sealed record Moving(Guid Id, PointD Last, bool Did) : Drag;
        public sealed record Resizing(Guid Id, Handle H, bool Did) : Drag;
        public sealed record CropNew(PointD Origin) : Drag;
        public sealed record CropResize(Handle H) : Drag;
    }
    private Drag _drag = new Drag.None();

    private TextBox? _editor;
    private Guid? _editingId;
    private bool _editingIsNew;
    private string _editingOriginal = "";

    public EditorCanvas(BitmapSource original, PixelImage originalPixels, EditorSession session)
    {
        _original = original;
        _originalPixels = originalPixels;
        Session = session;
        Background = Brushes.Transparent;
        Focusable = true;
        RenderOptions.SetBitmapScalingMode(this, BitmapScalingMode.HighQuality);
        RefreshLayout();
    }

    private RectD FullRect => new(0, 0, _original.PixelWidth, _original.PixelHeight);
    private RectD DisplayRect => _tool == EditorTool.Crop ? FullRect : Session.Document.OutputRect;
    public bool IsEditingText => _editor != null;

    private double HitTolerance => 6 / Zoom;
    private double HandleRadius => 9 / Zoom;

    public void SetZoom(double z)
    {
        CommitEditing();
        Zoom = Math.Max(0.05, Math.Min(16, z));
        RefreshLayout();
    }

    public double FitZoom(Size available)
    {
        var d = DisplayRect;
        if (d.Width <= 0 || d.Height <= 0 || available.Width <= 0 || available.Height <= 0) return 1;
        return Math.Min(1, Math.Min(available.Width / d.Width, available.Height / d.Height));
    }

    private void RefreshLayout()
    {
        var d = DisplayRect;
        Width = Math.Ceiling(d.Width * Zoom);
        Height = Math.Ceiling(d.Height * Zoom);
        LayoutEditor();
        InvalidateVisual();
    }

    private PointD ImagePoint(MouseEventArgs e)
    {
        var p = e.GetPosition(this);
        var d = DisplayRect;
        return new PointD(p.X / Zoom + d.MinX, p.Y / Zoom + d.MinY);
    }

    protected override void OnRender(DrawingContext dc)
    {
        base.OnRender(dc);
        var d = DisplayRect;
        dc.PushTransform(new ScaleTransform(Zoom, Zoom));
        dc.PushTransform(new TranslateTransform(-d.MinX, -d.MinY));
        dc.PushClip(new RectangleGeometry(new Rect(d.MinX, d.MinY, d.Width, d.Height)));
        DocumentRenderer.DrawDocument(dc, _original, _originalPixels, Session.Document.Annotations, _editingId);
        DrawOverlays(dc);
        dc.Pop(); dc.Pop(); dc.Pop();
    }

    private void DrawOverlays(DrawingContext dc)
    {
        double px = 1 / Zoom;
        var blue = new SolidColorBrush(Color.FromRgb(26, 128, 255));
        if (_tool == EditorTool.Crop)
        {
            if (_cropDraft is RectD c)
            {
                var geo = new CombinedGeometry(GeometryCombineMode.Exclude,
                    new RectangleGeometry(new Rect(0, 0, _original.PixelWidth, _original.PixelHeight)),
                    new RectangleGeometry(new Rect(c.MinX, c.MinY, c.Width, c.Height)));
                dc.DrawGeometry(new SolidColorBrush(Color.FromArgb(128, 0, 0, 0)), null, geo);
                var pen = new Pen(Brushes.White, px * 1.5) { DashStyle = new DashStyle(new double[] { 6, 4 }, 0) };
                dc.DrawRectangle(null, pen, new Rect(c.MinX, c.MinY, c.Width, c.Height));
                DrawHandles(dc, EditorGeometry.HandlePoints(c), blue);
            }
            return;
        }
        var a = SelectedAnnotation;
        if (a == null || a.Id == _editingId) return;
        if (!a.IsLineLike())
        {
            var b = a.Bounds().InsetBy(-3 * px, -3 * px);
            var pen = new Pen(blue, px) { DashStyle = new DashStyle(new double[] { 4, 3 }, 0) };
            dc.DrawRectangle(null, pen, new Rect(b.MinX, b.MinY, b.Width, b.Height));
        }
        DrawHandles(dc, a.Handles(), blue);
    }

    private void DrawHandles(DrawingContext dc, IReadOnlyList<(Handle, PointD)> handles, Brush stroke)
    {
        double s = 8 / Zoom;
        var pen = new Pen(stroke, 1 / Zoom);
        foreach (var (_, p) in handles)
            dc.DrawRectangle(Brushes.White, pen, new Rect(p.X - s / 2, p.Y - s / 2, s, s));
    }

    // MARK: document helpers

    private int? IndexOf(Guid id)
    {
        for (int i = 0; i < Session.Document.Annotations.Count; i++)
            if (Session.Document.Annotations[i].Id == id) return i;
        return null;
    }

    private void UpdateAnnotation(Guid id, Action<Annotation> f)
    {
        if (IndexOf(id) is int i) { f(Session.Document.Annotations[i]); InvalidateVisual(); }
    }

    private void Changed() { OnChange?.Invoke(); InvalidateVisual(); }

    public void Select(Guid? id) => SelectedId = id;

    public void DeleteSelected()
    {
        if (_selectedId is not Guid id || IndexOf(id) == null) return;
        CommitEditing();
        Session.Mutate(d => d.Annotations.RemoveAll(a => a.Id == id));
        SelectedId = null;
        Changed();
    }

    public void ModifySelected(Action<Annotation> f)
    {
        if (_selectedId is not Guid id || IndexOf(id) is not int i) return;
        Session.Checkpoint();
        f(Session.Document.Annotations[i]);
        Changed();
    }

    public void Undo() { CommitEditing(); Session.Undo(); AfterHistory(); }
    public void Redo() { CommitEditing(); Session.Redo(); AfterHistory(); }
    private void AfterHistory()
    {
        if (_selectedId is Guid id && IndexOf(id) == null) SelectedId = null;
        RefreshLayout(); Changed();
    }

    public void RemoveCrop()
    {
        if (Session.Document.CropRect == null) return;
        Session.Mutate(d => d.CropRect = null);
        _cropDraft = null;
        RefreshLayout(); Changed();
    }

    private Annotation? MakeAnnotation(EditorTool tool, PointD p)
    {
        Annotation Base(AnnotationKind k) => new(k)
        {
            Start = p, End = p, Color = Settings.Color, StrokeWidth = Settings.StrokeWidth, Filled = Settings.Fill,
            FontSize = Settings.FontSize, TextBackground = Settings.Fill, BlurMode = Settings.BlurMode,
            BlurAmount = Settings.BlurMode == BlurMode.Pixelate ? 14 : 10,
        };
        switch (tool)
        {
            case EditorTool.Arrow: return Base(AnnotationKind.Arrow);
            case EditorTool.Line: return Base(AnnotationKind.Line);
            case EditorTool.Rectangle: return Base(AnnotationKind.Rectangle);
            case EditorTool.Ellipse: return Base(AnnotationKind.Ellipse);
            case EditorTool.Blur: return Base(AnnotationKind.Blur);
            case EditorTool.Highlight:
            {
                var a = Base(AnnotationKind.Highlight);
                if (Settings.HighlightFreehand) a.Points = new List<PointD> { p };
                return a;
            }
            case EditorTool.Text: return Base(AnnotationKind.Text);
            case EditorTool.Step:
            {
                var a = Base(AnnotationKind.Step);
                a.Number = Session.Document.NextStepNumber;
                return a;
            }
            default: return null;
        }
    }

    private PointD Clamp(PointD p) =>
        new(Math.Min(Math.Max(p.X, 0), _original.PixelWidth), Math.Min(Math.Max(p.Y, 0), _original.PixelHeight));

    protected override void OnMouseLeftButtonDown(MouseButtonEventArgs e)
    {
        Focus();
        CommitEditing();
        var p = ImagePoint(e);
        var doc = Session.Document;
        CaptureMouse();
        switch (_tool)
        {
            case EditorTool.Select:
                if (SelectedAnnotation is Annotation sel && EditorGeometry.HandleHit(sel.Handles(), p, HandleRadius) is Handle h)
                { _drag = new Drag.Resizing(sel.Id, h, false); return; }
                if (doc.HitIndex(p, HitTolerance) is int i)
                {
                    var a = doc.Annotations[i];
                    SelectedId = a.Id;
                    if (e.ClickCount == 2 && a.Kind == AnnotationKind.Text) { BeginEditing(a.Id, false); return; }
                    _drag = new Drag.Moving(a.Id, p, false);
                }
                else SelectedId = null;
                break;

            case EditorTool.Text:
                if (doc.HitIndex(p, HitTolerance) is int ti && doc.Annotations[ti].Kind == AnnotationKind.Text)
                {
                    SelectedId = doc.Annotations[ti].Id;
                    BeginEditing(doc.Annotations[ti].Id, false);
                }
                else if (MakeAnnotation(EditorTool.Text, p) is Annotation a)
                {
                    a.Start = p;
                    Session.Checkpoint();
                    Session.Document.Annotations.Add(a);
                    SelectedId = a.Id;
                    BeginEditing(a.Id, true);
                }
                break;

            case EditorTool.Step:
                if (MakeAnnotation(EditorTool.Step, p) is Annotation st)
                {
                    Session.Checkpoint(); Session.Document.Annotations.Add(st); SelectedId = st.Id; Changed();
                }
                break;

            case EditorTool.Crop:
                if (_cropDraft is RectD c && EditorGeometry.HandleHit(EditorGeometry.HandlePoints(c), p, HandleRadius) is Handle ch)
                    _drag = new Drag.CropResize(ch);
                else { _cropDraft = null; _drag = new Drag.CropNew(Clamp(p)); InvalidateVisual(); }
                break;

            default:
                if (MakeAnnotation(_tool, p) is Annotation na)
                {
                    Session.Checkpoint();
                    Session.Document.Annotations.Add(na);
                    SelectedId = na.Id;
                    _drag = new Drag.Creating(na.Id);
                }
                break;
        }
    }

    protected override void OnMouseMove(MouseEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed) return;
        var p = ImagePoint(e);
        switch (_drag)
        {
            case Drag.Creating c:
                UpdateAnnotation(c.Id, a =>
                {
                    if (a.Kind == AnnotationKind.Highlight && a.Points.Count > 0) { a.Points.Add(p); a.End = p; }
                    else a.End = p;
                });
                break;
            case Drag.Moving m:
                var d = new SizeD(p.X - m.Last.X, p.Y - m.Last.Y);
                if (!m.Did) Session.Checkpoint();
                UpdateAnnotation(m.Id, a =>
                {
                    var moved = a.Moved(d);
                    a.Start = moved.Start; a.End = moved.End; a.Points = moved.Points;
                });
                _drag = new Drag.Moving(m.Id, p, true);
                break;
            case Drag.Resizing r:
                if (!r.Did) Session.Checkpoint();
                UpdateAnnotation(r.Id, a =>
                {
                    var res = a.Resized(r.H, p);
                    a.Start = res.Start; a.End = res.End;
                });
                _drag = new Drag.Resizing(r.Id, r.H, true);
                break;
            case Drag.CropNew cn:
                _cropDraft = EditorGeometry.RectFrom(cn.Origin, Clamp(p)); InvalidateVisual();
                break;
            case Drag.CropResize cr:
                if (_cropDraft is RectD cc) { _cropDraft = EditorGeometry.ResizedRect(cc, cr.H, Clamp(p)).Intersection(FullRect); InvalidateVisual(); }
                break;
        }
    }

    protected override void OnMouseLeftButtonUp(MouseButtonEventArgs e)
    {
        ReleaseMouseCapture();
        switch (_drag)
        {
            case Drag.Creating c:
                var ann = Session.Document.Annotations.FirstOrDefault(a => a.Id == c.Id);
                if (ann != null)
                {
                    bool tiny = ann.IsFreehand() ? false : (ann.Points.Count == 1 ||
                        Math.Sqrt(Math.Pow(ann.End.X - ann.Start.X, 2) + Math.Pow(ann.End.Y - ann.Start.Y, 2)) < 3 / Zoom);
                    if (tiny) { Session.CancelCheckpoint(); SelectedId = null; }
                }
                Changed();
                break;
            case Drag.Moving m: if (m.Did) Changed(); break;
            case Drag.Resizing r: if (r.Did) Changed(); break;
        }
        _drag = new Drag.None();
    }

    protected override void OnKeyDown(KeyEventArgs e)
    {
        bool ctrl = (Keyboard.Modifiers & ModifierKeys.Control) != 0;
        bool shift = (Keyboard.Modifiers & ModifierKeys.Shift) != 0;
        if (ctrl)
        {
            switch (e.Key)
            {
                case Key.S: CommitEditing(); OnCommand?.Invoke(EditorCommand.Save); e.Handled = true; return;
                case Key.Z: if (!IsEditingText) { if (shift) Redo(); else Undo(); e.Handled = true; } return;
                case Key.Y: if (!IsEditingText) { Redo(); e.Handled = true; } return;
                case Key.C: if (!IsEditingText) { OnCommand?.Invoke(EditorCommand.Copy); e.Handled = true; } return;
                case Key.OemPlus: case Key.Add: OnCommand?.Invoke(EditorCommand.ZoomIn); e.Handled = true; return;
                case Key.OemMinus: case Key.Subtract: OnCommand?.Invoke(EditorCommand.ZoomOut); e.Handled = true; return;
                case Key.D0: OnCommand?.Invoke(EditorCommand.Fit); e.Handled = true; return;
                case Key.D1: OnCommand?.Invoke(EditorCommand.ActualSize); e.Handled = true; return;
            }
            return;
        }
        if (IsEditingText) return;
        switch (e.Key)
        {
            case Key.Delete: case Key.Back: DeleteSelected(); e.Handled = true; return;
            case Key.Enter: if (_tool == EditorTool.Crop) ApplyCrop(); e.Handled = true; return;
            case Key.Escape:
                if (_tool == EditorTool.Crop) { _cropDraft = null; OnToolRequest?.Invoke(EditorTool.Select); }
                else SelectedId = null;
                e.Handled = true; return;
        }
        var ch = KeyToChar(e.Key);
        if (ch != null && EditorToolInfo.ForKey(ch) is EditorTool t) { OnToolRequest?.Invoke(t); e.Handled = true; }
    }

    private static string? KeyToChar(Key k) => k switch
    {
        >= Key.A and <= Key.Z => k.ToString().ToLowerInvariant(),
        _ => null,
    };

    public void ApplyCrop()
    {
        if (_cropDraft is not RectD draft) return;
        var c = draft.Standardized().Integral().Intersection(FullRect);
        if (c.IsNull || c.Width < 4 || c.Height < 4) return;
        Session.Mutate(d => d.CropRect = (c == FullRect) ? null : c);
        _cropDraft = null;
        OnToolRequest?.Invoke(EditorTool.Select);
        RefreshLayout(); Changed();
    }

    // MARK: in-place text editing

    public void BeginEditing(Guid id, bool isNew)
    {
        CommitEditing();
        var a = Session.Document.Annotations.FirstOrDefault(x => x.Id == id);
        if (a == null) return;
        if (!isNew) Session.Checkpoint();
        _editingId = id; _editingIsNew = isNew; _editingOriginal = a.Text;

        var tb = new TextBox
        {
            Text = a.Text, AcceptsReturn = true, BorderThickness = new Thickness(0),
            Background = a.TextBackground
                ? new SolidColorBrush(DocumentRenderer.ToColor(a.Color.Luminance > 0.6 ? new RgbaColor(0, 0, 0, 0.75) : new RgbaColor(1, 1, 1, 0.88)))
                : new SolidColorBrush(Color.FromArgb(64, 255, 255, 255)),
            Foreground = new SolidColorBrush(DocumentRenderer.ToColor(a.Color)),
            FontFamily = new FontFamily("Segoe UI"), FontWeight = FontWeights.Medium,
            FontSize = a.FontSize * Zoom,
        };
        _editor = tb;
        Children.Add(tb);
        tb.TextChanged += (_, _) => LayoutEditor();
        tb.LostFocus += (_, _) => CommitEditing();
        tb.PreviewKeyDown += (_, ev) =>
        {
            if (ev.Key == Key.Escape) { CommitEditing(); ev.Handled = true; }
            else if (ev.Key == Key.Enter && (Keyboard.Modifiers & ModifierKeys.Shift) == 0) { CommitEditing(); ev.Handled = true; }
        };
        LayoutEditor();
        tb.Focus();
        tb.CaretIndex = tb.Text.Length;
        InvalidateVisual();
    }

    private void LayoutEditor()
    {
        if (_editor == null || _editingId is not Guid id) return;
        var a = Session.Document.Annotations.FirstOrDefault(x => x.Id == id);
        if (a == null) return;
        var size = EditorGeometry.TextBoxSize(_editor.Text, a.FontSize);
        var d = DisplayRect;
        SetLeft(_editor, (a.Start.X - d.MinX) * Zoom);
        SetTop(_editor, (a.Start.Y - d.MinY) * Zoom);
        _editor.Width = Math.Max(size.Width * Zoom, 40);
        _editor.Height = size.Height * Zoom;
    }

    public void CommitEditing()
    {
        if (_editor is not TextBox tb || _editingId is not Guid id) return;
        string text = tb.Text;
        bool wasNew = _editingIsNew; string original = _editingOriginal;
        _editor = null; _editingId = null;
        Children.Remove(tb);

        if (string.IsNullOrEmpty(text))
        {
            if (wasNew) Session.CancelCheckpoint();
            else Session.Document.Annotations.RemoveAll(a => a.Id == id);
            SelectedId = null;
        }
        else if (text == original && !wasNew) Session.CancelCheckpoint();
        else UpdateAnnotation(id, a => a.Text = text);
        Changed();
    }

    public BitmapSource RenderFlattened()
    {
        CommitEditing();
        return DocumentRenderer.Render(_original, _originalPixels, Session.Document);
    }
}
