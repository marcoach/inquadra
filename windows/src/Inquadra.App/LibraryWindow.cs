using System.Diagnostics;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Input;
using System.Windows.Media;
using Inquadra.Core;

namespace Inquadra.App;

/// Library grid: search by title/tag, open, rename, tag, delete, drag-out, copy and export.
public sealed class LibraryWindow : Window
{
    private readonly LibraryStore _store;
    private readonly Action<CaptureItem> _onOpen;
    private readonly TextBox _search = new();
    private readonly ListBox _grid = new();
    private List<CaptureItem> _visible = new();
    private Point _dragOrigin;

    private static readonly CultureInfo It = CultureInfo.GetCultureInfo("it-IT");

    public LibraryWindow(LibraryStore store, Action<CaptureItem> onOpen)
    {
        _store = store;
        _onOpen = onOpen;
        Title = "Libreria Inquadra";
        Icon = AppIcon.Source;
        Width = 820; Height = 600;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        _search.Margin = new Thickness(12, 10, 12, 8);
        _search.Padding = new Thickness(4);
        _search.TextChanged += (_, _) => Reload();
        _search.ToolTip = "Cerca per titolo o tag";

        var panelTemplate = new ItemsPanelTemplate(new FrameworkElementFactory(typeof(WrapPanel)));
        _grid.ItemsPanel = panelTemplate;
        _grid.ItemTemplate = BuildItemTemplate();
        _grid.SelectionMode = SelectionMode.Extended;
        ScrollViewer.SetHorizontalScrollBarVisibility(_grid, ScrollBarVisibility.Disabled);
        _grid.MouseDoubleClick += (_, _) => OpenSelected();
        _grid.KeyDown += (_, e) => { if (e.Key == Key.Delete || e.Key == Key.Back) DeleteSelected(); else if (e.Key == Key.Enter) OpenSelected(); };
        _grid.PreviewMouseLeftButtonDown += (_, e) => _dragOrigin = e.GetPosition(null);
        _grid.PreviewMouseMove += GridMouseMove;
        _grid.ContextMenu = BuildContextMenu();

        var grid = new Grid();
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        Grid.SetRow(_search, 0);
        Grid.SetRow(_grid, 1);
        grid.Children.Add(_search);
        grid.Children.Add(_grid);
        Content = grid;

        _store.Changed += OnStoreChanged;
        Closed += (_, _) => _store.Changed -= OnStoreChanged;
    }

    private void OnStoreChanged() => Dispatcher.Invoke(Reload);

    private DataTemplate BuildItemTemplate()
    {
        var t = new DataTemplate(typeof(LibraryItemVM));
        var stack = new FrameworkElementFactory(typeof(StackPanel));
        stack.SetValue(StackPanel.WidthProperty, 170.0);
        stack.SetValue(FrameworkElement.MarginProperty, new Thickness(6));
        var img = new FrameworkElementFactory(typeof(Image));
        img.SetValue(Image.StretchProperty, Stretch.Uniform);
        img.SetValue(FrameworkElement.HeightProperty, 150.0);
        img.SetBinding(Image.SourceProperty, new Binding(nameof(LibraryItemVM.Thumb)));
        var title = new FrameworkElementFactory(typeof(TextBlock));
        title.SetBinding(TextBlock.TextProperty, new Binding(nameof(LibraryItemVM.Title)));
        title.SetValue(TextBlock.TextTrimmingProperty, TextTrimming.CharacterEllipsis);
        title.SetValue(TextBlock.TextAlignmentProperty, TextAlignment.Center);
        title.SetValue(TextBlock.FontWeightProperty, FontWeights.Medium);
        var date = new FrameworkElementFactory(typeof(TextBlock));
        date.SetBinding(TextBlock.TextProperty, new Binding(nameof(LibraryItemVM.Date)));
        date.SetValue(TextBlock.ForegroundProperty, Brushes.Gray);
        date.SetValue(TextBlock.FontSizeProperty, 10.0);
        date.SetValue(TextBlock.TextAlignmentProperty, TextAlignment.Center);
        stack.AppendChild(img);
        stack.AppendChild(title);
        stack.AppendChild(date);
        t.VisualTree = stack;
        return t;
    }

    public void ShowLibrary()
    {
        Reload();
        Show();
        Activate();
    }

    private void Reload()
    {
        _visible = _store.Search(_search.Text).ToList();
        _grid.ItemsSource = _visible.Select(i => new LibraryItemVM(i, _store)).ToList();
    }

    private CaptureItem? Selected => (_grid.SelectedItem as LibraryItemVM)?.Item;
    private List<CaptureItem> SelectedItems => _grid.SelectedItems.Cast<LibraryItemVM>().Select(v => v.Item).ToList();

    private void OpenSelected() { if (Selected is CaptureItem i) _onOpen(i); }

