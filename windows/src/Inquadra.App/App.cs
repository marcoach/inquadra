using System.Windows;
using Inquadra.Core;
using WinForms = System.Windows.Forms;

namespace Inquadra.App;

public static class Program
{
    [STAThread]
    public static int Main(string[] args)
    {
        if (args.Contains("--selftest"))
            return SelfTest.Run();
        if (args.Contains("--dpiprobe"))
            return SelfTest.DpiProbe();

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        var tray = new TrayApp();
        app.Exit += (_, _) => tray.Dispose();
        tray.Start();
        app.Run();
        return 0;
    }
}

/// Menu-bar/tray application: hotkeys, capture flows, library and editor wiring. The Windows counterpart of
/// the macOS AppDelegate.
public sealed class TrayApp : IDisposable
{
    private WinForms.NotifyIcon? _tray;
    private readonly LibraryStore _store = new(LibraryStore.DefaultFolder());
    private readonly OverlapStitcher _stitcher = new();
    private readonly HotKeyManager _hotkeys = new();
    private readonly OcrResultWindow _ocrWindow = new();
    private LibraryWindow? _libraryWindow;
    private bool _isCapturing;
    private WinForms.ToolStripMenuItem? _loginItem;
    private AppSettings _settings = new();

    public void Start()
    {
        DocumentRenderer.InstallTextMeasurer();
        _settings = AppSettings.Load();
        BuildTray();
        RegisterHotkeys();
        if (_hotkeys.Failures.Count > 0)
            _tray?.ShowBalloonTip(4000, "Inquadra",
                "Alcune scorciatoie non sono disponibili (già in uso): " + string.Join(", ", _hotkeys.Failures),
                WinForms.ToolTipIcon.Warning);
        ConfigureLaunchAtLoginOnFirstRun();
    }

    private void BuildTray()
    {
        _tray = new WinForms.NotifyIcon
        {
            Icon = AppIcon.TrayIcon(),
            Visible = true,
            Text = "Inquadra",
        };
        var menu = new WinForms.ContextMenuStrip();
        void Add(string text, Action action) => menu.Items.Add(new WinForms.ToolStripMenuItem(text, null, (_, _) => action()));

        Add("Cattura Area", () => StartCaptureDeferred(CaptureMode.Area));
        Add("Cattura Finestra", () => StartCaptureDeferred(CaptureMode.Window));
        Add("Cattura Schermo intero", () => StartCaptureDeferred(CaptureMode.FullScreen));
        Add("Cattura Scorrimento", () => StartCaptureDeferred(CaptureMode.Scrolling));
        Add("Estrai testo (OCR)", StartOcrDeferred);
        menu.Items.Add(new WinForms.ToolStripSeparator());
        Add("Apri libreria", ShowLibrary);
        Add("Apri immagine…", OpenImage);
        menu.Items.Add(new WinForms.ToolStripSeparator());
        Add("Scorciatoie…", ShowHotkeySettings);
        _loginItem = new WinForms.ToolStripMenuItem("Avvia all'accesso", null, (_, _) => ToggleLaunchAtLogin());
        menu.Items.Add(_loginItem);
        menu.Items.Add(new WinForms.ToolStripSeparator());
        Add("Informazioni su Inquadra…", ShowAbout);
        Add("Esci da Inquadra", Quit);
        menu.Opening += (_, _) => RefreshLoginItem();
        _tray.ContextMenuStrip = menu;
        _tray.DoubleClick += (_, _) => ShowLibrary();
    }

    private Dictionary<string, Action> HotkeyCallbacks() => new()
    {
        ["area"] = () => StartCapture(CaptureMode.Area),
        ["window"] = () => StartCapture(CaptureMode.Window),
        ["fullscreen"] = () => StartCapture(CaptureMode.FullScreen),
        ["scrolling"] = () => StartCapture(CaptureMode.Scrolling),
        ["ocr"] = StartOcr,
        ["library"] = ShowLibrary,
    };

