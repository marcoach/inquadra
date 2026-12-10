using System.IO;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Inquadra.Core;
using Inquadra.Core.Editor;

namespace Inquadra.App;

/// Headless validation of the Windows-specific layer (GDI capture, WPF rendering/encoding, PDF, library,
/// WinRT OCR). Run with `Inquadra.exe --selftest`. Returns a non-zero exit code on failure.
internal static class SelfTest
{
    private static int _fail;
    private static readonly System.Text.StringBuilder Log = new();

    /// Prints the process/thread DPI awareness and system DPI, to diagnose capture-size issues on scaled
    /// displays. Awareness 2 = per-monitor (physical-pixel capture); 1 = system; 0 = unaware (virtualized).
    public static int DpiProbe()
    {
        int aw = Native.GetAwarenessFromDpiAwarenessContext(Native.GetThreadDpiAwarenessContext());
        string name = aw switch { Native.DPI_AWARENESS_PER_MONITOR_AWARE => "PER_MONITOR", Native.DPI_AWARENESS_SYSTEM_AWARE => "SYSTEM", Native.DPI_AWARENESS_UNAWARE => "UNAWARE", _ => "?" };
        var sb = new System.Text.StringBuilder();
        sb.AppendLine($"DPI awareness = {aw} ({name})");
        sb.AppendLine($"System DPI = {Native.GetDpiForSystem()} (scale {Native.GetDpiForSystem() / 96.0:0.##})");
        Native.GetCursorPos(out var cur);
        sb.AppendLine($"Cursor = {cur.X},{cur.Y}");
        var monitors = ScreenCapture.Monitors();
        for (int i = 0; i < monitors.Count; i++)
        {
            var m = monitors[i];
            sb.AppendLine($"Monitor {i}: pos=({m.Bounds.X},{m.Bounds.Y}) size={m.Bounds.Width}x{m.Bounds.Height} scale={m.Scale:0.##}");
            var mi = new Native.MONITORINFOEX { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<Native.MONITORINFOEX>() };
            if (m.Handle != IntPtr.Zero && Native.GetMonitorInfoEx(m.Handle, ref mi) && !string.IsNullOrEmpty(mi.szDevice))
            {
                IntPtr dc = Native.CreateDC(null, mi.szDevice, null, IntPtr.Zero);
                if (dc != IntPtr.Zero)
                {
                    try
                    {
                        int hr = Native.GetDeviceCaps(dc, Native.HORZRES), vr = Native.GetDeviceCaps(dc, Native.VERTRES);
                        int dhr = Native.GetDeviceCaps(dc, Native.DESKTOPHORZRES), dvr = Native.GetDeviceCaps(dc, Native.DESKTOPVERTRES);
                        sb.AppendLine($"  device={mi.szDevice} HORZRES={hr}x{vr} DESKTOPRES={dhr}x{dvr}");
                    }
                    finally { Native.DeleteDC(dc); }
                }
            }
        }
        string text = sb.ToString();
        // The app is a WinExe with no console, so write a file AND show a dialog instead of Console output.
        try { File.WriteAllText(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "inquadra-dpi.txt"), text); } catch { }
        try { MessageBox.Show(text, "Inquadra — DPI probe"); } catch { }
        return 0;
    }

    private static void Line(string s) { Console.WriteLine(s); Log.AppendLine(s); }

    public static int Run()
    {
        DocumentRenderer.InstallTextMeasurer();
        Check("GDI capture", CaptureWorks);
        Check("Render + PNG/JPEG/PDF encode", RenderEncodeWorks);
        Check("Library add/search/edit/delete", LibraryWorks);
        Check("Stitch two frames", StitchWorks);
        Check("WinRT OCR", OcrWorks);  // may warn if no language pack
        Check("Global hotkey with Win key (Ctrl+Win+A)", HotkeyWinKeyWorks);
        Line(_fail == 0 ? "\nSELFTEST: ALL PASSED" : $"\nSELFTEST: {_fail} FAILED");
        try { File.WriteAllText(Path.Combine(Path.GetTempPath(), "inquadra-selftest.log"), Log.ToString()); } catch { }
        return _fail == 0 ? 0 : 1;
    }

    private static void Check(string name, Func<string?> test)
    {
        try
        {
            var warn = test();
            Line($"  [OK]   {name}{(warn != null ? "  (" + warn + ")" : "")}");
        }
        catch (Exception ex)
        {
            _fail++;
            Line($"  [FAIL] {name}: {ex.Message}");
        }
    }

    private static string? CaptureWorks()
    {
        var mon = ScreenCapture.Monitors();
        if (mon.Count == 0) throw new Exception("no monitors");
        var img = ScreenCapture.CaptureRegion((int)mon[0].Bounds.X, (int)mon[0].Bounds.Y, 200, 100);
        if (img == null || img.Width != 200 || img.Height != 100) throw new Exception("capture returned wrong size");
        return $"{mon.Count} monitor(s), scale {mon[0].Scale:0.##}";
    }

    private static BitmapSource SolidBitmap(int w, int h, Color c)
    {
        var dv = new DrawingVisual();
        using (var dc = dv.RenderOpen()) dc.DrawRectangle(new SolidColorBrush(c), null, new Rect(0, 0, w, h));
        var rtb = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
        rtb.Render(dv);
        rtb.Freeze();
        return rtb;
    }

    private static string? RenderEncodeWorks()
    {
        var original = SolidBitmap(300, 200, Colors.White);
        var pixels = ImageBridge.ToPixelImage(original);
        var doc = new Document(new SizeD(300, 200));
        doc.Annotations.Add(new Annotation(AnnotationKind.Rectangle) { Start = new PointD(20, 20), End = new PointD(120, 90), Color = RgbaColor.Red, StrokeWidth = 6 });
        doc.Annotations.Add(new Annotation(AnnotationKind.Arrow) { Start = new PointD(150, 40), End = new PointD(260, 120), Color = RgbaColor.Blue, StrokeWidth = 5 });
        doc.Annotations.Add(new Annotation(AnnotationKind.Step) { Start = new PointD(60, 150), Number = 1, Color = RgbaColor.Green, StrokeWidth = 4 });
        doc.Annotations.Add(new Annotation(AnnotationKind.Text) { Start = new PointD(140, 150), Text = "Ciao", FontSize = 24, Color = RgbaColor.Black, TextBackground = true });
        doc.Annotations.Add(new Annotation(AnnotationKind.Blur) { Start = new PointD(200, 20), End = new PointD(280, 80), BlurMode = BlurMode.Pixelate, BlurAmount = 10 });
        var rendered = DocumentRenderer.Render(original, pixels, doc);
        if (rendered.PixelWidth != 300 || rendered.PixelHeight != 200) throw new Exception("render size wrong");

        var png = ImageBridge.Encode(rendered, ExportFormat.Png);
        if (!(png[0] == 0x89 && png[1] == 0x50)) throw new Exception("not a PNG");
        var jpg = ImageBridge.Encode(rendered, ExportFormat.Jpeg);
        if (!(jpg[0] == 0xFF && jpg[1] == 0xD8)) throw new Exception("not a JPEG");
        var pdf = ImageBridge.Encode(rendered, ExportFormat.Pdf);
        if (!(pdf[0] == (byte)'%' && pdf[1] == (byte)'P' && pdf[2] == (byte)'D' && pdf[3] == (byte)'F')) throw new Exception("not a PDF");

        // crop
        doc.CropRect = new RectD(20, 10, 100, 50);
        var cropped = DocumentRenderer.Render(original, pixels, doc);
        if (cropped.PixelWidth != 100 || cropped.PixelHeight != 50) throw new Exception("crop size wrong");
        return $"png {png.Length}B, jpg {jpg.Length}B, pdf {pdf.Length}B";
    }

    private static string? LibraryWorks()
    {
        var dir = Path.Combine(Path.GetTempPath(), "InquadraSelfTest-" + Guid.NewGuid().ToString("N"));
        try
        {
            var store = new LibraryStore(dir);
            var item = store.Add(SolidBitmap(40, 30, Colors.CornflowerBlue), CaptureMode.Area);
            if (store.Items.Count != 1) throw new Exception("add failed");
            var e = item.Clone(); e.Title = "Perché è così"; e.Tags = new() { "Fattura", "lavoro" };
            store.Update(e);
            if (store.Search("fattura").Count != 1) throw new Exception("tag search failed");
            if (store.Search("cosi").Count != 1) throw new Exception("diacritic search failed");
            store.SaveEdit(item.Id, SolidBitmap(50, 20, Colors.Orange), System.Text.Encoding.UTF8.GetBytes("{}"));
            var reloaded = new LibraryStore(dir);
            if (reloaded.Items.Count != 1 || reloaded.Items[0].EditedFile == null) throw new Exception("reload/edit failed");
            if (reloaded.DisplayImage(reloaded.Items[0])?.PixelWidth != 50) throw new Exception("display image wrong");
            store.Delete(item.Id);
            if (store.Items.Count != 0) throw new Exception("delete failed");
            return "persisted + reloaded";
        }
        finally { try { Directory.Delete(dir, true); } catch { } }
    }

    private static string? StitchWorks()
    {
        // Two 200x200 frames from a taller noise image, scrolled by 60px.
        var rnd = new Random(5);
        int w = 200, tall = 400;
        var big = new byte[w * tall * 4];
        for (int i = 0; i < big.Length; i += 4) { big[i] = (byte)rnd.Next(256); big[i + 1] = (byte)rnd.Next(256); big[i + 2] = (byte)rnd.Next(256); big[i + 3] = 255; }
        PixelImage Win(int y) { var d = new byte[w * 200 * 4]; Array.Copy(big, y * w * 4, d, 0, w * 200 * 4); return new PixelImage(w, 200, d); }
        var outImg = new OverlapStitcher().Stitch(new[] { Win(0), Win(60), Win(120) });
        if (outImg == null || outImg.Height != 320) throw new Exception($"stitched height {outImg?.Height} != 320");
        return $"{outImg.Width}x{outImg.Height}";
    }

    private static string? HotkeyWinKeyWorks()
    {
        using var mgr = new HotKeyManager();
        // Ctrl+Win+A registers; some Win combos are reserved by Windows (e.g. Ctrl+Win+S), which is expected.
        int id = mgr.Register(Native.MOD_CONTROL | Native.MOD_WIN, 0x41, "Ctrl+Win+A", () => { });
        if (id < 0) throw new Exception("l'OS ha rifiutato anche Ctrl+Win+A");
        mgr.Unregister(id);
        return "registrata e rilasciata (combo Win-based disponibili)";
    }

    private static string? OcrWorks()
    {
        if (!Ocr.IsAvailable) return "no OCR language installed - skipped";
        var bmp = new RenderTargetBitmap(260, 70, 96, 96, PixelFormats.Pbgra32);
        var dv = new DrawingVisual();
        using (var dc = dv.RenderOpen())
        {
            dc.DrawRectangle(Brushes.White, null, new Rect(0, 0, 260, 70));
            var ft = new System.Windows.Media.FormattedText("Ciao Mondo", System.Globalization.CultureInfo.InvariantCulture,
                FlowDirection.LeftToRight, new Typeface("Segoe UI"), 36, Brushes.Black, 1.0);
            dc.DrawText(ft, new Point(8, 8));
        }
        bmp.Render(dv);
        var text = Ocr.RecognizeAsync(ImageBridge.ToPixelImage(bmp)).GetAwaiter().GetResult();
        if (string.IsNullOrWhiteSpace(text)) throw new Exception("OCR returned empty");
        return $"recognized \"{text.Replace("\n", " ")}\"";
    }
}
