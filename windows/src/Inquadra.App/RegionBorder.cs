using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Inquadra.Core;

namespace Inquadra.App;

/// A thin red frame drawn just outside the captured region during a scrolling capture. Click-through.
internal sealed class RegionBorder : Window
{
    private const int Thickness = 3;
    private readonly RectD _region;
    private readonly MonitorInfo _monitor;

    public RegionBorder(RectD regionGlobal, MonitorInfo monitor)
    {
        _region = regionGlobal;
        _monitor = monitor;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        ShowInTaskbar = false;
        ShowActivated = false;
        Topmost = true;
        IsHitTestVisible = false;
        Title = "Inquadra";

        double t = Thickness;
        Content = new System.Windows.Shapes.Rectangle
        {
            Stroke = new SolidColorBrush(Color.FromArgb(217, 220, 40, 40)),
            StrokeThickness = t,
            Fill = Brushes.Transparent,
        };

        SourceInitialized += (_, _) =>
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            int ex = Native.GetWindowLong(hwnd, Native.GWL_EXSTYLE);
            // Make it click-through and not focus-stealing.
            NativeSetExStyle(hwnd, ex | Native.WS_EX_TRANSPARENT | Native.WS_EX_NOACTIVATE | Native.WS_EX_TOOLWINDOW);
            // The red region border is on screen throughout a scrolling capture — exclude it from the grab so
            // it never appears in the stitched result.
            Native.SetWindowDisplayAffinity(hwnd, Native.WDA_EXCLUDEFROMCAPTURE);
            double tp = Thickness * _monitor.Scale;
            Native.SetWindowPos(hwnd, Native.HWND_TOPMOST,
                (int)(_region.X - tp), (int)(_region.Y - tp),
                (int)(_region.Width + 2 * tp), (int)(_region.Height + 2 * tp),
                Native.SWP_NOACTIVATE | Native.SWP_SHOWWINDOW);
        };
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern int SetWindowLong(IntPtr hwnd, int index, int value);
    private static void NativeSetExStyle(IntPtr hwnd, int value) => SetWindowLong(hwnd, Native.GWL_EXSTYLE, value);
}
