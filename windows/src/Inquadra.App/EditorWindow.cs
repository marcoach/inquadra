using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Inquadra.Core;
using Inquadra.Core.Editor;

namespace Inquadra.App;

/// Annotation editor window: tools, options, zoomable canvas, undo/redo, export/copy/save and drag-out.
public sealed class EditorWindow : Window
{
    private readonly BitmapSource _original;
    private readonly PixelImage _originalPixels;
    private readonly EditorCanvas _canvas;
    private readonly EditorSession _session;
    private readonly string _itemTitle;
    private readonly Action<BitmapSource, byte[]> _onSave;

    private readonly ScrollViewer _scroll = new() { HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Background = new SolidColorBrush(Color.FromRgb(50, 50, 52)) };
    private readonly Dictionary<EditorTool, ToggleButton> _toolButtons = new();
    private readonly Slider _stroke = new() { Minimum = 1, Maximum = 24, Value = 4, Width = 100 };
    private readonly Slider _font = new() { Minimum = 10, Maximum = 120, Value = 28, Width = 100 };
    private readonly CheckBox _fill = new() { Content = "Riempi/sfondo", VerticalAlignment = VerticalAlignment.Center };
    private readonly ComboBox _blurMode = new() { Width = 90 };
    private readonly ComboBox _highlightMode = new() { Width = 110 };
    private readonly TextBlock _zoomLabel = new() { VerticalAlignment = VerticalAlignment.Center, MinWidth = 44 };
    private readonly Button _undo = new() { Content = "Annulla" };
    private readonly Button _redo = new() { Content = "Ripeti" };
    private readonly Button _removeCrop = new() { Content = "Rimuovi ritaglio" };
    private readonly Image _dragThumb = new() { Width = 56, Height = 36, Stretch = Stretch.Uniform, Cursor = Cursors.Hand };
    private readonly Border _colorWell = new() { Width = 28, Height = 20, BorderBrush = Brushes.Gray, BorderThickness = new Thickness(1), Cursor = Cursors.Hand };
    private readonly TextBlock _status = new() { VerticalAlignment = VerticalAlignment.Center, Foreground = Brushes.ForestGreen, Margin = new Thickness(10, 0, 0, 0) };
    private readonly System.Windows.Threading.DispatcherTimer _statusTimer = new() { Interval = TimeSpan.FromSeconds(2.5) };
    private RgbaColor? _previousColor;
    private bool _syncing;

    public EditorWindow(BitmapSource original, byte[]? annotationsData, string title, Action<BitmapSource, byte[]> onSave)
    {
        _original = original;
        _originalPixels = ImageBridge.ToPixelImage(original);
        _itemTitle = title;
        _onSave = onSave;

        var doc = (annotationsData != null ? Document.Decode(annotationsData) : null)
                  ?? new Document(new SizeD(original.PixelWidth, original.PixelHeight));
        doc.CanvasSize = new SizeD(original.PixelWidth, original.PixelHeight);
        _session = new EditorSession(doc);
        _canvas = new EditorCanvas(original, _originalPixels, _session);

        Title = title;
        Icon = AppIcon.Source;
        Width = 1000; Height = 720;
        MinWidth = 760; MinHeight = 480;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        BuildUi();
        Wire();
        SetTool(EditorTool.Select);
        SyncControls();
        UpdateHistoryButtons();

        Loaded += (_, _) => { FitZoom(); RefreshThumbnail(); _canvas.Focus(); };
        Closing += OnClosing;
    }

