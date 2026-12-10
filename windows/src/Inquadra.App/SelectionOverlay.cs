using System.Globalization;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Inquadra.Core;

namespace Inquadra.App;

public enum SelectorMode { Area, Window }

public sealed class SelectionResult
{
    public RectD? Region;    // global physical pixels (Area mode)
    public IntPtr? Window;   // chosen window (Window mode)
}

/// Full-screen, per-monitor selection overlay with a Snagit-style crosshair and magnifier loupe, smart
/// hover suggestions (UI element / window / screen) and click-or-drag selection. Works in physical pixels.
public sealed class SelectionOverlay
{
    private readonly SelectorMode _mode;
    private readonly List<MonitorInfo> _monitors;
    private readonly List<TopWindow> _windows;
    private readonly Dictionary<IntPtr, PixelImage> _snapshots = new();
    private readonly List<OverlayWindow> _overlays = new();
    private readonly TaskCompletionSource<SelectionResult?> _tcs = new();
    private DispatcherTimer? _timer;

    // Shared selection state (physical global coords)
    private List<RegionSuggestion> _suggestions = new();
    private int _level;
    private PointD? _dragStart;
    private bool _dragging;
    private RectD? _selection;
    private int _hoverWindow = -1;
    private PointD _lastQueryPoint = new(double.NaN, double.NaN);
    private IntPtr _lastWindow = IntPtr.Zero;
    private double _scrollAccum;

    public SelectionOverlay(SelectorMode mode)
    {
        _mode = mode;
        _monitors = ScreenCapture.Monitors();
        _windows = WindowList.Enumerate();
    }

    public Task<SelectionResult?> RunAsync()
    {
        // Freeze each monitor so the magnifier samples pixels smoothly (own overlays not yet shown).
        foreach (var m in _monitors)
        {
            var snap = ScreenCapture.CaptureRegion(m.Bounds);
            if (snap != null) _snapshots[m.Handle] = snap;
        }

        foreach (var m in _monitors)
        {
            var win = new OverlayWindow(this, m);
            _overlays.Add(win);
            win.Show();
            win.PlaceOnMonitor();
        }
        if (_overlays.Count > 0)
        {
            _overlays[0].Activate();
            _overlays[0].Focus();
        }

        _timer = new DispatcherTimer(DispatcherPriority.Render) { Interval = TimeSpan.FromMilliseconds(16) };
        _timer.Tick += (_, _) => Tick();
        _timer.Start();
        PointerMoved(force: true);
        return _tcs.Task;
    }

    private PointD CursorGlobal()
    {
        Native.GetCursorPos(out var c);
        return new PointD(c.X, c.Y);
    }

    private MonitorInfo? MonitorAtCursor(PointD p) => _monitors.FirstOrDefault(m => m.Bounds.Contains(p));

    private void Tick()
    {
        if (!_dragging) PointerMoved();
        foreach (var o in _overlays) o.View.InvalidateVisual();
    }

    private void PointerMoved(bool force = false)
    {
        var p = CursorGlobal();
        var mon = MonitorAtCursor(p);
        if (mon == null) return;

        if (_mode == SelectorMode.Window)
        {
            int idx = FindWindow(p);
            _hoverWindow = idx;
            return;
        }

        var win = _windows.FirstOrDefault(w => w.Frame.Contains(p));
        IntPtr winHandle = win?.Handle ?? IntPtr.Zero;
        double moved = double.IsNaN(_lastQueryPoint.X) ? double.MaxValue : _lastQueryPoint.Hypot(p);
        bool changed = winHandle != _lastWindow;
        if (!force && moved < 3 && !changed) return;

        _lastQueryPoint = p;
        _lastWindow = winHandle;
        var elements = win != null ? UiaProbe.ElementsAt(p) : new List<RawElementFrame>();
        RectD? windowRect = win?.Frame;
        _suggestions = SuggestionBuilder.Build(elements, windowRect, mon.Bounds);
        _level = 0;
    }

    private int FindWindow(PointD p)
    {
        for (int i = 0; i < _windows.Count; i++) if (_windows[i].Frame.Contains(p)) return i;
        return -1;
    }

    private RegionSuggestion? Current =>
        _suggestions.Count > 0 && _level >= 0 && _level < _suggestions.Count ? _suggestions[_level] : null;

