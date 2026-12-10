# Snagit — Reverse Engineering Findings (ledger)

Target: `C:\Program Files\TechSmith\Snagit` (TechSmith Snagit, Windows).
Goal: learn the techniques for (1) scrolling/panoramic capture (scroll driving +
scroll-amount detection + stitching) and (2) global hotkeys, to improve the
independent WPF tool **Inquadra**. We extract *techniques* (Windows APIs,
algorithmic approach), not Snagit's code.

Legend: [OBS]=observed from binary, [INF]=inference, [?]=open question.

## Binary map (classification)

Pure managed .NET (MSIL) — fully decompilable, no native engine:
- `CaptureDotNet.dll` (1.44MB) — capture orchestration / flow. PRIMARY target.
- `SelectionUI.dll` — on-screen region selection overlay.
- `EditorDotNet.dll` (2.1MB) — editor.
- `SnagitCommonDotNet.dll` (1.99MB) — shared.
- `Interop.UIAutomationClient.dll` — UIA interop (STRONG hint: UIA used).

Mixed-mode C++/CLI (Amd64 managed metadata + native):
- `CaptureInterop.dll` (3.48MB) — native capture engine bridge.
- `SnagitCommonInterop.dll` (3.08MB).

Native C++ (needs Ghidra for decompilation; PE imports/exports/strings only otherwise):
- `TSCV.Stitching.dll` (0.12MB) — STITCHING algorithm (thin wrapper → opencv?).
- `TSCV.Selection.dll`, `TSCV.Common.dll`, `TSCV.Recognition.dll`.
- `SnagitCapture.exe` (9.46MB) — capture host (native CLR host, has .config).
- `SnagitEditor.exe` (11.16MB) — editor host.
- `SnagPriv.exe` (0.37MB) — privileged helper (hotkey/hook host?).
- `SnagitPt64.dll` (4.46MB), `CodecLib.dll`, `HdrCapture.dll`.
- Present: `RecorderSDK.Win10ScreenCapture.dll` (Windows.Graphics.Capture),
  opencv_*480.dll (OpenCV 4.8), NeoML/onnxruntime (OCR/ML, not capture).

## Checklist (ALL ANSWERED)
- [x] Q1 Scroll driving — see F1
- [x] Q2 Scroll-amount detection — see F2 (PHASE CORRELATION)
- [x] Q3 Stitching — see F3
- [x] Q4 Hotkeys — see F4 (RegisterHotKey + WH_KEYBOARD_LL hook)
- [x] Q5 Partial-region / static sidebar — see F3 (4-side BorderDetection)
- [~] Q6 Capture backend — F6 (partially; not critical)

## Findings

### F2 — Scroll-amount detection: PHASE CORRELATION (the key secret) [OBS]
`TSCV::Stitching::PhaseCorrelationTranslationDetector` (demangled C++ symbols).
Methods:
- `Translation DetectTranslation(const cv::Mat& a, const cv::Mat& b, IStitcherListener*)`
  → inter-frame 2D translation `(dx,dy)` between two consecutive frames.
- `DetectTranslationWithAlternative(a, b, Translation& alt, listener)` → best match
  PLUS an alternative candidate (disambiguation for repeating/ambiguous content).
- `vector<Translation> DetectTranslation(IImageProvider&, listener, int, int)` →
  translations across the whole captured sequence.
Error strings prove the mechanism: "Failed to perform DFT", "PerformDFT failed",
"Failed to perform IDFT", "Nearest neighbor detection failed". → FFT/DFT based =
`cv::phaseCorrelate`. Subpixel, robust to noise/white backgrounds, gives a peak
response usable as a confidence (the managed `scrollDetected` bool).
`Translation(int dx, int dy)` ctor → tracks BOTH axes (horizontal drift too).
Depends only on `opencv_core480.dll` (DFT) + `opencv_imgproc480.dll`. No feature2d
→ NOT ORB/SIFT; pure phase correlation.

### F3 — Stitching + static-border handling [OBS]
`TSCV::Stitching`: `IStitcher` ← `BasicStitcher`, `SmartStitcher`; `StitcherFactory`
(`CreateSmartStitcher(params, uint)`, `CreateStitcherWithBasicBorderDetection(params,
uint, uint)`); `StitcherParameters`; `MemoryEfficientImageProvider(path[, size])`
(streams frames from temp files for long pages); `PreviewImage(cv::Size)`;
`IStitcherListener` (live preview callback = managed `UpdateScrollingPreview`).
`BasicBorderDetection` methods: `ExtractBorders(IImageProvider&)`,
`FindContent(provider, cv::Size, Range& rows, Range& cols)` (locate the CONTENT BOX
that scrolls vs static margins), `AddBorders/CopyBorders/ApplyBorders(cv::Mat&)`
(re-apply the static top/bottom/left/right borders onto the stitched result).
Error strings: "extract top/bottom/left/right border", "find top or left content
boundary", "content box", "common borders".
→ Pipeline: detect static borders on all 4 sides → stitch only the moving content
box using phase-correlation translations → re-apply the static borders. This is the
robust general form of Inquadra's 1-D `ActiveColumns`; it also covers a static TOP
toolbar/footer, not only side columns.

