using Inquadra.Core;

namespace Inquadra.App;

public sealed record TopWindow(IntPtr Handle, RectD Frame);

/// Enumerates on-screen top-level windows of other processes, front-to-back, with frames in physical pixels.
public static class WindowList
{
    public static List<TopWindow> Enumerate()
    {
        uint ownPid = (uint)Environment.ProcessId;
        var result = new List<TopWindow>();
        Native.EnumWindows((hwnd, _) =>
        {
            if (!Native.IsWindowVisible(hwnd)) return true;
            long style = (uint)Native.GetWindowLong(hwnd, Native.GWL_STYLE);
            if ((style & Native.WS_CHILD) != 0) return true;
            int ex = Native.GetWindowLong(hwnd, Native.GWL_EXSTYLE);
            if ((ex & Native.WS_EX_TOOLWINDOW) != 0) return true;

            // Skip cloaked (e.g. background UWP) windows.
            if (Native.DwmGetWindowAttribute(hwnd, Native.DWMWA_CLOAKED, out var cloaked, 4) == 0 && cloaked.Left != 0)
                return true;

            Native.GetWindowThreadProcessId(hwnd, out uint pid);
            if (pid == ownPid) return true;

            var f = ScreenCapture.WindowFrame(hwnd);
            if (f.Width <= 20 || f.Height <= 20) return true;
            result.Add(new TopWindow(hwnd, new RectD(f.Left, f.Top, f.Width, f.Height)));
            return true;
        }, IntPtr.Zero);
        return result;   // EnumWindows yields front-to-back Z order
    }
}
