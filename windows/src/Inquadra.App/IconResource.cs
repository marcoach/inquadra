using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;

namespace Inquadra.App;

/// The application icon (ported from the macOS AppIcon), loaded once from the embedded app.ico and shared by
/// the tray and every window.
internal static class AppIcon
{
    private static readonly Uri Pack = new("pack://application:,,,/Resources/app.ico");

    private static ImageSource? _source;
    /// For WPF Window.Icon.
    public static ImageSource Source => _source ??= BitmapFrame.Create(Pack);

    /// For the WinForms tray NotifyIcon (multi-size .ico; the shell picks the right size).
    public static System.Drawing.Icon TrayIcon()
    {
        var sri = Application.GetResourceStream(Pack)!;
        using var s = sri.Stream;
        return new System.Drawing.Icon(s);
    }
}
