# Inquadra per Windows

Versione Windows di **Inquadra**, l'app di cattura schermo che vive nell'area di notifica (tray).
Cattura aree, finestre, schermo intero e pagine a scorrimento, le annota e le tiene in una libreria.
Nessun account, nessun abbonamento, nessuna connessione di rete: tutto resta sul tuo PC.
OCR e cattura sono **on-device**.

Parità piena con la versione macOS (vedi `../WINDOWS-HANDOFF.md` e `DECISIONS.md`).

## Funzioni

- **Cattura area intelligente**: muovendo il mouse Inquadra suggerisce la regione sotto il cursore
  (elemento dell'interfaccia via UI Automation, finestra, schermo). Rotella o ↑/↓ per cambiare livello,
  clic per confermare, clic e trascina per un'area libera, Esc per annullare. Durante la selezione un
  **mirino** a tutto schermo e una **lente d'ingrandimento** mostrano i pixel sotto il cursore con
  coordinate e colore in HEX, per selezioni precise al pixel.
- **Cattura a scorrimento con STOP**: scegli la regione, scorri il contenuto; Inquadra raccoglie i
  fotogrammi, mostra un'anteprima live e li **unisce** in un'unica immagine quando premi **STOP** (o Invio);
  l'immagine viene copiata subito negli appunti. Gestisce intestazioni fisse/traslucide e scrollbar in
  sovrimpressione. (La cattura "Area" usa lo stesso flusso: premi subito STOP per una singola schermata.)
- **Cattura finestra** (ombre escluse) e **schermo intero** (del monitor sotto il cursore).
- **Estrai testo (OCR)**: seleziona una regione → riconoscimento testo on-device (italiano + inglese via
  `Windows.Media.Ocr`) → testo negli appunti + finestra modificabile con pulsante "Copia".
- **Editor di annotazioni**: frecce, rettangoli, ellissi, linee, testo, evidenziatore, sfocatura/pixelatura,
  passi numerati, ritaglio, annulla/ripristina. Le annotazioni restano modificabili riaprendo la cattura.
- **Libreria**: griglia con ricerca per titolo e tag, rinomina, tag, elimina, trascina fuori le immagini.
  I file sono in `%USERPROFILE%\Pictures\Inquadra`.
- **Esportazione**: PNG, JPEG, PDF, copia negli appunti, drag & drop verso altre app.
- **Avvio automatico** all'accesso (attivabile/disattivabile dal menu del tray) e consumo a riposo minimo.

## Scorciatoie globali

| Scorciatoia | Azione |
|---|---|
| Ctrl+Shift+1 | Cattura area (con suggerimenti e scorrimento) |
| Ctrl+Shift+2 | Cattura finestra |
| Ctrl+Shift+3 | Schermo intero |
| Ctrl+Shift+4 | Cattura scorrimento |
| Ctrl+Shift+5 | Estrai testo (OCR) |
| Ctrl+Shift+L | Apri libreria |

Le scorciatoie sono **personalizzabili**: menu del tray → **"Scorciatoie…"**, clicca una voce e premi la
nuova combinazione (anche con il tasto **Win**; vengono salvate in `%APPDATA%\Inquadra\settings.json`).
Alcune combinazioni sono riservate da Windows (es. qualsiasi cosa con **Win+S**, come `Ctrl+Win+S`): se
rifiutata l'app te lo segnala al salvataggio. In alternativa funzionano ad es. `Ctrl+Win+A` o `Alt+Win+S`.

Nell'editor, **"Salva"** memorizza l'immagine annotata **nella libreria** (la ritrovi in *Apri libreria*);
**"Esporta…"** salva un file su disco, **"Copia"** mette l'immagine negli appunti.

> `Win+Shift+S` (Cattura di Windows) non è usato. Se una scorciatoia è già occupata da un'altra app,
> Inquadra avvisa all'avvio e le altre continuano a funzionare.

Nell'editor: **V** selezione, **A** freccia, **R** rettangolo, **O** ellisse, **L** linea, **T** testo,
**H** evidenziatore, **B** sfocatura, **N** passo numerato, **C** ritaglio;
**Ctrl+S** salva, **Ctrl+C** copia, **Ctrl+Z / Ctrl+Shift+Z** (o **Ctrl+Y**) annulla/ripristina,
**Canc** elimina la selezione.

## Requisiti

- Windows 10 1809 o successivo, oppure Windows 11.
- Per l'OCR: un pacchetto lingua con riconoscimento testo installato (italiano e/o inglese).
  Impostazioni → Ora e lingua → Lingua → la lingua → Opzioni → *Riconoscimento del testo*.
  Se nessuna lingua OCR è installata, tutte le altre funzioni restano disponibili.

## Uso portabile

La build *self-contained* non richiede l'installazione di .NET né privilegi di amministratore:
copia la cartella `dist\Inquadra` dove vuoi (anche una chiavetta USB) ed esegui **`Inquadra.exe`**.
Appare un'icona a mirino nell'area di notifica: tutto parte da lì (o dalle scorciatoie).

## Compilazione

Serve l'SDK **.NET 8**. Dalla cartella `windows`:

```powershell
# compila ed esegue i test della logica pura (34 test)
dotnet test -c Release

# build portabile self-contained in dist\Inquadra
./build-portable.ps1

# verifica a vuoto del livello Windows (cattura, render, PDF, libreria, OCR)
dotnet run -c Release --project src/Inquadra.App -- --selftest
```

## Struttura del progetto

| Progetto | Contenuto |
|---|---|
| `Inquadra.Core` (`net8.0`) | Logica pura senza UI: geometria, dedupe, **stitcher**, modello annotazioni, undo/redo, suggerimenti, ordinamento OCR, contratti. Buffer immagine `PixelImage`. |
| `Inquadra.App` (`net8.0-windows`, WPF) | Tray, scorciatoie globali, overlay di selezione (mirino+lente), cattura GDI, cattura a scorrimento, OCR WinRT, editor, libreria, esportazione, avvio all'accesso. |
| `Inquadra.Tests` (`net8.0`, xUnit) | Port dei test headless del repo macOS. |

## Test

```powershell
dotnet test -c Release
```

Coprono (senza interfaccia): geometria di selezione, dedupe fotogrammi, **stitching** (incluse intestazioni
traslucide e barre di scorrimento in sovrimpressione), modello e geometria delle annotazioni, undo/redo,
costruzione dei suggerimenti, ordinamento delle righe OCR.
