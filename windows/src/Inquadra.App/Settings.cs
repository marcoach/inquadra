using System.IO;
using System.Text.Json;
using System.Windows.Input;

namespace Inquadra.App;

/// A global-hotkey combination stored as Win32 values (modifier bitmask + virtual-key code).
public sealed class HotkeyCombo
{
    public uint Mods { get; set; }
    public uint Vk { get; set; }

    public HotkeyCombo() { }
    public HotkeyCombo(uint mods, uint vk) { Mods = mods; Vk = vk; }

    public bool IsEmpty => Vk == 0;

    /// Human-readable label, e.g. "Ctrl+Shift+1".
    public string Describe()
    {
        if (IsEmpty) return "(nessuna)";
        var parts = new List<string>();
        if ((Mods & Native.MOD_CONTROL) != 0) parts.Add("Ctrl");
        if ((Mods & Native.MOD_ALT) != 0) parts.Add("Alt");
        if ((Mods & Native.MOD_SHIFT) != 0) parts.Add("Shift");
        if ((Mods & Native.MOD_WIN) != 0) parts.Add("Win");
        parts.Add(KeyName(KeyInterop.KeyFromVirtualKey((int)Vk)));
        return string.Join("+", parts);
    }

    private static string KeyName(Key k) => k switch
    {
        >= Key.D0 and <= Key.D9 => ((char)('0' + (k - Key.D0))).ToString(),
        >= Key.NumPad0 and <= Key.NumPad9 => "Num" + (k - Key.NumPad0),
        _ => k.ToString(),
    };

    /// Build from a WPF key press; returns null for a pure modifier key.
    public static HotkeyCombo? FromKey(Key key, ModifierKeys mods)
    {
        if (key is Key.LeftCtrl or Key.RightCtrl or Key.LeftShift or Key.RightShift
            or Key.LeftAlt or Key.RightAlt or Key.LWin or Key.RWin or Key.System or Key.None)
            return null;
        uint m = 0;
        if (mods.HasFlag(ModifierKeys.Control)) m |= Native.MOD_CONTROL;
        if (mods.HasFlag(ModifierKeys.Alt)) m |= Native.MOD_ALT;
        if (mods.HasFlag(ModifierKeys.Shift)) m |= Native.MOD_SHIFT;
        if (mods.HasFlag(ModifierKeys.Windows)) m |= Native.MOD_WIN;
        int vk = KeyInterop.VirtualKeyFromKey(key);
        if (vk == 0) return null;
        return new HotkeyCombo(m, (uint)vk);
    }
}

/// Persisted user settings (currently the customizable global hotkeys). Stored as JSON under
/// %APPDATA%\Inquadra\settings.json.
public sealed class AppSettings
{
    public Dictionary<string, HotkeyCombo> Hotkeys { get; set; } = new();

    public static readonly (string Id, string Label)[] Actions =
    {
        ("area", "Cattura Area"),
        ("window", "Cattura Finestra"),
        ("fullscreen", "Cattura Schermo intero"),
        ("scrolling", "Cattura Scorrimento"),
        ("ocr", "Estrai testo (OCR)"),
        ("library", "Apri libreria"),
    };

    public static Dictionary<string, HotkeyCombo> Defaults()
    {
        uint cs = Native.MOD_CONTROL | Native.MOD_SHIFT;
        return new Dictionary<string, HotkeyCombo>
        {
            ["area"] = new(cs, 0x31),        // Ctrl+Shift+1
            ["window"] = new(cs, 0x32),      // Ctrl+Shift+2
            ["fullscreen"] = new(cs, 0x33),  // Ctrl+Shift+3
            ["scrolling"] = new(cs, 0x34),   // Ctrl+Shift+4
            ["ocr"] = new(cs, 0x35),         // Ctrl+Shift+5
            ["library"] = new(cs, 0x4C),     // Ctrl+Shift+L
        };
    }

    public HotkeyCombo Get(string id) =>
        Hotkeys.TryGetValue(id, out var c) && c != null ? c : Defaults()[id];

    // Persistence

    private static string FilePath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Inquadra", "settings.json");

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(FilePath))
            {
                var s = JsonSerializer.Deserialize<AppSettings>(File.ReadAllText(FilePath));
                if (s != null) { s.FillDefaults(); return s; }
            }
        }
        catch { /* fall back to defaults */ }
        var fresh = new AppSettings { Hotkeys = Defaults() };
        return fresh;
    }

    private void FillDefaults()
    {
        var d = Defaults();
        foreach (var (id, _) in Actions)
            if (!Hotkeys.ContainsKey(id) || Hotkeys[id] == null || Hotkeys[id].IsEmpty)
                Hotkeys[id] = d[id];
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(this, new JsonSerializerOptions { WriteIndented = true }));
        }
        catch { /* non-fatal */ }
    }
}