    // Input routed from any overlay view.

    internal void OnKeyDown(Key key)
    {
        switch (key)
        {
            case Key.Escape: Finish(null); break;
            case Key.Up: Step(true); break;
            case Key.Down: Step(false); break;
        }
    }

    internal void OnWheel(int delta)
    {
        if (_mode != SelectorMode.Area) return;
        _scrollAccum += delta;
        while (Math.Abs(_scrollAccum) >= 120)
        {
            Step(_scrollAccum > 0);
            _scrollAccum -= _scrollAccum > 0 ? 120 : -120;
        }
    }

    private void Step(bool up)
    {
        int n = SuggestionLevel.Step(_level, up, _suggestions.Count);
        _level = n;
    }

    internal void OnMouseDown()
    {
        var p = CursorGlobal();
        if (_mode == SelectorMode.Window)
        {
            int idx = FindWindow(p);
            if (idx >= 0) Finish(new SelectionResult { Window = _windows[idx].Handle });
            return;
        }
        _dragStart = p;
        _dragging = false;
        _selection = null;
    }

    internal void OnMouseMove()
    {
        if (_mode != SelectorMode.Area || _dragStart is not PointD s) return;
        var p = CursorGlobal();
        if (!_dragging)
        {
            if (ClickDrag.IsClick(s, p)) return;
            _dragging = true;
        }
        _selection = CaptureGeometry.NormalizedRect(s, p);
    }

    internal void OnMouseUp()
    {
        if (_mode != SelectorMode.Area || _dragStart is not PointD s) return;
        _dragStart = null;
        var p = CursorGlobal();
        if (_dragging)
        {
            _dragging = false;
            if (_selection is RectD sel && sel.Width >= 3 && sel.Height >= 3)
                Finish(new SelectionResult { Region = sel });
            else _selection = null;
        }
        else if (ClickDrag.IsClick(s, p) && Current is RegionSuggestion sug)
        {
            Finish(new SelectionResult { Region = sug.Rect });
        }
    }

    private void Finish(SelectionResult? result)
    {
        if (_tcs.Task.IsCompleted) return;
        _timer?.Stop();
        foreach (var o in _overlays) o.Close();
        _overlays.Clear();
        _tcs.SetResult(result);
    }

    // MARK: drawing (called by each OverlayView in physical-pixel local coords)

    internal void Draw(DrawingContext dc, MonitorInfo mon)
    {
        double W = mon.Bounds.Width, H = mon.Bounds.Height;
        var cursor = CursorGlobal();
        bool cursorHere = mon.Bounds.Contains(cursor);
        var local = new PointD(cursor.X - mon.Bounds.X, cursor.Y - mon.Bounds.Y);

        RectD? holeGlobal = null;
        RegionSuggestion? suggestion = null;
        string? windowLabel = null;

        if (_mode == SelectorMode.Window)
        {
            if (_hoverWindow >= 0 && _hoverWindow < _windows.Count)
            {
                holeGlobal = _windows[_hoverWindow].Frame;
                windowLabel = CaptureGeometry.SizeLabel(holeGlobal.Value.Size, 1);
            }
        }
        else if (_dragging && _selection is RectD selg) holeGlobal = selg;
        else if (Current is RegionSuggestion s) { holeGlobal = s.Rect; suggestion = s; }

        // Dim everything, then punch the hole (clip to this monitor).
        var full = new Rect(0, 0, W, H);
        RectD? holeLocal = holeGlobal.HasValue
            ? holeGlobal.Value.Intersection(mon.Bounds).IsNull ? null
                : new RectD(holeGlobal.Value.Intersection(mon.Bounds).X - mon.Bounds.X,
                            holeGlobal.Value.Intersection(mon.Bounds).Y - mon.Bounds.Y,
                            holeGlobal.Value.Intersection(mon.Bounds).Width,
                            holeGlobal.Value.Intersection(mon.Bounds).Height)
            : null;

        var dim = new SolidColorBrush(Color.FromArgb(90, 0, 0, 0));
        if (holeLocal is RectD hl)
        {
            var geo = new CombinedGeometry(GeometryCombineMode.Exclude,
                new RectangleGeometry(full), new RectangleGeometry(new Rect(hl.MinX, hl.MinY, hl.Width, hl.Height)));
            dc.DrawGeometry(dim, null, geo);
            // Border + label
            var hole = new Rect(hl.MinX, hl.MinY, hl.Width, hl.Height);
            if (suggestion != null || _mode == SelectorMode.Window)
            {
                dc.DrawRectangle(null, new Pen(new SolidColorBrush(Color.FromRgb(255, 149, 0)), 2), hole);
                string text = suggestion?.Label(1) ?? windowLabel ?? "";
                if (suggestion != null && _suggestions.Count > 1)
                    text += $"  ({_level + 1}/{_suggestions.Count} · ↑↓)";
                DrawLabel(dc, text, hole, true, mon);
            }
            else
            {
                dc.DrawRectangle(null, new Pen(Brushes.White, 1), hole);
                DrawLabel(dc, CaptureGeometry.SizeLabel(hl.Size, 1), hole, false, mon);
            }
        }
        else
        {
            dc.DrawRectangle(dim, null, full);
        }

        if (cursorHere && !_dragging) DrawCrosshairAndMagnifier(dc, mon, local);
    }

