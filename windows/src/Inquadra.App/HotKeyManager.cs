using System.Windows.Interop;

namespace Inquadra.App;

/// Registers global hotkeys via RegisterHotKey and dispatches WM_HOTKEY through a message-only HwndSource.
public sealed class HotKeyManager : IDisposable
{
    private readonly HwndSource _source;
    private readonly Dictionary<int, Action> _handlers = new();
    private readonly Dictionary<int, (uint mods, uint vk)> _llCombos = new();
    private LowLevelHotKeys? _ll;
    private int _nextId = 1;
    public List<string> Failures { get; } = new();

    public HotKeyManager()
    {
        var parameters = new HwndSourceParameters("InquadraHotKeys")
        {
            Width = 0, Height = 0, WindowStyle = 0,
            ParentWindow = new IntPtr(-3), // HWND_MESSAGE
        };
        _source = new HwndSource(parameters);
        _source.AddHook(WndProc);
    }

    public IntPtr Handle => _source.Handle;

    /// vk: virtual-key code; modifiers: MOD_* flags. Returns the hotkey id (for Unregister), or -1 if the OS
    /// refuses the combination (e.g. already taken by another app); a failure label is recorded.
    public int Register(uint modifiers, uint vk, string label, Action handler)
    {
        int id = _nextId++;
        if (Native.RegisterHotKey(_source.Handle, id, modifiers | Native.MOD_NOREPEAT, vk))
        {
            _handlers[id] = handler;
            return id;
        }
        // RegisterHotKey refused the combo (reserved by Windows, e.g. the Win+S family, or already taken).
        // Fall back to a low-level keyboard hook, which can intercept even OS-reserved combinations — the
        // technique Snagit uses so its shortcuts work regardless of what the shell claims.
        _ll ??= new LowLevelHotKeys();
        if (_ll.Register(modifiers, vk, handler))
        {
            _llCombos[id] = (modifiers, vk);
            return id;
        }
        Failures.Add(label);
        return -1;
    }

    public void Unregister(int id)
    {
        if (id < 0) return;
        if (_handlers.Remove(id)) Native.UnregisterHotKey(_source.Handle, id);
        else if (_llCombos.Remove(id, out var c)) _ll?.Unregister(c.mods, c.vk);
    }

    /// Releases every registered hotkey (used before re-registering a changed configuration).
    public void UnregisterAll()
    {
        foreach (var id in new List<int>(_handlers.Keys)) Native.UnregisterHotKey(_source.Handle, id);
        _handlers.Clear();
        _ll?.UnregisterAll();
        _llCombos.Clear();
        Failures.Clear();
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == Native.WM_HOTKEY && _handlers.TryGetValue(wParam.ToInt32(), out var action))
        {
            handled = true;
            action();
        }
        return IntPtr.Zero;
    }

    public void Dispose()
    {
        foreach (var id in _handlers.Keys) Native.UnregisterHotKey(_source.Handle, id);
        _handlers.Clear();
        _ll?.Dispose();
        _ll = null;
        _llCombos.Clear();
        _source.RemoveHook(WndProc);
        _source.Dispose();
    }
}
