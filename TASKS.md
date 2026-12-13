# Task — parità macOS con Windows (dal TODO del 2026-12-12)

Legenda colori:
- **grigio** = da fare
- **giallo** = in esecuzione
- **blu** = fatto (committato in locale)
- **rosso** = da testare / serve il tuo OK
- **verde** = fatto e pushato

Le frecce vanno dal task da cui si dipende verso quello che ne dipende.

```mermaid
flowchart TD
    classDef todo fill:#e5e7eb,stroke:#6b7280,color:#111
    classDef wip fill:#facc15,stroke:#a16207,color:#111
    classDef done fill:#3b82f6,stroke:#1e3a8a,color:#fff
    classDef test fill:#ef4444,stroke:#7f1d1d,color:#fff
    classDef pushed fill:#22c55e,stroke:#14532d,color:#111

    ROOT([TODO macOS 2026-12-12])

    subgraph APP [App e interfaccia]
        A1[A1 Finestra About<br/>Informazioni su Inquadra]
        A2a[A2a Scorciatoie: modello,<br/>salvataggio, duplicati]
        A2b[A2b Ri-registrazione<br/>a caldo + avviso rifiuto]
        A2c[A2c Finestra Scorciatoie…]
        A3[A3 Menu barra dei menu<br/>allineato al tray Windows]
        A4[A4 Pannello Annulla/OK/Scroll→STOP<br/>cattura fissa = primo fotogramma]
        A5[A5 Feedback Salva<br/>✓ Salvato nella libreria]
    end

    subgraph ST [Stitcher a scorrimento]
        B1[B1 Match relativo al rumore,<br/>overlap min 15%, frame fermi]
        B2[B2 Colonne statiche escluse,<br/>pagine bianche sparse]
        B3[B3 Content box 4 lati<br/>bande fisse alto/basso]
        B4[B4 Hover / cambio colore<br/>locale = identico]
        B5[B5 Phase correlation FFT<br/>+ candidato alternativo]
        B6[B6 Intervallo 150 ms,<br/>maxScrollFrames]
        B7[B7 Test di regressione<br/>portati da Windows]
    end

    subgraph FIX [Correzioni dal tuo test del 13-12]
        D1[D1 Stitcher su catture reali:<br/>ripete invece di appendere]
        D2[D2 ⌃⇧4: Invio non fa STOP]
    end

    C1[C1 README sezione macOS]
    C2[C2 Build + installazione app<br/>test manuale tuo]
    C3[C3 Push su GitLab<br/>+ cherry-pick su GitHub]

    ROOT --> A1 & A2a & A4 & A5 & B1
    A2a --> A2b --> A2c
    A1 --> A3
    A2c --> A3
    B1 --> B2 --> B3 --> B4 --> B5 --> B7
    A4 --> B6
    B6 --> B7
    A3 --> C1
    A4 --> C1
    A3 & A5 & B7 & C1 --> C2
    C2 --> D1 & D2
    B7 --> D1
    D1 & D2 --> C3

    class ROOT todo
    class C3 todo
    class A1,A2a,A2b,A2c,A3,A5,B1,B2,B3,B4,B6,C1 done
    class B5,B7 done
    class A4,D2 done
    class D1,C2 done
```

## Stato

| Task | Descrizione | Dipende da | Chi | Stato |
|------|-------------|-----------|-----|-------|
| A1 | Finestra About con autore e link GitHub | — | agente UI-1 | fatto |
| A2a | Scorciatoie: modello, salvataggio in UserDefaults, controllo duplicati, predefiniti | — | agente UI-1 | fatto |
| A2b | Ri-registrazione a caldo, avviso se il sistema rifiuta la combinazione | A2a | agente UI-1 | fatto |
| A2c | Finestra "Scorciatoie…" (clic su azione → premi combinazione, Ripristina predefiniti) | A2b | agente UI-1 | fatto |
| A3 | Menu della barra dei menu nello stesso ordine del tray Windows | A1, A2c | agente UI-1 | fatto |
| A4 | Pannello di cattura [Annulla] [OK] [Scroll]→STOP, Invio/Esc, ⌃⇧4 diretto in scorrimento | — | agente UI-2 | fatto |
| A5 | Feedback "✓ Salvato nella libreria" nell'editor | — | direttore | fatto |
| B1 | Stitcher: match relativo al rumore, rifiuto overlap minimo, frame fermi, overlap min 15% | — | direttore | fatto |
| B2 | Stitcher: colonne statiche escluse, pagine bianche sparse | B1 | direttore | fatto |
| B3 | Stitcher: content box su 4 lati (bande fisse alto/basso) | B2 | direttore | fatto |
| B4 | Stitcher: hover/cambio colore localizzato trattato come identico | B3 | direttore | fatto |
| B5 | Stitcher: phase correlation FFT + candidato alternativo | B4 | direttore | fatto |
| B6 | Intervallo di cattura 150 ms, maxScrollFrames 90 | A4 | agente UI-2 | fatto |
| B7 | Test di regressione dello stitcher portati da Windows | B5, B6 | direttore | fatto |
| C1 | README sezione macOS: flusso OK/Scroll/STOP e scorciatoie | A3, A4 | direttore | fatto |
| C2 | Build, installazione in /Applications e tuo test manuale | A3, A5, B7, C1 | direttore | fatto |
| D1 | Stitcher: sulle catture reali (terminale, con e senza parte fissa) ripete il contenuto invece di appendere. Corretto: righe sparse non sono più prese per barre fisse, match più rigorosi su testo ripetitivo. 2° giro (cattura errata 4): area che scorre in alto con pannello fisso in basso, migliorato ma non perfetto: accettato come limitazione nota (README) | B7, C2 | direttore | fatto |
| D2 | Cattura a scorrimento ⌃⇧4: Invio non fa STOP. Dopo STOP il pannello ora mostra subito "Unione in corso…" | A4, C2 | direttore | fatto |
| C3 | Push su GitLab (origin) e cherry-pick su GitHub | D1, D2 | direttore | da fare |
