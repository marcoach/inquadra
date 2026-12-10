using System.Windows.Threading;
using Inquadra.Core;

namespace Inquadra.App;

/// Captures frames while the user scrolls the chosen region, de-duplicates them, shows a live stitched
/// preview, and stitches the full result on STOP (or Enter). Esc cancels.
public sealed class ScrollCaptureController
{
    private const int MaxFrames = 90;
    // Capture often so consecutive frames overlap heavily — small per-step shifts stitch most reliably.
    private static readonly TimeSpan Interval = TimeSpan.FromMilliseconds(150);

    private readonly IImageStitching _stitcher;
    private readonly HotKeyManager _hotkeys;

    public ScrollCaptureController(IImageStitching stitcher, HotKeyManager hotkeys)
    {
        _stitcher = stitcher;
        _hotkeys = hotkeys;
    }

    public async Task<PixelImage?> RunAsync(RectD regionGlobal, MonitorInfo monitor, bool autoScroll = false)
    {
        var panel = new ScrollPanel(regionGlobal, monitor);
        var border = new RegionBorder(regionGlobal, monitor);
        panel.Show();
        border.Show();

        // Temporary plain Enter/Esc global hotkeys (like the macOS flow) so the user can finish while the
        // scrolled window keeps focus. Enter confirms the default action (OK while fixed, STOP once scrolling).
        int idEnter = _hotkeys.Register(0, 0x0D, "Invio", () => panel.DefaultAction());                   // VK_RETURN
        int idEsc = _hotkeys.Register(0, 0x1B, "Esc", () => panel.Finish(ScrollPanel.Result.Cancel));     // VK_ESCAPE

        var frames = new List<PixelImage>();
        var smallFrames = new List<PixelImage>();
        byte[]? lastSig = null;
        bool previewBusy = false;

        void RefreshPreview()
        {
            panel.UpdatePreview(null, frames.Count);
            if (previewBusy || smallFrames.Count == 0) return;
            previewBusy = true;
            var snapshot = new List<PixelImage>(smallFrames);
            Task.Run(() => snapshot.Count == 1 ? snapshot[0] : _stitcher.Stitch(snapshot))
                .ContinueWith(t =>
                {
                    previewBusy = false;
                    if (panel.Outcome == ScrollPanel.Result.None && t.Result != null)
                        panel.UpdatePreview(ImageBridge.ToBitmapSource(t.Result), frames.Count);
                }, TaskScheduler.FromCurrentSynchronizationContext());
        }

        void Add(PixelImage img)
        {
            var sig = FrameDedupe.Signature(img);
            if (sig != null && lastSig != null && FrameDedupe.AreIdentical(sig, lastSig)) return;
            frames.Add(img);
            lastSig = sig;
            var small = Downscale(img, 120);
            if (small != null) smallFrames.Add(small);
            RefreshPreview();
        }

        PixelImage? Grab() => ScreenCapture.CaptureRegionOnMonitor(regionGlobal, monitor);

        try
        {
            await Task.Delay(150);   // let overlays disappear

            // 1) Fixed capture first — this is the result unless the user asks to scroll. It also becomes the
            //    first frame of a scroll (Snagit-style: the initial view, then scrolled content appended).
            var first = Grab();
            if (first != null) Add(first);

            // The dedicated "Cattura Scorrimento" command begins scrolling straight away; "Cattura Area"
            // starts fixed and only scrolls if the user presses Scroll.
            if (autoScroll) panel.StartScrolling();

            // 2) Wait on the fixed shot: OK keeps it, Scroll starts scrolling, Annulla/Esc cancels.
            while (panel.Outcome == ScrollPanel.Result.None && !panel.ScrollRequested)
                await Task.Delay(40);
            if (panel.Outcome == ScrollPanel.Result.Cancel) return null;
            if (panel.Outcome == ScrollPanel.Result.Ok)
                return frames.Count > 0 ? frames[0] : null;

            // 3) Scrolling: keep grabbing until STOP (Done) or cancel.
            while (panel.Outcome == ScrollPanel.Result.None)
            {
                var f = Grab();
                if (f != null) Add(f);
                if (frames.Count >= MaxFrames) panel.Finish(ScrollPanel.Result.Done);
                if (panel.Outcome != ScrollPanel.Result.None) break;
                await Task.Delay(Interval);
            }
            if (panel.Outcome != ScrollPanel.Result.Done) return null;
            if (frames.Count < MaxFrames) { var last = Grab(); if (last != null) Add(last); }
        }
        finally
        {
            _hotkeys.Unregister(idEnter);
            _hotkeys.Unregister(idEsc);
            panel.ClosePanel();
            border.Close();
        }

        if (frames.Count == 0) return null;
        if (frames.Count == 1) return frames[0];
        var captured = new List<PixelImage>(frames);
        return await Task.Run(() => _stitcher.Stitch(captured));
    }

    private static PixelImage? Downscale(PixelImage img, int targetWidth)
    {
        if (img.Width <= 0 || img.Height <= 0) return null;
        int w = Math.Min(targetWidth, img.Width);
        int h = Math.Max(1, (int)Math.Round((double)img.Height * w / img.Width));
        var outBuf = new byte[w * h * 4];
        for (int oy = 0; oy < h; oy++)
        {
            int sy = Math.Min(img.Height - 1, oy * img.Height / h);
            for (int ox = 0; ox < w; ox++)
            {
                int sx = Math.Min(img.Width - 1, ox * img.Width / w);
                int sp = (sy * img.Width + sx) * 4, dp = (oy * w + ox) * 4;
                outBuf[dp] = img.Rgba[sp]; outBuf[dp + 1] = img.Rgba[sp + 1];
                outBuf[dp + 2] = img.Rgba[sp + 2]; outBuf[dp + 3] = 255;
            }
        }
        return new PixelImage(w, h, outBuf);
    }
}
