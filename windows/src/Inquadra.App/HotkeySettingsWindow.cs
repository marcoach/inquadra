using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;

namespace Inquadra.App;

/// Lets the user rebind the global hotkeys. Each row records the next key combination pressed.
public sealed class HotkeySettingsWindow : Window
{
    private readonly Dictionary<string, HotkeyCombo> _combos;
    private readonly Action<Dictionary<string, HotkeyCombo>> _onSave;
    private readonly Dictionary<string, Button> _buttons = new();
    private string? _recording;

    public HotkeySettingsWindow(AppSettings current, Action<Dictionary<string, HotkeyCombo>> onSave)
    {
        _onSave = onSave;
        _combos = new();
        foreach (var (id, _) in AppSettings.Actions) _combos[id] = new HotkeyCombo(current.Get(id).Mods, current.Get(id).Vk);

        Title = "Scorciatoie di Inquadra";
        Icon = AppIcon.Source;
        Width = 460; SizeToContent = SizeToContent.Height;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        ResizeMode = ResizeMode.NoResize;

        var root = new StackPanel { Margin = new Thickness(16) };
        root.Children.Add(new TextBlock
        {
            Text = "Clicca su una scorciatoia e premi la nuova combinazione (con Ctrl/Alt/Shift/Win). Esc annulla. "
                 + "Nota: alcune combinazioni sono riservate da Windows (es. tutto ciò che contiene Win+S); se rifiutata, te lo segnalo al salvataggio.",
            TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 12), Foreground = Brushes.Gray,
        });

        foreach (var (id, label) in AppSettings.Actions)
        {
            var row = new Grid { Margin = new Thickness(0, 3, 0, 3) };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(180) });
            var lbl = new TextBlock { Text = label, VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(lbl, 0);
            var btn = new Button { Content = _combos[id].Describe(), Padding = new Thickness(8, 4, 8, 4), Tag = id };
            btn.Click += (_, _) => StartRecording(id);
            Grid.SetColumn(btn, 1);
            _buttons[id] = btn;
            row.Children.Add(lbl); row.Children.Add(btn);
            root.Children.Add(row);
        }

        var bar = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 16, 0, 0) };
        var reset = new Button { Content = "Ripristina predefinite", Padding = new Thickness(10, 5, 10, 5), Margin = new Thickness(0, 0, 8, 0) };
        reset.Click += (_, _) => ResetDefaults();
        var cancel = new Button { Content = "Annulla", Padding = new Thickness(10, 5, 10, 5), Margin = new Thickness(0, 0, 8, 0), IsCancel = true };
        cancel.Click += (_, _) => Close();
        var save = new Button { Content = "Salva", Padding = new Thickness(14, 5, 14, 5), IsDefault = true };
        save.Click += (_, _) => DoSave();
        bar.Children.Add(reset); bar.Children.Add(cancel); bar.Children.Add(save);
        root.Children.Add(bar);

        Content = root;
        PreviewKeyDown += OnPreviewKeyDown;
    }

    private void StartRecording(string id)
    {
        _recording = id;
        foreach (var (key, b) in _buttons) b.Content = key == id ? "Premi la combinazione…" : _combos[key].Describe();
        _buttons[id].Background = Brushes.LightGoldenrodYellow;
    }

    private void StopRecording()
    {
        var id = _recording; _recording = null;
        foreach (var (key, b) in _buttons) { b.Content = _combos[key].Describe(); b.ClearValue(BackgroundProperty); }
        _ = id;
    }

    private void OnPreviewKeyDown(object sender, KeyEventArgs e)
    {
        if (_recording == null) return;
        e.Handled = true;
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        if (key == Key.Escape) { StopRecording(); return; }
        // WPF's Keyboard.Modifiers does not report the Windows key — read its state directly so combos like
        // Ctrl+Win+S can be bound.
        var mods = Keyboard.Modifiers;
        if (Keyboard.IsKeyDown(Key.LWin) || Keyboard.IsKeyDown(Key.RWin)) mods |= ModifierKeys.Windows;
        var combo = HotkeyCombo.FromKey(key, mods);
        if (combo == null) return;   // wait for a non-modifier key
        _combos[_recording] = combo;
        StopRecording();
    }

    private void ResetDefaults()
    {
        var d = AppSettings.Defaults();
        foreach (var (id, _) in AppSettings.Actions) _combos[id] = d[id];
        StopRecording();
        foreach (var (id, b) in _buttons) b.Content = _combos[id].Describe();
    }

    private void DoSave()
    {
        // Warn on duplicates (same combo bound to two actions).
        var seen = new Dictionary<string, string>();
        foreach (var (id, label) in AppSettings.Actions)
        {
            var key = _combos[id].Mods + ":" + _combos[id].Vk;
            if (seen.TryGetValue(key, out var other))
            {
                MessageBox.Show($"La combinazione {_combos[id].Describe()} è assegnata sia a \"{other}\" sia a \"{label}\". Assegna combinazioni diverse.",
                    "Scorciatoie", MessageBoxButton.OK, MessageBoxImage.Warning);
                return;
            }
            seen[key] = label;
        }
        _onSave(new Dictionary<string, HotkeyCombo>(_combos));
        Close();
    }
}
