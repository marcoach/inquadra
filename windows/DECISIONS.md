# Inquadra per Windows — Decisioni tecniche

Documento richiesto da `WINDOWS-HANDOFF.md` §1/§11. Spiega lo stack scelto e le motivazioni.

## Stack UI: **WPF su .NET 8**

Scelto tra le opzioni del handoff (WPF / WinUI 3 / Avalonia).

**Perché WPF:**
- Finestre borderless, trasparenti e *topmost* molto semplici per gli overlay a tutto schermo (mirino, lente, selezione) — il requisito più delicato.
- P/Invoke diretto per `RegisterHotKey` e il message loop delle scorciatoie globali (via `HwndSource`).
- Tray nativo tramite `System.Windows.Forms.NotifyIcon` (interop WinForms+WPF supportato da `UseWindowsForms`+`UseWPF`), senza pacchetti di terze parti.
- Rendering vettoriale delle annotazioni con `DrawingContext`/`RenderTargetBitmap`: **lo stesso codice** disegna la tela interattiva e produce l'immagine esportata (come il `drawDocument` condiviso di macOS).
- Accesso WinRT (OCR) tramite il TFM `net8.0-windows10.0.19041.0`, senza NuGet aggiuntivi.

WinUI 3 rende overlay fullscreen e tray più complessi (packaging MSIX). Avalonia non porta vantaggi qui (nessun target non-Windows richiesto).

## Cattura: **GDI BitBlt + PrintWindow** (non `Windows.Graphics.Capture`)

Il handoff indica `Windows.Graphics.Capture` con fallback DXGI/`BitBlt`. Ho scelto **direttamente BitBlt/PrintWindow** come via principale:
- **Zero dipendenze native**: `Windows.Graphics.Capture` richiede un device Direct3D 11, un frame pool e interop `IGraphicsCaptureItemInterop` → in pratica SharpDX o un wrapper D3D (NuGet). BitBlt/PrintWindow sono pura GDI di sistema.
- **Corretto su DPI misti** perché lavora interamente in **pixel fisici** (vedi sotto).
- `BitBlt(SRCCOPY|CAPTUREBLT)` del desktop per area/schermo/scorrimento; `PrintWindow(PW_RENDERFULLCONTENT)` per la cattura finestra (ombre escluse via DWM extended frame bounds), con fallback a BitBlt.
- Limite noto e accettato: contenuti protetti da DRM possono risultare neri (comportamento atteso, come nota il handoff).

## Coordinate: **pixel fisici del desktop virtuale** (niente flip Y)

macOS usa origine in basso-a-sinistra e "punti"; Windows è **top-left**. Come richiesto dal handoff (§5.1, §8) la geometria è **ricalcolata** nel sistema Windows, **senza riportare i flip Y** del codice Swift.

Scelta chiave: l'intero percorso di cattura/overlay usa **pixel fisici** (il "global space" ha origine in alto a sinistra del monitor primario). Questo rende la gestione DPI *corretta per costruzione* su scale factor misti, perché i pixel fisici sono assoluti: `GetCursorPos`, `GetWindowRect`, le `BoundingRectangle` di UI Automation e BitBlt sono già tutti in pixel fisici. Gli overlay sono una finestra per monitor, posizionata in pixel fisici con `SetWindowPos` e con una `ScaleTransform(1/scala)` sul contenuto, così 1 unità WPF = 1 pixel fisico su ogni schermo. Il manifest dichiara **Per-Monitor-V2**.

## OCR: **Windows.Media.Ocr** (WinRT, on-device)

Nessuna rete, nessun account. Lingue: italiano → inglese → lingue del profilo utente. La parte pura (ordinamento righe alto→basso) è in `Inquadra.Core` e testata headless.

## Architettura: logica pura isolata e testabile

Come su macOS, la **logica pura** vive in `Inquadra.Core` (TFM `net8.0`, nessuna dipendenza UI) usando un tipo immagine proprio `PixelImage` (buffer RGBA). Ci sono portati **tutti** i test headless del repo macOS (geometria selezione, dedupe, stitching con header traslucidi e scrollbar in overlay, modello editor/annotazioni, undo/redo, ordinamento OCR): 34 test, tutti verdi. Lo stitcher è un port fedele di `OverlapStitcher`; poiché la composizione copia righe dai frame originali, a parità di decisioni l'output è pixel-identico a quello di macOS.

Il rendering delle annotazioni e il livello Windows (cattura GDI, encoder PNG/JPEG/PDF, libreria, OCR WinRT) sono validati da una modalità `--selftest` integrata (`Inquadra.exe --selftest`).

## Dipendenze e portabilità

**Nessun pacchetto NuGet di terze parti** nell'app (solo le reference framework di .NET/WPF/WinRT). Il PDF di esportazione è prodotto da un writer minimale interno (`PdfWriter`, immagine JPEG `DCTDecode`). La build portabile è *self-contained* (`win-x64`): una cartella copiabile che esegue `Inquadra.exe` senza installare .NET né privilegi di amministratore. L'avvio all'accesso usa la chiave di registro `HKCU\...\Run` (nessun admin).
