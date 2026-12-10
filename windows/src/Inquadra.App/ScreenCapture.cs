using Inquadra.Core;

namespace Inquadra.App;

/// A physical-pixel monitor rectangle on the virtual desktop, plus its DPI scale.
public sealed record MonitorInfo(RectD Bounds, RectD WorkArea, double Scale, IntPtr Handle);

/// Screen/window capture via GDI BitBlt and PrintWindow. Dependency-free and DPI-correct because it works
/// entirely in physical pixels. Our own overlay windows are ordered out and a short settle precedes capture.
public static class ScreenCapture
{
    public static List<MonitorInfo> Monitors()
    {
        var list = new List<MonitorInfo>();
        Native.EnumDisplayMonitors(IntPtr.Zero, IntPtr.Zero, (IntPtr h, IntPtr _, ref Native.RECT _, IntPtr _) =>
        {
            var mi = new Native.MONITORINFO { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<Native.MONITORINFO>() };
            if (Native.GetMonitorInfo(h, ref mi))
            {
                double scale = 1;
                if (Native.GetDpiForMonitor(h, Native.MDT_EFFECTIVE_DPI, out uint dx, out _) == 0 && dx > 0)
                    scale = dx / 96.0;
                list.Add(new MonitorInfo(
                    new RectD(mi.rcMonitor.Left, mi.rcMonitor.Top, mi.rcMonitor.Width, mi.rcMonitor.Height),
                    new RectD(mi.rcWork.Left, mi.rcWork.Top, mi.rcWork.Width, mi.rcWork.Height),
                    scale, h));
            }
            return true;
        }, IntPtr.Zero);
        return list;
    }

    public static MonitorInfo MonitorAt(PointD p, List<MonitorInfo> monitors) =>
        monitors.FirstOrDefault(m => m.Bounds.Contains(p)) ?? monitors[0];

    public static MonitorInfo MonitorUnderCursor(List<MonitorInfo> monitors)
    {
        Native.GetCursorPos(out var c);
        return MonitorAt(new PointD(c.X, c.Y), monitors);
    }

    /// Captures a physical-pixel rectangle of the desktop into an RGBA PixelImage, using the shared desktop
    /// DC. Correct on a single monitor and on a uniform-DPI desktop; prefer CaptureRegionOnMonitor when the
    /// region's monitor is known, so mixed-DPI multi-monitor desktops capture the right pixels.
    public static PixelImage? CaptureRegion(int x, int y, int w, int h)
    {
        if (w <= 0 || h <= 0) return null;
        IntPtr desktop = Native.GetDesktopWindow();
        IntPtr srcDC = Native.GetWindowDC(desktop);
        try { return CaptureFromDC(srcDC, x, y, w, h); }
        finally { Native.ReleaseDC(desktop, srcDC); }
    }

    public static PixelImage? CaptureRegion(RectD physical) =>
        CaptureRegion((int)Math.Round(physical.X), (int)Math.Round(physical.Y),
                      (int)Math.Round(physical.Width), (int)Math.Round(physical.Height));

