using System.Runtime.InteropServices;
using System.Windows;

namespace Inquadra.App;

/// Global hotkeys via a low-level keyboard hook (WH_KEYBOARD_LL). Unlike RegisterHotKey this can intercept
/// combinations Windows reserves for the shell (the Win+S family and similar), which is exactly why Snagit
/// installs such a hook. It is used ONLY as a fallback for combos RegisterHotKey refuses — the normal path
/// stays RegisterHotKey, which is lighter and plays nicely with the OS.
///
/// The hook is installed on the thread that calls SetWindowsHookEx (the WPF UI thread), and the OS invokes
/// the callback on that same thread, so handlers run on the UI thread just like WM_HOTKEY.
public sealed class LowLevelHotKeys : IDisposable
{
    private const uint ModMask = Native.MOD_CONTROL | Native.MOD_ALT | Native.MOD_SHIFT | Native.MOD_WIN;

    private readonly Dictionary<(uint mods, uint vk), Action> _combos = new();
    private readonly Native.LowLevelKeyboardProc _proc;   // kept alive so the GC never frees the callback
    private IntPtr _hook = IntPtr.Zero;

    public LowLevelHotKeys() { _proc = HookProc; }

    /// Registers a combo. Returns false if the hook could not be installed (then nothing is intercepted).
    public bool Register(uint mods, uint vk, Action handler)
    {
        _combos[(mods & ModMask, vk)] = handler;
        EnsureHook();
        return _hook != IntPtr.Zero;
    }

    public void Unregister(uint mods, uint vk)
    {
        _combos.Remove((mods & ModMask, vk));
        if (_combos.Count == 0) RemoveHook();
    }

    public void UnregisterAll()
    {
        _combos.Clear();
        RemoveHook();
    }

    private void EnsureHook()
    {
        if (_hook != IntPtr.Zero) return;
        _hook = Native.SetWindowsHookEx(Native.WH_KEYBOARD_LL, _proc, Native.GetModuleHandle(null), 0);
    }

    private void RemoveHook()
    {
        if (_hook == IntPtr.Zero) return;
        Native.UnhookWindowsHookEx(_hook);
        _hook = IntPtr.Zero;
    }

    private static uint CurrentMods()
    {
        uint m = 0;
        if (Down(Native.VK_CONTROL)) m |= Native.MOD_CONTROL;
        if (Down(Native.VK_MENU)) m |= Native.MOD_ALT;
        if (Down(Native.VK_SHIFT)) m |= Native.MOD_SHIFT;
        if (Down(Native.VK_LWIN) || Down(Native.VK_RWIN)) m |= Native.MOD_WIN;
        return m;
        static bool Down(int vk) => (Native.GetAsyncKeyState(vk) & 0x8000) != 0;
    }

    private IntPtr HookProc(int nCode, IntPtr wParam, IntPtr lParam)
    {
        if (nCode >= 0)
        {
            int msg = wParam.ToInt32();
            if (msg == Native.WM_KEYDOWN || msg == Native.WM_SYSKEYDOWN)
            {
                var data = Marshal.PtrToStructure<Native.KBDLLHOOKSTRUCT>(lParam);
                // Require the modifier set to match exactly (no extra modifiers), so a narrower combo does not
                // also fire a broader one that shares the same key.
                if (_combos.TryGetValue((CurrentMods(), data.vkCode), out var action))
                {
                    // Queue the handler rather than run it inside the hook chain, and swallow the key so the OS
                    // does not also act on a combo it reserves (e.g. open Windows Search on Win+S).
                    Application.Current?.Dispatcher.BeginInvoke(action);
                    return (IntPtr)1;
                }
            }
        }
        return Native.CallNextHookEx(_hook, nCode, wParam, lParam);
    }

    public void Dispose() => RemoveHook();
}
