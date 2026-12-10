# Inquadra per Windows — Handoff / Brief di sviluppo

> Documento di consegna per l'agente di sviluppo che lavora **su Windows**.
> Obiettivo: realizzare la versione Windows di **Inquadra** a **parità piena** con quella macOS già presente in questo repo.
> La build e l'esecuzione avvengono su Windows (questo repo è stato sviluppato su macOS, che non compila .NET desktop).

---

## 0. Contesto e vincoli non negoziabili

- **Inquadra** è un'app di cattura schermo originale. Questa versione Windows deve essere **codice originale**: nessun asset, icona, nome o risorsa di prodotti commerciali di terze parti.
- **Privacy come proprietà centrale**: nessun account, nessun abbonamento, **nessuna connessione di rete**. Tutto resta sul PC dell'utente. OCR e cattura devono essere **on-device**. Non introdurre telemetria o chiamate esterne.
- **Parità piena** con la versione macOS (vedi §1). Non è un MVP ridotto.
- Il codice macOS (Swift) è il **riferimento funzionale**: non è riusabile direttamente, ma ne replichi comportamenti e algoritmi. I file Swift sono in `Sources/` in questo stesso repo — leggili come specifica di comportamento.

## 1. Lo stack UI lo scegli tu

Non è imposto. Scegli ciò che rende il lavoro più solido su Windows, valutando overlay trasparenti fullscreen, tray icon, hotkey globali e accesso alle API WinRT.

| Opzione | Pro | Contro |
|---|---|---|
| **WPF (.NET 8)** *(default consigliato)* | Maturo; finestre topmost trasparenti per gli overlay molto semplici; P/Invoke diretto per hotkey; tray via `H.NotifyIcon.Wpf`; accesso WinRT via CsWinRT | UI meno "moderna" |
| **WinUI 3 / Windows App SDK** | UI moderna, DPI/compositor nativi | Overlay fullscreen e tray più complessi; packaging MSIX più rigido |
| **Avalonia (.NET)** | Potenziale riuso cross-platform del core C# | Alcune API di sistema richiedono interop extra |

Nota chiave: le due API fondamentali — **`Windows.Graphics.Capture`** (cattura) e **`Windows.Media.Ocr`** (OCR) — sono WinRT e sono utilizzabili da **tutti e tre** gli stack tramite CsWinRT. Quindi la scelta dello stack non vincola le feature.

Qualunque stack scegli, **documenta la decisione** in un `DECISIONS.md` con la motivazione.

## 2. Feature richieste (parità piena)

1. **App in tray** (area di notifica) con menu: voci di cattura, apri libreria, apri immagine, avvio all'accesso, esci. Consumo a riposo ~nullo.
2. **Cattura area intelligente**: overlay a tutto schermo; al passaggio del mouse suggerisce la regione sotto il cursore (elemento UI / finestra / schermo); rotella o ↑/↓ per cambiare livello di suggerimento; clic per confermare il suggerimento; clic-e-trascina per area libera; Esc annulla.
   - **Mirino a tutto schermo** che segue il cursore (doppia hairline chiaro/scuro per contrasto).
   - **Lente d'ingrandimento**: zoom nearest-neighbor dei pixel sotto il cursore, cella centrale evidenziata, **coordinate in pixel** e **colore in HEX**. (Dettagli in §5.3.)