    /// DPI-correct capture of a region that lies on a single monitor. On a mixed-DPI multi-monitor desktop
    /// the shared desktop DC is a normalized surface, so BitBlt'ing global coordinates from it scales the
    /// content (the reported "capture bigger than the selection" bug). Here we read from the monitor's own
    /// device DC instead, mapping the global selection into that monitor's native raster via the ratio
    /// between its true pixel resolution (GetDeviceCaps) and its virtual-desktop bounds, and return the
    /// capture at native resolution. Falls back to the desktop-DC path when the region is not contained in
    /// this monitor or the device metrics are unavailable.
    public static PixelImage? CaptureRegionOnMonitor(RectD regionGlobal, MonitorInfo monitor)
    {
        if (regionGlobal.Width <= 0 || regionGlobal.Height <= 0) return null;
        if (monitor.Handle == IntPtr.Zero || !monitor.Bounds.ContainsRect(regionGlobal))
            return CaptureRegion(regionGlobal);

        // GDI device contexts are rendered in the calling thread's DPI space. With a mixed-DPI desktop, a DC
        // created under the system-DPI context maps a monitor whose scale differs from the system scale into a
        // scaled coordinate space (the "capture bigger/smaller than the selection" bug). Pin the thread to
        // per-monitor-v2 for the capture so every monitor's DC is its own native raster at 1:1.
        IntPtr prevCtx = Native.SetThreadDpiAwarenessContext(Native.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        try
        {
            var mi = new Native.MONITORINFOEX { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<Native.MONITORINFOEX>() };
            if (!Native.GetMonitorInfoEx(monitor.Handle, ref mi) || string.IsNullOrEmpty(mi.szDevice))
                return CaptureRegion(regionGlobal);

            IntPtr dc = Native.CreateDC(null, mi.szDevice, null, IntPtr.Zero);
            if (dc == IntPtr.Zero) return CaptureRegion(regionGlobal);
            try
            {
                int nativeW = Native.GetDeviceCaps(dc, Native.HORZRES);
                int nativeH = Native.GetDeviceCaps(dc, Native.VERTRES);
                double bw = monitor.Bounds.Width, bh = monitor.Bounds.Height;
                if (nativeW <= 0 || nativeH <= 0 || bw <= 0 || bh <= 0)
                    return CaptureRegion(regionGlobal);

                // bounds and the native raster are both physical pixels under per-monitor-v2, so this ratio is
                // 1 on normal setups; it stays correct if a monitor ever reports a non-native desktop size.
                double sx = nativeW / bw, sy = nativeH / bh;
                int lx = (int)Math.Round((regionGlobal.X - monitor.Bounds.X) * sx);
                int ly = (int)Math.Round((regionGlobal.Y - monitor.Bounds.Y) * sy);
                int lw = (int)Math.Round(regionGlobal.Width * sx);
                int lh = (int)Math.Round(regionGlobal.Height * sy);
                if (lw <= 0 || lh <= 0) return null;
                // Clamp to the monitor's native raster so BitBlt never reads outside it.
                if (lx < 0) lx = 0;
                if (ly < 0) ly = 0;
                if (lx + lw > nativeW) lw = nativeW - lx;
                if (ly + lh > nativeH) lh = nativeH - ly;
                if (lw <= 0 || lh <= 0) return null;
                return CaptureFromDC(dc, lx, ly, lw, lh) ?? CaptureRegion(regionGlobal);
            }
            finally { Native.DeleteDC(dc); }
        }
        finally { if (prevCtx != IntPtr.Zero) Native.SetThreadDpiAwarenessContext(prevCtx); }
    }

    /// BitBlt a rectangle out of any source DC into a top-down 32-bpp bitmap and convert to RGBA.
    private static PixelImage? CaptureFromDC(IntPtr srcDC, int x, int y, int w, int h)
    {
        if (w <= 0 || h <= 0) return null;
        IntPtr memDC = Native.CreateCompatibleDC(srcDC);
        IntPtr bmp = Native.CreateCompatibleBitmap(srcDC, w, h);
        IntPtr old = Native.SelectObject(memDC, bmp);
        try
        {
            if (!Native.BitBlt(memDC, 0, 0, w, h, srcDC, x, y, Native.SRCCOPY | Native.CAPTUREBLT))
                return null;
            return DibToPixelImage(memDC, bmp, w, h);
        }
        finally
        {
            Native.SelectObject(memDC, old);
            Native.DeleteObject(bmp);
            Native.DeleteDC(memDC);
        }
    }

    /// Captures a single window by its DWM extended frame bounds (shadows excluded) using PrintWindow,
    /// falling back to a BitBlt of its on-screen rectangle.
    public static PixelImage? CaptureWindow(IntPtr hwnd)
    {
        var rect = WindowFrame(hwnd);
        int w = rect.Width, h = rect.Height;
        if (w <= 0 || h <= 0) return null;

        IntPtr screenDC = Native.GetWindowDC(Native.GetDesktopWindow());
        IntPtr memDC = Native.CreateCompatibleDC(screenDC);
        IntPtr bmp = Native.CreateCompatibleBitmap(screenDC, w, h);
        IntPtr old = Native.SelectObject(memDC, bmp);
        try
        {
            bool ok = Native.PrintWindow(hwnd, memDC, Native.PW_RENDERFULLCONTENT);
            if (!ok)
                Native.BitBlt(memDC, 0, 0, w, h, screenDC, rect.Left, rect.Top, Native.SRCCOPY | Native.CAPTUREBLT);
            return DibToPixelImage(memDC, bmp, w, h);
        }
        finally
        {
            Native.SelectObject(memDC, old);
            Native.DeleteObject(bmp);
            Native.DeleteDC(memDC);
            Native.ReleaseDC(Native.GetDesktopWindow(), screenDC);
        }
    }

    /// Extended frame bounds (excludes the drop shadow) in physical pixels; falls back to GetWindowRect.
    internal static Native.RECT WindowFrame(IntPtr hwnd)
    {
        if (Native.DwmGetWindowAttribute(hwnd, Native.DWMWA_EXTENDED_FRAME_BOUNDS, out var r,
                System.Runtime.InteropServices.Marshal.SizeOf<Native.RECT>()) == 0 && r.Width > 0 && r.Height > 0)
            return r;
        Native.GetWindowRect(hwnd, out var g);
        return g;
    }

    private static PixelImage DibToPixelImage(IntPtr memDC, IntPtr bmp, int w, int h)
    {
        var bi = new Native.BITMAPINFOHEADER
        {
            biSize = (uint)System.Runtime.InteropServices.Marshal.SizeOf<Native.BITMAPINFOHEADER>(),
            biWidth = w,
            biHeight = -h,          // negative: top-down rows
            biPlanes = 1,
            biBitCount = 32,
            biCompression = 0,      // BI_RGB
        };
        var buf = new byte[w * h * 4];
        Native.GetDIBits(memDC, bmp, 0, (uint)h, buf, ref bi, Native.DIB_RGB_COLORS);
        // GDI gives BGRA (alpha unused). Convert to RGBA opaque.
        for (int i = 0; i < buf.Length; i += 4)
        {
            (buf[i], buf[i + 2]) = (buf[i + 2], buf[i]);  // swap B<->R
            buf[i + 3] = 255;
        }
        return new PixelImage(w, h, buf);
    }
}
