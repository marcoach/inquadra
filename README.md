# Inquadra

App di cattura schermo per macOS, leggera, che vive nella barra dei menu.
Cattura aree, finestre, schermo intero e pagine a scorrimento, le annota e le tiene in una libreria.
Nessun account, nessun abbonamento, nessuna connessione di rete: tutto resta sul tuo Mac.

![Icona](Resources/AppIcon-1024.png)

## Funzioni

- **Cattura area intelligente**: muovendo il mouse Inquadra suggerisce automaticamente la regione sotto il cursore
  (pannello interno, finestra, schermo intero). Rotella o ↑/↓ per cambiare livello, clic per confermare,
  clic e trascina per disegnare un'area libera, Esc per annullare.
  Durante la selezione un mirino a tutto schermo e una lente d'ingrandimento mostrano i pixel sotto il cursore
  con coordinate e colore in HEX, per selezioni precise al pixel.
- **Estrai testo (OCR)**: seleziona una regione e Inquadra ne riconosce il testo in locale (Vision, italiano e inglese),
  lo copia subito negli appunti e lo mostra in una finestra modificabile. Nessun dato lascia il Mac.
- **Scorrimento con STOP**: dopo aver scelto la regione puoi scorrere il contenuto; Inquadra raccoglie i fotogrammi,
  mostra un'anteprima live e li unisce in un'unica immagine quando premi **STOP** (o Invio);
  l'immagine viene copiata subito negli appunti.
  Lo stitcher gestisce intestazioni fisse o traslucide e le barre di scorrimento in sovrimpressione.
- **Cattura finestra** e **schermo intero**.
- **Editor di annotazioni**: frecce, rettangoli, ellissi, linee, testo, evidenziatore, sfocatura/pixelatura,
  passi numerati, ritaglio, annulla/ripristina. Le annotazioni restano modificabili quando riapri la cattura.
- **Libreria**: griglia con ricerca per titolo e tag, rinomina, tag, elimina, trascina fuori le immagini.
  I file sono in `~/Pictures/Inquadra`.
- **Esportazione**: PNG, JPEG, PDF, copia negli appunti, drag & drop verso altre app.
- **Avvio automatico** all'accesso (attivabile/disattivabile dal menu) e consumo a riposo praticamente nullo.

## Scorciatoie

| Scorciatoia | Azione |
|---|---|
| ⇧⌘S | Cattura area (con suggerimenti e scorrimento) |
| ⌃⇧2 | Cattura finestra |
| ⌃⇧3 | Schermo intero |
| ⌃⇧4 | Cattura area / scorrimento (alias) |
| ⌃⇧5 | Estrai testo (OCR) |
| ⌃⇧L | Apri libreria |

Nell'editor: V selezione, A freccia, R rettangolo, O ellisse, L linea, T testo, H evidenziatore,
B sfocatura, N passo numerato, C ritaglio; ⌘S salva, ⌘C copia, ⌘Z / ⇧⌘Z annulla/ripristina.

## Requisiti

- macOS 14 o successivo
- Xcode (o gli strumenti da riga di comando) con Swift 6

## Compilazione e installazione

```bash
./scripts/build-app.sh
```

Lo script compila in release, crea `dist/Inquadra.app`, la firma e la copia in `/Applications`.

- Identità di firma: per default usa un certificato "Apple Development" presente nel portachiavi.
  Puoi sceglierne un'altra con `INQUADRA_SIGN_IDENTITY="..." ./scripts/build-app.sh`.
  Una firma stabile evita che macOS richieda di nuovo i permessi a ogni ricompilazione.
- Per non installare in `/Applications`: `INQUADRA_NO_INSTALL=1 ./scripts/build-app.sh`.

Per rigenerare l'icona: `swift scripts/make-icon.swift Resources/AppIcon-1024.png`
(poi ricrea `AppIcon.icns` con `sips` + `iconutil`).

## Permessi

Al primo utilizzo macOS chiede:

- **Registrazione schermo** (Impostazioni di Sistema › Privacy e sicurezza): necessario per catturare.
  Dopo averlo concesso, riavvia Inquadra.
- **Accessibilità** (facoltativo): permette di suggerire i pannelli *dentro* le finestre.
  Senza, i suggerimenti si limitano a finestre e schermo.

## Struttura del progetto

Pacchetto Swift (SwiftPM) diviso in moduli:

| Modulo | Contenuto |
|---|---|
| `InquadraCore` | Tipi e contratti condivisi |
| `InquadraCapture` | ScreenCaptureKit, selezione intelligente (mirino + lente), OCR con Vision, sessione di scorrimento, scorciatoie globali (Carbon) |
| `InquadraStitch` | Unione dei fotogrammi a scorrimento (funzione pura, testata) |
| `InquadraEditor` | Modello delle annotazioni, renderer CoreGraphics, finestra dell'editor |
| `InquadraLibrary` | Archivio su disco (`index.json` + PNG), esportazione, finestra della libreria |
| `Inquadra` | App: barra dei menu, scorciatoie, avvio all'accesso |

## Test

```bash
swift test
```

I test coprono la logica senza interfaccia: geometria di selezione, stitching (anche con intestazioni
traslucide e barre in sovrimpressione), rendering delle annotazioni, libreria ed esportazione,
più l'apertura delle finestre di editor e libreria.