    private void GridMouseMove(object sender, MouseEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed || Selected is not CaptureItem item) return;
        var pos = e.GetPosition(null);
        if (Math.Abs(pos.X - _dragOrigin.X) < SystemParameters.MinimumHorizontalDragDistance &&
            Math.Abs(pos.Y - _dragOrigin.Y) < SystemParameters.MinimumVerticalDragDistance) return;
        try
        {
            var data = new DataObject(DataFormats.FileDrop, new[] { _store.DisplayFileUrl(item) });
            DragDrop.DoDragDrop(_grid, data, DragDropEffects.Copy);
        }
        catch { }
    }

    private ContextMenu BuildContextMenu()
    {
        var m = new ContextMenu();
        void Add(string header, Action action) { var mi = new MenuItem { Header = header }; mi.Click += (_, _) => action(); m.Items.Add(mi); }
        Add("Apri", OpenSelected);
        Add("Rinomina…", RenameSelected);
        Add("Modifica tag…", EditTags);
        Add("Copia", CopySelected);
        Add("Esporta…", ExportSelected);
        Add("Mostra nella cartella", RevealSelected);
        m.Items.Add(new Separator());
        Add("Elimina", DeleteSelected);
        return m;
    }

    private void CopySelected() { if (Selected is CaptureItem i && _store.DisplayImage(i) is { } img) ImageBridge.CopyToClipboard(img); }

    private void ExportSelected()
    {
        if (Selected is not CaptureItem i || _store.DisplayImage(i) is not { } img) return;
        var dlg = new Microsoft.Win32.SaveFileDialog { FileName = SafeName(i.Title), Filter = "PNG|*.png|JPEG|*.jpg|PDF|*.pdf" };
        if (dlg.ShowDialog(this) != true) return;
        var fmt = dlg.FilterIndex switch { 2 => ExportFormat.Jpeg, 3 => ExportFormat.Pdf, _ => ExportFormat.Png };
        try { ImageBridge.WriteFile(img, fmt, dlg.FileName); } catch (Exception ex) { MessageBox.Show(this, ex.Message, "Inquadra"); }
    }

    private void RevealSelected()
    {
        if (Selected is not CaptureItem i) return;
        try { Process.Start("explorer.exe", $"/select,\"{_store.DisplayFileUrl(i)}\""); } catch { }
    }

    private void RenameSelected()
    {
        if (Selected is not CaptureItem i) return;
        var v = Prompt("Rinomina", "Nuovo titolo:", i.Title);
        if (string.IsNullOrWhiteSpace(v)) return;
        var e = i.Clone(); e.Title = v.Trim(); _store.Update(e);
    }

    private void EditTags()
    {
        if (Selected is not CaptureItem i) return;
        var v = Prompt("Modifica tag", "Tag separati da virgola:", string.Join(", ", i.Tags));
        if (v == null) return;
        var e = i.Clone();
        e.Tags = v.Split(',').Select(s => s.Trim()).Where(s => s.Length > 0).ToList();
        _store.Update(e);
    }

    private void DeleteSelected()
    {
        var sel = SelectedItems;
        if (sel.Count == 0) return;
        var msg = sel.Count == 1 ? "Eliminare questa cattura?" : $"Eliminare {sel.Count} catture?";
        if (MessageBox.Show(this, msg + "\nL'operazione non può essere annullata.", "Inquadra",
                MessageBoxButton.OKCancel, MessageBoxImage.Warning) != MessageBoxResult.OK) return;
        foreach (var i in sel) { try { _store.Delete(i.Id); } catch (Exception ex) { MessageBox.Show(this, ex.Message, "Inquadra"); break; } }
    }

    private static string SafeName(string s)
    {
        foreach (var ch in System.IO.Path.GetInvalidFileNameChars()) s = s.Replace(ch, '-');
        return s;
    }

    private string? Prompt(string title, string message, string initial)
    {
        var dlg = new Window { Title = title, Width = 340, Height = 150, WindowStartupLocation = WindowStartupLocation.CenterOwner, Owner = this, ResizeMode = ResizeMode.NoResize };
        var box = new TextBox { Text = initial, Margin = new Thickness(12, 8, 12, 8) };
        var ok = new Button { Content = "OK", Width = 80, IsDefault = true, Margin = new Thickness(0, 0, 6, 0) };
        var cancel = new Button { Content = "Annulla", Width = 80, IsCancel = true };
        string? result = null;
        ok.Click += (_, _) => { result = box.Text; dlg.DialogResult = true; };
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(12) };
        buttons.Children.Add(ok); buttons.Children.Add(cancel);
        var stack = new DockPanel();
        var label = new TextBlock { Text = message, Margin = new Thickness(12, 12, 12, 0) };
        DockPanel.SetDock(label, Dock.Top);
        DockPanel.SetDock(box, Dock.Top);
        DockPanel.SetDock(buttons, Dock.Bottom);
        stack.Children.Add(label); stack.Children.Add(buttons); stack.Children.Add(box);
        dlg.Content = stack;
        box.Focus(); box.SelectAll();
        return dlg.ShowDialog() == true ? result : null;
    }
}

public sealed class LibraryItemVM
{
    public CaptureItem Item { get; }
    public string Title => Item.Title;
    public string Date => Item.CreatedAt.ToString("dd MMM yyyy HH:mm", CultureInfo.GetCultureInfo("it-IT"));
    public System.Windows.Media.Imaging.BitmapSource? Thumb { get; }
    public LibraryItemVM(CaptureItem item, LibraryStore store) { Item = item; Thumb = store.Thumbnail(item); }
}