3. **Cattura finestra**: evidenzia e cattura la finestra sotto il cursore (ombre escluse).
4. **Cattura schermo intero** (del monitor sotto il cursore).
5. **Cattura a scorrimento con STOP**: dopo aver scelto la regione, l'utente scorre il contenuto; l'app raccoglie i fotogrammi, mostra un'anteprima live e li **unisce (stitching)** in un'unica immagine alla pressione di STOP (o Invio); l'immagine viene copiata subito negli appunti. Gestione di intestazioni fisse/traslucide e barre di scorrimento in sovrimpressione. (Algoritmo in §5.2.)
6. **Estrai testo (OCR)**: seleziona una regione → riconoscimento testo on-device (IT + EN) → testo copiato negli appunti + finestra con testo **modificabile** e pulsante "Copia". (Dettagli in §5.4.)
7. **Editor di annotazioni**: frecce, rettangoli, ellissi, linee, testo, evidenziatore, sfocatura/pixelatura, **passi numerati**, ritaglio, annulla/ripristina. Le annotazioni restano **ri-modificabili** riaprendo la cattura (serializzazione separata dall'immagine). Scorciatoie strumenti: V/A/R/O/L/T/H/B/N/C; Ctrl+S salva, Ctrl+C copia, Ctrl+Z / Ctrl+Shift+Z annulla/ripristina.
8. **Libreria**: griglia con ricerca per titolo e tag; rinomina, tag, elimina; **trascina fuori** le immagini verso altre app. (Formato in §6.)
9. **Esportazione**: PNG, JPEG, PDF; copia negli appunti; drag & drop.
10. **Avvio automatico all'accesso** (attivabile/disattivabile dal menu).
11. **Multi-monitor** e **DPI per-monitor (v2)**: corretto su scale factor misti (è il punto più delicato degli overlay — vedi §8).

## 3. Scorciatoie globali

macOS usa: ⇧⌘S area, ⌃⇧2 finestra, ⌃⇧3 schermo, ⌃⇧4 scorrimento, ⌃⇧5 OCR, ⌃⇧L libreria.

Su Windows scegli default **non in conflitto** col sistema (attenzione: `Win+Shift+S` è lo Snip di Windows, non usarlo). Proposta: `Ctrl+Shift+1..5` per le catture + OCR, `Ctrl+Shift+L` libreria. Rendile **configurabili**. Registrazione via `RegisterHotKey` (Win32).

## 4. Mappatura API macOS → Windows

| Inquadra (macOS/Swift) | Equivalente Windows |
|---|---|
| App menu bar (`NSStatusItem`) | Tray / area di notifica |
| Hotkey globali (Carbon `RegisterEventHotKey`) | `RegisterHotKey` (Win32 P/Invoke) + message loop |
| Cattura (`ScreenCaptureKit` / `SCScreenshotManager`) | `Windows.Graphics.Capture` (Win10 1803+); fallback DXGI Desktop Duplication / `BitBlt` |
| Overlay smart (finestre `NSWindow` borderless per schermo) | Finestre topmost trasparenti click-through-selettivo per monitor |
| Selezione intelligente (Accessibility `AXUIElement`) | **UI Automation** (`UIAutomationClient`): elemento sotto il punto + catena dei contenitori |
| Snapshot di sfondo per la lente | Una cattura `Windows.Graphics.Capture` per monitor a inizio selezione |
| Stitching scorrimento (logica pura) | **Port in C#** dell'algoritmo (§5.2) |
| OCR (`Vision` / `VNRecognizeTextRequest`) | `Windows.Media.Ocr` (lingue installate; verificare IT/EN) |
| Editor (CoreGraphics) | WPF `DrawingVisual`/`Canvas` o `Direct2D`/`Win2D` |
| Libreria/export (`ImageIO`) | `Windows.Graphics.Imaging` (`BitmapEncoder`) o `System.Drawing`; PDF via `PdfSharp`/stampa |
| Avvio all'accesso (`SMAppService`) | chiave di registro `HKCU\...\Run` o cartella Startup |

## 5. Algoritmi da replicare (logica pura, portabile e testabile headless)

Questi non dipendono dalla UI: portali in C# e **porta anche i relativi unit test** (vedi `Tests/` nel repo macOS). File Swift di riferimento tra parentesi.

### 5.1 Geometria di selezione (`Sources/InquadraCapture/CaptureGeometry.swift`)
- `normalizedRect(from:to:)`: rettangolo tra due punti di drag, qualunque direzione.
- Conversioni coordinate: **macOS usa origine in basso-a-sinistra**, Windows **in alto-a-sinistra**. Attenzione a NON riportare i flip Y del codice Swift: ricalcola la geometria nel sistema Windows (top-left). Documenta le conversioni.
- `pixelRect(...)`: rect globale → rect intero in pixel del display, clampato, moltiplicato per lo scale factor.
- `sizeLabel(...)`: etichetta dimensioni in pixel.
- Suggerimenti a livelli (elemento → finestra → schermo) e logica di step su/giù: vedi `SmartSelectionLogic.swift` / `SuggestionBuilder`.

### 5.2 Stitching a scorrimento (`Sources/InquadraStitch/Stitcher.swift` + `Tests/StitchTests/`)
- L'utente scorre; si catturano fotogrammi a intervallo fisso (macOS: ogni 250 ms, max 60 frame).
- **Dedupe** fotogrammi identici (`FrameDedupe` in `CaptureGeometry.swift`): firma in scala di grigi sottocampionata 64×64; due firme sono "identiche" se la differenza media assoluta ≤ tolleranza (0.2).
- **Stitch**: rileva la sovrapposizione verticale tra fotogrammi consecutivi e concatena le parti nuove, gestendo intestazioni fisse/traslucide e scrollbar in sovrimpressione. È `OverlapStitcher`. **Replica i casi dei test** in `StitchTests` (incluse intestazioni traslucide e barre in overlay) — sono la specifica più precisa del comportamento atteso.

### 5.3 Lente d'ingrandimento (`Sources/InquadraCapture/SmartSelection.swift`, `drawMagnifier`)
- A inizio selezione: **snapshot congelato di ogni monitor** (escludendo le finestre della propria app), tenuto in memoria; la lente campiona da lì (fluida, niente cattura live per frame).
- Mostra ~15 punti-schermo attorno al cursore, zoom **nearest-neighbor** (effetto pixel), cella centrale evidenziata.
- Legge il **colore del pixel centrale** e lo formatta `#RRGGBB`; mostra coordinate in pixel.
- La lente si posiziona vicino al cursore e si ribalta vicino ai bordi dello schermo.

### 5.4 OCR (`Sources/InquadraCapture/TextRecognition.swift`)
- `Windows.Media.Ocr.OcrEngine` con lingua IT e fallback EN (gestisci lingue non installate).
- Ordina le righe riconosciute **dall'alto verso il basso** e uniscile con `\n`.
- Risultato: testo negli appunti **subito** + finestra con `TextBox` multilinea editabile e pulsante "Copia negli appunti".

## 6. Storage e formati (`Sources/InquadraLibrary/`)

- Cartella libreria: macOS usa `~/Pictures/Inquadra`. Su Windows usa `%USERPROFILE%\Pictures\Inquadra`.
- Indice `index.json` (vedi struttura `CaptureItem` in `Sources/InquadraCore/Contracts.swift`): campi `id` (UUID), `createdAt`, `title`, `mode` (`area|window|fullScreen|scrolling`), `width`, `height`, `tags[]`, `originalFile`, `editedFile?`, `annotationsFile?`.
- Per ogni cattura: PNG originale, PNG modificato (se presente), e **annotazioni serializzate** ri-modificabili (vedi il modello in `Sources/InquadraEditor/Model.swift`). Puoi mantenere lo stesso schema JSON per compatibilità concettuale, ma **non è richiesta interoperabilità binaria** tra le due piattaforme.
- Export: PNG, JPEG (con qualità), PDF.

## 7. Struttura progetto suggerita (rispecchia i moduli macOS)

```
Inquadra.Core      // tipi/contratti, geometria, dedupe (nessuna dipendenza UI) + unit test
Inquadra.Capture   // Windows.Graphics.Capture, selezione smart (UI Automation), overlay, hotkey
Inquadra.Stitch    // stitcher puro + unit test
Inquadra.Editor    // annotazioni, rendering, finestra editor
Inquadra.Library   // storage su disco, export
Inquadra.App       // tray, scorciatoie, avvio all'accesso, wiring
```

Tieni la **logica pura** (Core/Stitch) senza dipendenze UI, così è testabile headless come su macOS.

## 8. Insidie di sistema da gestire

- **DPI**: dichiara **Per-Monitor DPI Aware v2** nel manifest. Gli overlay devono mappare correttamente punti ↔ pixel su monitor con scale diversi. È la causa #1 di selezioni "sfasate".
- **Coordinate**: top-left su Windows (vedi §5.1). Converti, non copiare i flip di macOS.
- **Cattura**: `Windows.Graphics.Capture` può mostrare un bordo giallo di sistema su alcune versioni; valuta `IsBorderRequired = false` dove disponibile. Contenuti protetti (DRM) possono risultare neri: comportamento atteso, non forzare.
- **Overlay click-through**: la "finestra" dell'overlay deve ricevere gli eventi del mouse sull'intera area (anche sul "buco" evidenziato), replicando il comportamento macOS che evita il pass-through.
- **Hotkey**: gestisci i conflitti con scorciatoie di sistema e il caso di registrazione fallita (notifica l'utente).

## 9. Criteri di accettazione

**Automatici (headless):** porta e fai passare i test del repo macOS per: geometria di selezione, stitching (inclusi header traslucidi e scrollbar in overlay), dedupe fotogrammi, ordinamento OCR. (`Tests/CaptureTests`, `Tests/StitchTests`.)

**Manuali (su Windows):**
1. Overlay corretto su **multi-monitor** e **DPI misti**; mirino e lente allineati al pixel; HEX/coordinate corretti.
2. Cattura area / finestra / schermo intero fedele.
3. Scorrimento: pagina lunga → immagine unica corretta; copia automatica negli appunti su STOP.
4. OCR: testo riconosciuto (IT+EN), copiato negli appunti, finestra editabile.
5. Editor: tutti gli strumenti; annotazioni ri-modificabili dopo riapertura.
6. Libreria: ricerca/tag/rinomina/elimina/drag-out; export nei 3 formati.
7. Avvio all'accesso on/off funzionante; app vive nel tray.

## 10. Riferimenti nel repo

- `README.md` — descrizione utente e scorciatoie.
- `Sources/InquadraCore/Contracts.swift` — tipi condivisi (`CaptureMode`, `CaptureItem`, protocolli).
- `Sources/InquadraCapture/` — cattura, selezione smart, mirino+lente, OCR, hotkey.
- `Sources/InquadraStitch/Stitcher.swift` — stitching.
- `Sources/InquadraEditor/` — modello annotazioni, renderer, finestra editor.
- `Sources/InquadraLibrary/` — storage ed export.
- `Tests/` — specifica eseguibile dei comportamenti puri.

## 11. Da consegnare

- Soluzione .NET compilabile su Windows + istruzioni di build.
- `DECISIONS.md` con stack scelto e motivazione.
- Test portati e verdi.
- Breve `README` Windows con requisiti e scorciatoie.

---

*Questo handoff descrive comportamenti e algoritmi di un'app originale. Non replicare asset o marchi di software commerciali di terze parti.*