### F1 — Scroll driving: auto-scroll strategy pattern + manual [OBS]
`SnagitCapture.exe`: COM `IAutoScrollOptions`/`IAutoScrollOptions2`,
`CAutoScrollHUDController`. `SnagPriv.exe` (privileged helper) holds the engine:
`IAutoscrollStrategy` ← `CAutoscrollStrategies` with per-app strategies
`CAutoscrollInternetExplorerStrategy`, `CAutoscrollFirefoxMSAAStrategy` (**MSAA /
accessibility**), methods `CanHandleWindow`/`Init` (leaked path
`...\SnagPriv\AutoscrollInternetExplorer.cpp`). Generic fallback drives scrolling
with `SendMessageW`/`PostMessageW` (WM_MOUSEWHEEL/WM_VSCROLL). Manual/panoramic mode
uses a low-level MOUSE hook (`SetWindowsHookEx` + `LowLevelMouseProc` in
`CaptureDotNet.dll`) to detect the user's wheel while they scroll.
→ Snagit drives the scroll where it can, but ALWAYS measures the real pixel delta
from the images (phase correlation): wheel ticks don't map to a known pixel amount.

### F4 — Hotkeys: RegisterHotKey AND low-level keyboard hook [OBS]
`SnagitCapture.exe` imports BOTH `RegisterHotKey`/`UnregisterHotKey` AND
`SetWindowsHookExW`/`CallNextHookEx`/`UnhookWindowsHookEx`. The WH_KEYBOARD_LL hook
can intercept combinations the OS reserves for `RegisterHotKey` (e.g. Win+S family).
→ Inquadra fix for "Ctrl+Win+S rejected": offer an optional WH_KEYBOARD_LL path for
combos RegisterHotKey refuses. (Also `CaptureDotNet` uses a WH_MOUSE_LL hook, but for
scroll detection, not hotkeys.)

### F5 — Overlay polish [OBS]
`CaptureDotNet` P/Invokes `SetWindowDisplayAffinity` → sets WDA_EXCLUDEFROMCAPTURE on
its HUD/overlay windows so they never appear in the capture. `AttachThreadInput` to
sync input with the target. Rounded overlay via `CreateRoundRectRgn`/`SetWindowRgn`.

### F6 — Capture backend [INF]
`RecorderSDK.Win10ScreenCapture.dll` (Windows.Graphics.Capture) is used for video.
Image/panoramic frame grab is in native `CaptureInterop.dll` (BitBlt/PrintWindow
class). Not decompiled; not critical — Inquadra's BitBlt region grab is equivalent.

## Implications for Inquadra (plan input)
1. Replace row-signature mean-abs-diff detection with **phase correlation** (pure-C#
   FFT; no OpenCV dep, keeps the app light). Subpixel 2D (dx,dy). Use the
   normalized peak as a confidence to accept/reject a frame (fixes white-page and
   noisy cases uniformly, and the "only first frame" bug).
2. Generalize `ActiveColumns` to **4-side content-box detection** (static top/
   bottom/left/right), stitch the content box, re-apply borders. Fixes File Explorer
   sidebar and static top toolbars.
3. Keep best + **alternative** candidate; reject low-confidence (no false appends).
4. Optional **WH_KEYBOARD_LL** hotkey path for OS-reserved combos.
5. Polish: `WDA_EXCLUDEFROMCAPTURE` on Inquadra overlays.

## Implementation status (in this repo)
- [x] **1 — Phase correlation.** `PhaseCorrelation.cs` (pure-C# radix-2 FFT, no OpenCV):
  mean-subtract + Tukey window + regularized cross-power spectrum, peak gives (dy,dx),
  the peak-vs-second-peak ratio gives a confidence. Wired into `OverlapStitcher.BestShift`
  as a verified candidate (`PhaseConfidence`), with a fast path when the phase shift
  already aligns the rows. Tests in `PhaseCorrelationTests.cs`.
- [x] **2 — 4-side content box.** Left/right handled by `ActiveColumns` (pre-existing);
  top/bottom now by `ActiveRows` (new), which trims static leading/trailing bands so
  phase correlation sees only the moving box (`PhaseGuessIgnoresLargeStaticTopAndBottomBands`).
  Static top/bottom chrome in the *composition* is already handled by the header/footer
  band + `pending` mechanism (`StickyHeader`, `StickyHeaderAndFooter`), so no border
  re-apply rewrite was needed; a full re-apply pass remains a possible future refinement.
- [x] **3 — Alternative candidate + reject low-confidence.**
  `PhaseCorrelation.DetectVerticalScrollWithAlternative` returns the second, well-separated
  peak; `BestShift` probes both and verifies against the pixels (periodic/repeating
  content). Low-confidence shifts are already rejected via `PhaseConfidence` and the
  relative/absolute score gates. Test `SurfacesAlternativeCandidateOnPeriodicContent`.
- [x] **4 — WH_KEYBOARD_LL fallback.** `LowLevelHotKeys.cs`; `HotKeyManager.Register` falls
  back to the low-level keyboard hook when `RegisterHotKey` refuses a combo (e.g. the Win+S
  family), swallowing the key so the shell does not also react.
- [x] **5 — WDA_EXCLUDEFROMCAPTURE.** Set on the selection overlay, the region border and the
  scrolling HUD (`ScrollPanel`) so Inquadra's own chrome never enters a capture.