    private void BuildUi()
    {
        var toolRow = new WrapPanel { Margin = new Thickness(0, 0, 0, 4) };
        foreach (EditorTool t in Enum.GetValues<EditorTool>())
        {
            var b = new ToggleButton
            {
                Content = t.Glyph(), Width = 30, Height = 26, Margin = new Thickness(2, 0, 2, 0),
                ToolTip = $"{t.Title()} ({t.Key().ToUpperInvariant()})", FontSize = 14,
            };
            var tool = t;
            b.Click += (_, _) => SetTool(tool);
            _toolButtons[t] = b;
            toolRow.Children.Add(b);
        }
        toolRow.Children.Add(new Separator { Width = 1, Height = 20, Margin = new Thickness(6, 0, 6, 0) });
        AddButton(toolRow, "Adatta", () => FitZoom());
        AddButton(toolRow, "100%", () => ActualSize());
        AddButton(toolRow, "−", () => ZoomBy(0.8));
        AddButton(toolRow, "+", () => ZoomBy(1.25));
        toolRow.Children.Add(_zoomLabel);

        var optRow = new WrapPanel { Margin = new Thickness(0, 0, 0, 6) };
        foreach (var c in RgbaColor.Palette)
        {
            var swatch = new Border { Width = 20, Height = 20, CornerRadius = new CornerRadius(10), Margin = new Thickness(2, 0, 2, 0), Background = new SolidColorBrush(DocumentRenderer.ToColor(c)), BorderBrush = Brushes.Gray, BorderThickness = new Thickness(1), Cursor = Cursors.Hand };
            var cc = c;
            swatch.MouseLeftButtonUp += (_, _) => ApplyColor(cc);
            optRow.Children.Add(swatch);
        }
        _colorWell.MouseLeftButtonUp += (_, _) => PickColor();
        _colorWell.Background = new SolidColorBrush(DocumentRenderer.ToColor(RgbaColor.Red));
        optRow.Children.Add(_colorWell);
        optRow.Children.Add(Label("Spessore"));
        _stroke.IsSnapToTickEnabled = false;
        _stroke.ValueChanged += (_, _) => { if (_syncing) return; _canvas.Settings.StrokeWidth = _stroke.Value; _canvas.ModifySelected(a => a.StrokeWidth = _stroke.Value); };
        optRow.Children.Add(_stroke);
        optRow.Children.Add(Label("Testo"));
        _font.ValueChanged += (_, _) => { if (_syncing) return; _canvas.Settings.FontSize = _font.Value; if (_canvas.SelectedAnnotation?.Kind == AnnotationKind.Text) _canvas.ModifySelected(a => a.FontSize = _font.Value); };
        optRow.Children.Add(_font);
        _fill.Checked += (_, _) => FillChanged();
        _fill.Unchecked += (_, _) => FillChanged();
        optRow.Children.Add(_fill);
        _blurMode.Items.Add(BlurMode.Pixelate.DisplayName());
        _blurMode.Items.Add(BlurMode.Gaussian.DisplayName());
        _blurMode.SelectionChanged += (_, _) => { if (_syncing) return; var m = (BlurMode)_blurMode.SelectedIndex; _canvas.Settings.BlurMode = m; if (_canvas.SelectedAnnotation?.Kind == AnnotationKind.Blur) _canvas.ModifySelected(a => { a.BlurMode = m; a.BlurAmount = m == BlurMode.Pixelate ? 14 : 10; }); };
        optRow.Children.Add(_blurMode);
        _highlightMode.Items.Add("Pennello");
        _highlightMode.Items.Add("Rettangolo");
        _highlightMode.SelectionChanged += (_, _) => { if (_syncing) return; _canvas.Settings.HighlightFreehand = _highlightMode.SelectedIndex == 0; };
        optRow.Children.Add(_highlightMode);

        _scroll.Content = new Grid { Children = { _canvas }, HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };

        var bottom = new DockPanel { Margin = new Thickness(0, 6, 0, 0), LastChildFill = false };
        _undo.Click += (_, _) => _canvas.Undo();
        _redo.Click += (_, _) => _canvas.Redo();
        _removeCrop.Click += (_, _) => _canvas.RemoveCrop();
        foreach (var b in new[] { _undo, _redo, _removeCrop }) { b.Margin = new Thickness(0, 0, 6, 0); DockPanel.SetDock(b, Dock.Left); bottom.Children.Add(b); }
        DockPanel.SetDock(_status, Dock.Left); bottom.Children.Add(_status);
        _statusTimer.Tick += (_, _) => { _status.Text = ""; _statusTimer.Stop(); };
        var save = new Button { Content = "Salva", MinWidth = 70 };
        save.Click += (_, _) => DoSave();
        var copy = new Button { Content = "Copia", MinWidth = 70, Margin = new Thickness(0, 0, 6, 0) };
        copy.Click += (_, _) => DoCopy();
        var export = new Button { Content = "Esporta…", MinWidth = 80, Margin = new Thickness(0, 0, 6, 0) };
        export.Click += (_, _) => DoExport();
        foreach (var b in new UIElement[] { save, copy, export }) { DockPanel.SetDock(b, Dock.Right); bottom.Children.Add(b); }
        _dragThumb.MouseMove += DragThumbMove;
        var dragBorder = new Border { Child = _dragThumb, BorderBrush = Brushes.Gray, BorderThickness = new Thickness(1), Margin = new Thickness(0, 0, 6, 0) };
        DockPanel.SetDock(dragBorder, Dock.Right); bottom.Children.Add(dragBorder);
        var dragLabel = new TextBlock { Text = "Trascina", VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) };
        DockPanel.SetDock(dragLabel, Dock.Right); bottom.Children.Add(dragLabel);

