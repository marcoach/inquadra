using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

namespace Inquadra.App;

/// Shows OCR-extracted text (editable) with a Copy button. The text is already on the clipboard when this
/// appears; the button re-copies any edits.
public sealed class OcrResultWindow : Window
{
    private readonly TextBox _text = new()
    {
        AcceptsReturn = true, AcceptsTab = true, TextWrapping = TextWrapping.Wrap,
        VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        FontFamily = new FontFamily("Consolas"), FontSize = 13,
    };

    public OcrResultWindow()
    {
        Title = "Testo estratto";
        Icon = AppIcon.Source;
        Width = 480; Height = 340;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        var copy = new Button { Content = "Copia negli appunti", Width = 160, Height = 30, HorizontalAlignment = HorizontalAlignment.Right, IsDefault = true };
        copy.Click += (_, _) => { try { Clipboard.SetText(_text.Text); } catch { } };

        var grid = new Grid { Margin = new Thickness(12) };
        grid.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var border = new Border { BorderBrush = Brushes.Gray, BorderThickness = new Thickness(1), Child = _text, Margin = new Thickness(0, 0, 0, 8) };
        Grid.SetRow(border, 0);
        Grid.SetRow(copy, 1);
        grid.Children.Add(border);
        grid.Children.Add(copy);
        Content = grid;
    }

    public void ShowText(string text)
    {
        _text.Text = string.IsNullOrEmpty(text) ? "(nessun testo riconosciuto)" : text;
        Show();
        Activate();
    }
}