    private void DrawLabel(DrawingContext dc, string text, Rect hole, bool highlight, MonitorInfo mon)
    {
        var ft = Text(text, 12 * mon.Scale);
        double boxW = ft.Width + 10, boxH = ft.Height + 4;
        double y = hole.Bottom + 4 + boxH < mon.Bounds.Height ? hole.Bottom + 4 : Math.Max(hole.Top - boxH - 2, 0);
        double x = Math.Min(hole.Left, Math.Max(mon.Bounds.Width - boxW - 2, 0));
        var box = new Rect(x, y, boxW, boxH);
        dc.DrawRoundedRectangle(highlight ? new SolidColorBrush(Color.FromArgb(230, 255, 149, 0)) : new SolidColorBrush(Color.FromArgb(190, 0, 0, 0)), null, box, 3, 3);
        dc.DrawText(ft, new Point(box.Left + 5, box.Top + 2));
    }

    private void DrawCrosshairAndMagnifier(DrawingContext dc, MonitorInfo mon, PointD m)
    {
        double W = mon.Bounds.Width, H = mon.Bounds.Height;
        var dark = new Pen(new SolidColorBrush(Color.FromArgb(64, 0, 0, 0)), 1);
        var light = new Pen(new SolidColorBrush(Color.FromArgb(180, 255, 255, 255)), 1);
        dc.DrawLine(dark, new Point(m.X + 0.5, 0), new Point(m.X + 0.5, H));
        dc.DrawLine(dark, new Point(0, m.Y + 0.5), new Point(W, m.Y + 0.5));
        dc.DrawLine(light, new Point(m.X, 0), new Point(m.X, H));
        dc.DrawLine(light, new Point(0, m.Y), new Point(W, m.Y));

        if (!_snapshots.TryGetValue(mon.Handle, out var snap)) return;

        double ptsAcross = 15;
        int cropPx = (int)Math.Round(ptsAcross);
        int cx = (int)Math.Round(m.X), cy = (int)Math.Round(m.Y);
        int sx = Math.Clamp(cx - cropPx / 2, 0, Math.Max(0, snap.Width - cropPx));
        int sy = Math.Clamp(cy - cropPx / 2, 0, Math.Max(0, snap.Height - cropPx));
        int cw = Math.Min(cropPx, snap.Width - sx), ch = Math.Min(cropPx, snap.Height - sy);
        if (cw <= 0 || ch <= 0) return;

        double L = 132 * mon.Scale, labelH = 20 * mon.Scale;
        double ox = m.X + 20 * mon.Scale, oy = m.Y + 20 * mon.Scale;
        if (ox + L > W - 8) ox = m.X - 20 * mon.Scale - L;
        if (oy + L + labelH > H - 8) oy = m.Y - 20 * mon.Scale - L - labelH;
        ox = Math.Min(Math.Max(8, ox), W - L - 8);
        oy = Math.Min(Math.Max(8 + labelH, oy), H - L - 8);
        var loupe = new Rect(ox, oy, L, L);

        var sub = ImageBridge.ToBitmapSource(snap.Crop(sx, sy, cw, ch));
        dc.PushClip(new RectangleGeometry(loupe, 10, 10));
        RenderOptions.SetBitmapScalingMode(_overlays[0].View, BitmapScalingMode.NearestNeighbor);
        dc.DrawImage(sub, loupe);
        dc.Pop();

        double cell = L / ptsAcross;
        var center = new Rect(loupe.Left + loupe.Width / 2 - cell / 2, loupe.Top + loupe.Height / 2 - cell / 2, cell, cell);
        dc.DrawRectangle(null, new Pen(new SolidColorBrush(Color.FromArgb(230, 255, 255, 255)), 1), center);
        dc.DrawRoundedRectangle(null, new Pen(new SolidColorBrush(Color.FromRgb(0, 120, 215)), 2), loupe, 10, 10);

        string hex = HexAt(snap, cx, cy);
        string label = $"{cx}·{cy} px   {hex}";
        var ft = Text(label, 11 * mon.Scale);
        var pill = new Rect(loupe.Left + loupe.Width / 2 - (ft.Width + 12) / 2, loupe.Top - labelH, ft.Width + 12, labelH - 3);
        dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb(205, 0, 0, 0)), null, pill, 4, 4);
        dc.DrawText(ft, new Point(pill.Left + 6, pill.Top + 2));
    }

    private static string HexAt(PixelImage img, int x, int y)
    {
        if (x < 0 || y < 0 || x >= img.Width || y >= img.Height) return "#------";
        int o = (y * img.Width + x) * 4;
        return $"#{img.Rgba[o]:X2}{img.Rgba[o + 1]:X2}{img.Rgba[o + 2]:X2}";
    }

    private static readonly Typeface Mono = new(new FontFamily("Consolas"), FontStyles.Normal, FontWeights.Medium, FontStretches.Normal);
    private static FormattedText Text(string s, double size) =>
        new(s, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, Mono, size, Brushes.White, 1.0);
}