    private void RegisterHotkeys()
    {
        _hotkeys.UnregisterAll();
        var cbs = HotkeyCallbacks();
        foreach (var (id, label) in AppSettings.Actions)
        {
            var combo = _settings.Get(id);
            if (combo.IsEmpty) continue;
            _hotkeys.Register(combo.Mods, combo.Vk, $"{label} ({combo.Describe()})", cbs[id]);
        }
    }

    private void ShowHotkeySettings()
    {
        // Release the live hotkeys while editing so re-registering afterwards reflects true availability
        // (Windows reserves some combinations, e.g. anything with Win+S).
        _hotkeys.UnregisterAll();
        bool saved = false;
        var win = new HotkeySettingsWindow(_settings, applied =>
        {
            _settings.Hotkeys = applied;
            _settings.Save();
            saved = true;
        });
        win.Closed += (_, _) =>
        {
            RegisterHotkeys();
            if (_hotkeys.Failures.Count > 0)
                MessageBox.Show(
                    "Queste combinazioni non sono disponibili (riservate da Windows o già in uso da un'altra app) e sono state ignorate:\n\n  • "
                    + string.Join("\n  • ", _hotkeys.Failures)
                    + "\n\nApri di nuovo “Scorciatoie…” e scegline altre. Nota: le combinazioni con Win+S (come Ctrl+Win+S) sono riservate; prova ad es. Ctrl+Win+A oppure Alt+Win+S.",
                    "Inquadra", MessageBoxButton.OK, MessageBoxImage.Warning);
            else if (saved)
                _tray?.ShowBalloonTip(2500, "Inquadra", "Scorciatoie aggiornate.", WinForms.ToolTipIcon.Info);
        };
        win.Show();
        win.Activate();
    }

    // Let the tray menu close before overlays appear.
    private void StartCaptureDeferred(CaptureMode mode) =>
        Application.Current.Dispatcher.BeginInvoke(new Action(async () => { await Task.Delay(200); StartCapture(mode); }));
    private void StartOcrDeferred() =>
        Application.Current.Dispatcher.BeginInvoke(new Action(async () => { await Task.Delay(200); StartOcr(); }));

    private async void StartCapture(CaptureMode mode)
    {
        if (_isCapturing) return;
        _isCapturing = true;
        try
        {
            BitmapSourceResult result = await CaptureAsync(mode);
            if (result.Image == null) return;
            if (mode is CaptureMode.Area or CaptureMode.Scrolling)
                ImageBridge.CopyToClipboard(result.Image);
            HandleCaptured(result.Image, mode);
        }
        catch (Exception ex) { ShowError(ex); }
        finally { _isCapturing = false; }
    }

    private readonly record struct BitmapSourceResult(System.Windows.Media.Imaging.BitmapSource? Image);

    private async Task<BitmapSourceResult> CaptureAsync(CaptureMode mode)
    {
        var monitors = ScreenCapture.Monitors();
        switch (mode)
        {
            case CaptureMode.FullScreen:
            {
                var mon = ScreenCapture.MonitorUnderCursor(monitors);
                await Task.Delay(120);
                var img = ScreenCapture.CaptureRegion(mon.Bounds);
                return new(img == null ? null : ImageBridge.ToBitmapSource(img));
            }
            case CaptureMode.Window:
            {
                var sel = await new SelectionOverlay(SelectorMode.Window).RunAsync();
                if (sel?.Window is not IntPtr hwnd) return new(null);
                await Task.Delay(140);
                var img = ScreenCapture.CaptureWindow(hwnd);
                return new(img == null ? null : ImageBridge.ToBitmapSource(img));
            }
            case CaptureMode.Area:
            case CaptureMode.Scrolling:
            default:
            {
                var sel = await new SelectionOverlay(SelectorMode.Area).RunAsync();
                if (sel?.Region is not RectD region) return new(null);
                region = region.Intersection(VirtualBounds(monitors));
                if (region.IsNull) return new(null);
                var mon = ScreenCapture.MonitorAt(new PointD(region.MidX, region.MidY), monitors);
                var controller = new ScrollCaptureController(_stitcher, _hotkeys);
                var stitched = await controller.RunAsync(region, mon, autoScroll: mode == CaptureMode.Scrolling);
                return new(stitched == null ? null : ImageBridge.ToBitmapSource(stitched));
            }
        }
    }

