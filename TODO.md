# TODO

## macOS
- [ ] Aggiungere la finestra **About / "Informazioni su Inquadra"** anche all'app macOS,
      con il nome dell'autore (**Marco Actis**) e il link al progetto
      (**https://github.com/marcoach/inquadra**), come già fatto nella versione Windows
      (menu del tray → "Informazioni su Inquadra…", vedi `windows/src/Inquadra.App/AboutWindow.cs`).

### Parità con la versione Windows (controlli e funzioni aggiunti solo lì)
Confronto fatto il 2026-12-12 tra `Sources/` e `windows/` (commit fino a `b443c74`).

- [ ] **Pannello di cattura con tre bottoni [Annulla] [OK] [Scroll] → STOP** (commit `b443c74`).
      Oggi su macOS `ScrollPanel.swift` ha solo [Annulla] [STOP] e la cattura Area inizia subito a
      raccogliere fotogrammi. Come su Windows (`ScrollPanel.cs`, `ScrollCaptureController.cs`):
  - la cattura **Area** parte da una **cattura fissa**: **OK** la salva così com'è; **Scroll** passa allo
    scorrimento e il bottone diventa **STOP** (rosso), OK sparisce;
  - la cattura fissa iniziale diventa il **primo fotogramma** dello scorrimento;
  - il comando dedicato **"Cattura Scorrimento"** (⌃⇧4) entra subito in modalità scorrimento;
  - **Invio** = azione predefinita (OK se fissa, STOP se scorrimento); **Esc** = Annulla;
  - testi: "Cattura pronta. OK per salvarla, oppure Scroll per catturarne di più scorrendo." /
    "Scorri la pagina, poi premi STOP per unire tutto."; stato "Scorrimento · N fotogrammi";
  - pannello abbastanza largo da non tagliare mai i tre bottoni (Windows: 470×172).
- [ ] **Scorciatoie personalizzabili** (commit `5cb9020`, `2f79ce8`): voce di menu **"Scorciatoie…"**
      con finestra dove si clicca un'azione e si preme la nuova combinazione; controllo duplicati,
      "Ripristina predefiniti", salvataggio nelle impostazioni e ri-registrazione a caldo; avviso chiaro
      se il sistema rifiuta una combinazione. Oggi su macOS sono fisse in `AppDelegate.swift`.
      Riferimento: `windows/src/Inquadra.App/HotkeySettingsWindow.cs`, `Settings.cs`.
- [ ] **Menu della barra dei menu allineato al tray Windows**: aggiungere "Scorciatoie…" e
      "Informazioni su Inquadra…" (vedi voce About sopra), nello stesso ordine di `App.cs`.
- [ ] **Feedback del "Salva" nell'editor** (commit `2f79ce8`): mostrare "✓ Salvato nella libreria"
      dopo il salvataggio e chiarire che Salva va in libreria, Esporta su file
      (oggi `doSave()` in `EditorWindowController.swift` non dà alcun riscontro visibile).
- [ ] **Stitcher a scorrimento: portare su macOS le correzioni fatte su Windows**
      (`windows/src/Inquadra.Core/OverlapStitcher.cs`, `PhaseCorrelation.cs` → `Sources/InquadraStitch/Stitcher.swift`):
  - [ ] criterio di match relativo al rumore, rifiuto dei match a sovrapposizione minima, frame "fermi"
        non duplicati, sovrapposizione minima 15% (`5cb9020`);
  - [ ] **colonne statiche** (sidebar/toolbar che non scorrono) escluse dal match, pagine bianche sparse
        gestite (`3748d9f`, `2f79ce8`);
  - [ ] **content box su 4 lati** (`ActiveRows`): bande statiche in alto/in basso escluse dal punteggio,
        così una barra fissa in alto (menu/URL del browser) non fa accodare frame interi (`de3ce2a`, `f6d6bd3`);
  - [ ] **hover / cambio di colore localizzato** (< 15% delle righe diverse) trattato come "identico",
        non come scroll (`2a70a7e`);
  - [ ] **phase correlation** (FFT) come candidato verificato + **candidato alternativo** per contenuti
        ripetitivi (`de3ce2a`);
  - [ ] intervallo di cattura più frequente (Windows 150 ms, macOS oggi 250 ms) e valutare `maxScrollFrames`
        (Windows 90, macOS 60).
- [ ] **Portare i test di regressione Windows** in `Tests/StitchTests` (Windows ne ha 50, macOS ~11 sullo
      stitcher): `HoverHighlightIsNotScrolledAndAppended`, `ScrollWithFixedTopMenuStitches`,
      `SparseWhitePageScrolls`, `PartialWidthScrollWithStaticSidebar`, rumore su tutto il frame,
      phase correlation, bande statiche top/bottom.
- [ ] Aggiornare `README.md` (sezione macOS) con il nuovo flusso OK/Scroll/STOP e le scorciatoie personalizzabili.

Non servono su macOS (specifici di Windows): tasto Win nelle scorciatoie e hook `WH_KEYBOARD_LL`,
cattura per-monitor con DPI miste, `--dpiprobe`. L'esclusione del chrome dell'app dalle catture
c'è già (`sharingType = .none` sul pannello).