/// One borderless, transparent, topmost overlay window that exactly covers a monitor (physical pixels).
internal sealed class OverlayWindow : Window
{
    private readonly SelectionOverlay _owner;
    private readonly MonitorInfo _mon;
    public OverlayView View { get; }

    public OverlayWindow(SelectionOverlay owner, MonitorInfo mon)
    {
        _owner = owner;
        _mon = mon;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        Topmost = true;
        Title = "Inquadra";
        Cursor = Cursors.Cross;
        View = new OverlayView(owner, mon);
        Content = View;
        KeyDown += (_, e) => _owner.OnKeyDown(e.Key);
        MouseDown += (_, _) => _owner.OnMouseDown();
        MouseMove += (_, _) => _owner.OnMouseMove();
        MouseUp += (_, _) => _owner.OnMouseUp();
        MouseWheel += (_, e) => _owner.OnWheel(e.Delta);
    }

    public void PlaceOnMonitor()
    {
        var hwnd = new WindowInteropHelper(this).Handle;
        // Keep the selection overlay out of any screen capture (so it never bleeds into a shot).
        Native.SetWindowDisplayAffinity(hwnd, Native.WDA_EXCLUDEFROMCAPTURE);
        Native.SetWindowPos(hwnd, Native.HWND_TOPMOST,
            (int)_mon.Bounds.X, (int)_mon.Bounds.Y, (int)_mon.Bounds.Width, (int)_mon.Bounds.Height,
            Native.SWP_SHOWWINDOW);
        View.Width = _mon.Bounds.Width;
        View.Height = _mon.Bounds.Height;
        View.LayoutTransform = new ScaleTransform(1.0 / _mon.Scale, 1.0 / _mon.Scale);
    }
}

internal sealed class OverlayView : FrameworkElement
{
    private readonly SelectionOverlay _owner;
    private readonly MonitorInfo _mon;
    public OverlayView(SelectionOverlay owner, MonitorInfo mon) { _owner = owner; _mon = mon; Focusable = true; }
    protected override void OnRender(DrawingContext dc)
    {
        // Transparent hit-testable fill so the whole overlay (including the hole) receives mouse events.
        dc.DrawRectangle(new SolidColorBrush(Color.FromArgb(1, 0, 0, 0)), null, new Rect(0, 0, ActualWidth, ActualHeight));
        _owner.Draw(dc, _mon);
    }
}
