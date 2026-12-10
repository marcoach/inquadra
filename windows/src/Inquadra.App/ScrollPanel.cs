using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Inquadra.Core;

namespace Inquadra.App;

/// Floating panel shown after an area selection. It starts on a FIXED single capture with [Annulla] [OK]
/// [Scroll]: OK keeps the fixed shot, Scroll switches to a scrolling capture (grabbing frames) and the Scroll
/// button becomes STOP. This way a plain colour change in the region is never mistaken for a scroll — scrolling
/// only happens when the user asks for it.
public sealed class ScrollPanel : Window
{
    public enum Result { None, Cancel, Ok, Done }
    public Result Outcome { get; private set; } = Result.None;
    /// True once the user pressed Scroll: the controller then starts grabbing frames.
    public bool ScrollRequested { get; private set; }

    private readonly Image _preview = new() { Stretch = Stretch.Uniform, VerticalAlignment = VerticalAlignment.Top };
    private readonly TextBlock _status = new() { FontWeight = FontWeights.SemiBold, FontSize = 12, Foreground = Brushes.White };
    private readonly TextBlock _label;
    private readonly TextBlock _dot = new() { Text = "●", Foreground = Brushes.Red, FontSize = 13, FontWeight = FontWeights.Bold, Opacity = 0.2 };
    private readonly Button _okBtn;
    private readonly Button _scrollBtn;
    private readonly FrameworkElement _okGap;
    private readonly DispatcherTimer _blink;
    private readonly RectD _region;
    private readonly MonitorInfo _monitor;
    private bool _scrolling;

    public ScrollPanel(RectD regionGlobal, MonitorInfo monitor)
    {
        _region = regionGlobal;
        _monitor = monitor;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        ShowInTaskbar = false;
        Topmost = true;
        Background = Brushes.Transparent;
        Title = "Cattura";
        // Generous fixed size so all three buttons always fit (never clipped), independent of the selection.
        Width = 470; Height = 172;

        _label = new TextBlock
        {
            Text = "Cattura pronta. OK per salvarla, oppure Scroll per catturarne di più scorrendo.",
            TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Center,
            Foreground = Brushes.White, MaxWidth = 320,
        };

        var cancel = new Button { Content = "Annulla", MinWidth = 84, Height = 34, IsCancel = true };
        cancel.Click += (_, _) => Finish(Result.Cancel);
        _okBtn = new Button { Content = "OK", MinWidth = 74, Height = 34, Background = Brushes.SeaGreen, Foreground = Brushes.White, FontWeight = FontWeights.Bold, IsDefault = true };
        _okBtn.Click += (_, _) => Finish(Result.Ok);
        _scrollBtn = new Button { Content = "Scroll", MinWidth = 96, Height = 34, Background = Brushes.SteelBlue, Foreground = Brushes.White, FontWeight = FontWeights.Bold };
        _scrollBtn.Click += (_, _) => OnScrollOrStop();
        _okGap = new FrameworkElement { Width = 10 };

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        buttons.Children.Add(cancel);
        buttons.Children.Add(_okGap);
        buttons.Children.Add(_okBtn);
        buttons.Children.Add(new FrameworkElement { Width = 10 });
        buttons.Children.Add(_scrollBtn);

        _status.Text = "Cattura pronta";
        var statusRow = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
        statusRow.Children.Add(_dot);
        statusRow.Children.Add(new FrameworkElement { Width = 4 });
        statusRow.Children.Add(_status);

        var right = new StackPanel { Orientation = Orientation.Vertical, VerticalAlignment = VerticalAlignment.Center };
        right.Children.Add(statusRow);
        right.Children.Add(new FrameworkElement { Height = 8 });
        right.Children.Add(_label);
        right.Children.Add(new FrameworkElement { Height = 10 });
        right.Children.Add(buttons);

        var previewBorder = new Border
        {
            Width = 86, Height = 120, Margin = new Thickness(0, 0, 12, 0),
            Background = new SolidColorBrush(Color.FromArgb(64, 0, 0, 0)),
            BorderBrush = new SolidColorBrush(Color.FromArgb(90, 255, 255, 255)),
            BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(4), Child = _preview,
        };
        var row = new StackPanel { Orientation = Orientation.Horizontal, Margin = new Thickness(14, 12, 16, 12) };
        row.Children.Add(previewBorder);
        row.Children.Add(right);

        Content = new Border
        {
            Background = new SolidColorBrush(Color.FromArgb(235, 30, 30, 32)),
            CornerRadius = new CornerRadius(10), Child = row,
        };

        _blink = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(500) };
        _blink.Tick += (_, _) => { if (_scrolling) _dot.Opacity = _dot.Opacity > 0.5 ? 0.2 : 1; };

        SourceInitialized += (_, _) => Place();
    }

    private void Place()
    {
        double scale = _monitor.Scale;
        double physW = Width * scale, physH = Height * scale;
        var frame = PanelPlacement.Frame(new SizeD(physW, physH), _region, _monitor.WorkArea);
        var hwnd = new WindowInteropHelper(this).Handle;
        // This HUD is visible during the repeated frame grabs; exclude it from capture so it is never stitched.
        Native.SetWindowDisplayAffinity(hwnd, Native.WDA_EXCLUDEFROMCAPTURE);
        Native.SetWindowPos(hwnd, Native.HWND_TOPMOST, (int)frame.X, (int)frame.Y, (int)physW, (int)physH,
            Native.SWP_NOACTIVATE | Native.SWP_SHOWWINDOW);
    }

    private void OnScrollOrStop()
    {
        if (!_scrolling) StartScrolling();
        else Finish(Result.Done);
    }

    /// Switch to scrolling: OK disappears and Scroll becomes STOP. Used by the Scroll button and, for the
    /// dedicated "Cattura Scorrimento" command, straight away by the controller.
    public void StartScrolling()
    {
        if (_scrolling) return;
        _scrolling = true;
        ScrollRequested = true;
        _okBtn.Visibility = Visibility.Collapsed;
        _okGap.Visibility = Visibility.Collapsed;
        _scrollBtn.Content = "STOP";
        _scrollBtn.Background = Brushes.Firebrick;
        _label.Text = "Scorri la pagina, poi premi STOP per unire tutto.";
        _status.Text = "Scorrimento…";
        _dot.Opacity = 1;
        _blink.Start();
    }

    /// Enter/Return confirms the default action: OK while fixed, STOP once scrolling.
    public void DefaultAction() { if (_scrolling) Finish(Result.Done); else Finish(Result.Ok); }

    public void UpdatePreview(BitmapSource? image, int frames)
    {
        if (image != null) _preview.Source = image;
        if (_scrolling)
            _status.Text = frames <= 1 ? "Scorrimento…" : $"Scorrimento · {frames} fotogrammi";
    }

    public void Finish(Result r) { if (Outcome == Result.None) Outcome = r; }

    public void ClosePanel()
    {
        _blink.Stop();
        Close();
    }
}