        var root = new DockPanel { Margin = new Thickness(10, 8, 10, 8) };
        DockPanel.SetDock(toolRow, Dock.Top);
        DockPanel.SetDock(optRow, Dock.Top);
        DockPanel.SetDock(bottom, Dock.Bottom);
        root.Children.Add(toolRow);
        root.Children.Add(optRow);
        root.Children.Add(bottom);
        root.Children.Add(_scroll);
        Content = root;
    }

    private static TextBlock Label(string s) => new() { Text = s, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(8, 0, 4, 0) };
    private static void AddButton(Panel p, string text, Action onClick)
    {
        var b = new Button { Content = text, MinWidth = 36, Margin = new Thickness(2, 0, 2, 0) };
        b.Click += (_, _) => onClick();
        p.Children.Add(b);
    }

    private void Wire()
    {
        _canvas.OnChange += DocumentChanged;
        _canvas.OnSelectionChange += SelectionChanged;
        _canvas.OnToolRequest += SetTool;
        _canvas.OnCommand += c =>
        {
            switch (c)
            {
                case EditorCommand.Save: DoSave(); break;
                case EditorCommand.Copy: DoCopy(); break;
                case EditorCommand.ZoomIn: ZoomBy(1.25); break;
                case EditorCommand.ZoomOut: ZoomBy(0.8); break;
                case EditorCommand.Fit: FitZoom(); break;
                case EditorCommand.ActualSize: ActualSize(); break;
            }
        };
    }

    private void SetTool(EditorTool t)
    {
        if (t == EditorTool.Highlight && _canvas.Tool != EditorTool.Highlight)
        { _previousColor = _canvas.Settings.Color; _canvas.Settings.Color = RgbaColor.Yellow; }
        else if (t != EditorTool.Highlight && _canvas.Tool == EditorTool.Highlight && _previousColor is RgbaColor pc)
        { _canvas.Settings.Color = pc; _previousColor = null; }
        _canvas.Tool = t;
        foreach (var (k, b) in _toolButtons) b.IsChecked = k == t;
        SyncControls();
        _canvas.Focus();
    }

    private void SyncControls()
    {
        _syncing = true;
        var s = _canvas.Settings;
        _colorWell.Background = new SolidColorBrush(DocumentRenderer.ToColor(s.Color));
        _stroke.Value = s.StrokeWidth;
        _font.Value = s.FontSize;
        _fill.IsChecked = s.Fill;
        _blurMode.SelectedIndex = (int)s.BlurMode;
        _highlightMode.SelectedIndex = s.HighlightFreehand ? 0 : 1;
        _blurMode.Visibility = _canvas.Tool == EditorTool.Blur ? Visibility.Visible : Visibility.Collapsed;
        _highlightMode.Visibility = _canvas.Tool == EditorTool.Highlight ? Visibility.Visible : Visibility.Collapsed;
        _syncing = false;
    }

    private void SelectionChanged(Annotation? a)
    {
        if (a == null) return;
        _canvas.Settings.Color = a.Color;
        _canvas.Settings.StrokeWidth = a.StrokeWidth;
        if (a.Kind == AnnotationKind.Text) { _canvas.Settings.FontSize = a.FontSize; _canvas.Settings.Fill = a.TextBackground; }
        if (a.Kind is AnnotationKind.Rectangle or AnnotationKind.Ellipse) _canvas.Settings.Fill = a.Filled;
        SyncControls();
    }

    private void FillChanged()
    {
        if (_syncing) return;
        bool on = _fill.IsChecked == true;
        _canvas.Settings.Fill = on;
        var k = _canvas.SelectedAnnotation?.Kind;
        if (k == AnnotationKind.Text) _canvas.ModifySelected(a => a.TextBackground = on);
        else if (k is AnnotationKind.Rectangle or AnnotationKind.Ellipse) _canvas.ModifySelected(a => a.Filled = on);
    }

    private void ApplyColor(RgbaColor c)
    {
        _canvas.Settings.Color = c;
        _colorWell.Background = new SolidColorBrush(DocumentRenderer.ToColor(c));
        _canvas.ModifySelected(a => a.Color = c);
    }

    private void PickColor()
    {
        using var dlg = new System.Windows.Forms.ColorDialog { FullOpen = true };
        var cur = _canvas.Settings.Color;
        dlg.Color = System.Drawing.Color.FromArgb(255, (int)(cur.R * 255), (int)(cur.G * 255), (int)(cur.B * 255));
        if (dlg.ShowDialog() == System.Windows.Forms.DialogResult.OK)
            ApplyColor(new RgbaColor(dlg.Color.R / 255.0, dlg.Color.G / 255.0, dlg.Color.B / 255.0));
    }

    private void DocumentChanged()
    {
        UpdateHistoryButtons();
        RefreshThumbnail();
        UpdateTitle();
    }

    private void UpdateHistoryButtons()
    {
        _undo.IsEnabled = _session.CanUndo;
        _redo.IsEnabled = _session.CanRedo;
        _removeCrop.Visibility = _session.Document.CropRect != null ? Visibility.Visible : Visibility.Collapsed;
    }

    private void RefreshThumbnail() => _dragThumb.Source = DocumentRenderer.Render(_original, _originalPixels, _session.Document);

    private BitmapSource Rendered() => _canvas.RenderFlattened();

    private void FitZoom() { _canvas.SetZoom(_canvas.FitZoom(new Size(_scroll.ViewportWidth, _scroll.ViewportHeight))); UpdateZoomLabel(); }
    private void ActualSize() { _canvas.SetZoom(1); UpdateZoomLabel(); }
    private void ZoomBy(double f) { _canvas.SetZoom(_canvas.Zoom * f); UpdateZoomLabel(); }
    private void UpdateZoomLabel() => _zoomLabel.Text = $"{Math.Round(_canvas.Zoom * 100)}%";

    private void DoSave()
    {
        try
        {
            var img = Rendered();
            byte[] data = _session.Document.Encoded();
            _onSave(img, data);
            _session.MarkSaved();
            UpdateTitle();
            FlashStatus("✓ Salvato nella libreria");
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, "Inquadra", MessageBoxButton.OK, MessageBoxImage.Warning);
        }
    }

    private void FlashStatus(string text)
    {
        _status.Text = text;
        _statusTimer.Stop();
        _statusTimer.Start();
    }

    private void UpdateTitle() => Title = _session.IsDirty ? _itemTitle + " •" : _itemTitle;

    private void DoCopy() => ImageBridge.CopyToClipboard(Rendered());

    private void DoExport()
    {
        var dlg = new Microsoft.Win32.SaveFileDialog
        {
            FileName = SafeName(_itemTitle),
            Filter = "PNG|*.png|JPEG|*.jpg|PDF|*.pdf",
            FilterIndex = 1,
        };
        if (dlg.ShowDialog(this) != true) return;
        var format = dlg.FilterIndex switch { 2 => ExportFormat.Jpeg, 3 => ExportFormat.Pdf, _ => ExportFormat.Png };
        try { ImageBridge.WriteFile(Rendered(), format, dlg.FileName); }
        catch (Exception ex) { MessageBox.Show(this, ex.Message, "Inquadra"); }
    }

    private static string SafeName(string s)
    {
        foreach (var ch in Path.GetInvalidFileNameChars()) s = s.Replace(ch, '-');
        return s;
    }

    private void DragThumbMove(object sender, MouseEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed) return;
        try
        {
            var tmp = Path.Combine(Path.GetTempPath(), $"Inquadra-{Guid.NewGuid():N}");
            Directory.CreateDirectory(tmp);
            var file = Path.Combine(tmp, SafeName(_itemTitle) + ".png");
            ImageBridge.WriteFile(Rendered(), ExportFormat.Png, file);
            var data = new DataObject(DataFormats.FileDrop, new[] { file });
            DragDrop.DoDragDrop(_dragThumb, data, DragDropEffects.Copy);
        }
        catch { }
    }

    private void OnClosing(object? sender, System.ComponentModel.CancelEventArgs e)
    {
        _canvas.CommitEditing();
        if (!_session.IsDirty) return;
        var r = MessageBox.Show(this, $"Salvare le modifiche a \"{_itemTitle}\"?", "Inquadra",
            MessageBoxButton.YesNoCancel, MessageBoxImage.Question);
        if (r == MessageBoxResult.Yes) DoSave();
        else if (r == MessageBoxResult.Cancel) e.Cancel = true;
    }
}