    private static RectD VirtualBounds(List<MonitorInfo> monitors)
    {
        double minX = monitors.Min(m => m.Bounds.MinX), minY = monitors.Min(m => m.Bounds.MinY);
        double maxX = monitors.Max(m => m.Bounds.MaxX), maxY = monitors.Max(m => m.Bounds.MaxY);
        return new RectD(minX, minY, maxX - minX, maxY - minY);
    }

    private async void StartOcr()
    {
        if (_isCapturing) return;
        _isCapturing = true;
        try
        {
            var sel = await new SelectionOverlay(SelectorMode.Area).RunAsync();
            if (sel?.Region is not RectD region) return;
            await Task.Delay(120);
            var img = ScreenCapture.CaptureRegion(region);
            if (img == null) return;
            string text = await Ocr.RecognizeAsync(img);
            try { if (!string.IsNullOrEmpty(text)) Clipboard.SetText(text); } catch { }
            _ocrWindow.ShowText(text);
        }
        catch (Exception ex) { ShowError(ex); }
        finally { _isCapturing = false; }
    }

    private void OpenImage()
    {
        var dlg = new Microsoft.Win32.OpenFileDialog { Filter = "Immagini|*.png;*.jpg;*.jpeg;*.bmp;*.gif;*.tif;*.tiff|Tutti i file|*.*" };
        if (dlg.ShowDialog() != true) return;
        var img = ImageBridge.LoadFile(dlg.FileName);
        if (img == null) { ShowError(new Exception("Impossibile aprire l'immagine.")); return; }
        HandleCaptured(img, CaptureMode.Area);
    }

    private void HandleCaptured(System.Windows.Media.Imaging.BitmapSource image, CaptureMode mode)
    {
        try
        {
            var item = _store.Add(image, mode);
            Open(item);
        }
        catch (Exception ex) { ShowError(ex); }
    }

    private void Open(CaptureItem item)
    {
        var original = _store.OriginalImage(item);
        if (original == null) return;
        var id = item.Id;
        var editor = new EditorWindow(original, _store.AnnotationsData(item), item.Title,
            (rendered, data) => { try { _store.SaveEdit(id, rendered, data); } catch (Exception ex) { ShowError(ex); } });
        editor.Show();
        editor.Activate();
    }

    private AboutWindow? _about;
    private void ShowAbout()
    {
        if (_about == null) { _about = new AboutWindow(); _about.Closed += (_, _) => _about = null; }
        _about.Show();
        _about.Activate();
    }

    private void ShowLibrary()
    {
        if (_libraryWindow == null)
        {
            _libraryWindow = new LibraryWindow(_store, Open);
            _libraryWindow.Closed += (_, _) => _libraryWindow = null;
        }
        _libraryWindow.ShowLibrary();
    }

    // MARK: launch at login

    private void ConfigureLaunchAtLoginOnFirstRun()
    {
        const string flagKey = @"Software\Inquadra";
        using var key = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(flagKey);
        if (key?.GetValue("ConfiguredLogin") == null)
        {
            key?.SetValue("ConfiguredLogin", 1);
            try { LaunchAtLogin.SetEnabled(true); } catch { }
        }
        RefreshLoginItem();
    }

    private void RefreshLoginItem() { if (_loginItem != null) _loginItem.Checked = LaunchAtLogin.IsEnabled; }
    private void ToggleLaunchAtLogin() { try { LaunchAtLogin.Toggle(); } catch (Exception ex) { ShowError(ex); } RefreshLoginItem(); }

    private void ShowError(Exception ex) => MessageBox.Show(ex.Message, "Inquadra", MessageBoxButton.OK, MessageBoxImage.Warning);

    private void Quit() { Dispose(); Application.Current.Shutdown(); }

    public void Dispose()
    {
        _hotkeys.Dispose();
        if (_tray != null) { _tray.Visible = false; _tray.Dispose(); _tray = null; }
    }
}
