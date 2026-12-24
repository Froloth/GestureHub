<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Icona di GestureHub">

# GestureHub

### Tocca il Simulator come se lo avessi in mano.

Un'app per macOS che invia **vero multi-touch** al Simulator di Xcode e gestisce i tuoi dispositivi da un **Simulator Hub unificato**.<br>
Gesti a 10 dita, scena 3D con cerniera per iPhone Duo, freeze istantaneo a 0% CPU, Vision OCR in 0,26 s e mocking di rete senza proxy,<br>
più automazione remota via browser e Linux · Windows con CLI e MCP v2 in un unico posto.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · **Italiano** · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installazione)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#agenti-ia-e-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#contributori)

**[Sito web](https://froloth.github.io/GestureHub/it/)** · **[Guida utente](https://froloth.github.io/GestureHub/it/guide/)** · **[Blog](https://froloth.github.io/GestureHub/it/blog/)** · **[Download](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Note tecniche](ARCHITECTURE.md)** · **[Registro capacità](docs/CAPABILITY_LEDGER.md)** · **[Temi](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Finestra principale di GestureHub: lo schermo di un iPhone al centro, la barra degli strumenti a sinistra e l'inspector a destra mentre imposta un gesto di pinch">
</picture>

</div>

<br>

## Perché GestureHub

La finestra dei dispositivi di Xcode e il Simulator si fermano a **due** dita. Anche i gesti a coordinate di XCUITest si fermano a pinch e rotazione a due dita.
GestureHub generalizza lo stesso percorso di input usato da Xcode, elimina il limite di dita e trasforma ciò che fai a mano in qualcosa che puoi ripetere, registrare e verificare.

|  | Simulator · finestra dispositivi | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Tap, swipe e pinch con 3+ dita | - | - | **✓** (fino a 10) |
| Gesti di sistema dai bordi | ✓ | - | **✓** |
| Controllo diretto di più dita con il mouse | fino a 2 | - | **✓** |
| Registrazione, riproduzione, scenari | - | nel codice | **✓** |
| Test di regressione visiva (immagini di riferimento) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| Server MCP per agenti IA (albero AX, WebInspector, passaggio) | - | - | **✓** |
| Freeze istantaneo a 0% CPU (&lt;10 ms) · snapshot APFS CoW · cache installazione &lt;5 ms | - | - | **✓** |
| Vision OCR in 0,26 s · mocking di rete `URLSession` senza proxy · profiler CPU | - | - | **✓** |
| Scena 3D con cerniera per iPhone Duo · Spostamento 1:1 · Vista frontale (`⌥⌘0`) · Ripristina (`⌘0`) | in parte | - | **✓** |
| Web Hub remoto e MCP senza VM su Linux · Windows · browser | - | - | **✓** |
| Automazione su iPhone · iPad · Apple Watch fisici | - | ✓ | **✓** (HID · XCTest) |
| Sguardo, pinch e pinch a due mani su Vision Pro | ✓ | in parte | **✓** |

## Funzionalità

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Tante dita, un solo mouse
⇧-clic per fissare le dita, poi trascina per muoverle tutte insieme. ⌥ fa pinch e ruota, ⌘ muove un singolo dito da solo. Pinch e rotazione sul trackpad diventano direttamente due dita.

### 🎯 Nove gesti precisi
Tap, pressione prolungata, trascinamento, swipe, pinch, rotazione, pinch + rotazione, bordo, drag and drop. Imposta raggio, angolo, durata ed easing con valori numerici e visualizza in anteprima il percorso.

### ⏺️ Registra e riproduci
Registra come scenario ciò che fai a mano, poi combina gesti, tasti, inserimento di testo, controlli dello schermo, una barra di stato bloccata e la posizione in un unico flusso.

### 🧭 Albero AX, WebInspector e SensorReplay
Leggi gli alberi di accessibilità del simulatore con delta compatti, azioni sugli elementi e screenshot con guide numerate. Ispeziona pagine `WKWebView` senza Safari (con oscuramento automatico dei segreti) e prepara timeline di sensori multicanale con l'SDK `SensorReplay` con licenza MIT.

</td>
<td width="50%" valign="top">

### 🧪 Test, diagnostica e runtime turbo
Freeze istantaneo a 0% CPU (`freeze`), snapshot APFS Copy-on-Write (`saved`), cache di installazione Mach-O `LC_UUID` `<5 ms` (`app-cache`), tocco su testo con Vision OCR in 0,26 s (`ocr tap`), cattura di rete e simulazione guasti `URLSession` senza proxy (`net`), profiler CPU Speedscope (`profile`), audit di accessibilità HIG (`ax audit`), JUnit, esportazione XCUITest e monkey test con seed.

### 🥽 Pieghevole 3D, Vision Pro, dispositivi fisici e Web Hub
Scena 3D con cerniera a 31 ossa per iPhone Duo (schermi live zero-copy in 0,05 ms, raycast 3D con bone skinning, cerchi multi-touch `⌥`/`⌥⇧` proiettati, tasti fisici 3D in titanio, spostamento 1:1 del dispositivo, `⌥⌘0` Vista frontale e `⌘0` Ripristina predefiniti, doppia acquisizione), tasti iPhone/iPad, corona e abbinamento Watch, telecomando TV, sguardo/pinch su Vision Pro, CoreDevice HID fisico e runner XCTest cifrato, oltre a un Web Hub integrato (`serve`) e `gesturectl-remote` per Linux, Windows e browser.

### 🤖 MCP v2 pronto per gli agenti e budget
8 strumenti di dominio MCP v2 multiplexati per azione (schema degli strumenti ridotto del 48%, JSON strutturato + riepiloghi compatti, screenshot JPEG 1x, `--legacy-tools` per i 41 strumenti originali), budget automatici di avvio RAM/disco dell'host, rilevamento di strumenti esterni e passaggio di consegne cortese tra agenti.

### 🎨 Colori che conosci già
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Un tema è un singolo file JSON, quindi puoi crearne e condividerne di tuoi.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Scheda Scenario con il tema Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Scheda Dispositivo con il tema Catppuccin Latte">
</div>

## Installazione

1. **[Scarica GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Apri il DMG e trascina GestureHub nella cartella Applicazioni.
3. Avvia un simulatore e apri GestureHub. Puoi anche avviare un dispositivo dal menu dei dispositivi nella barra degli strumenti.

Prima volta con GestureHub? La [guida utente](https://froloth.github.io/GestureHub/it/guide/) illustra il controllo diretto, gli scenari e il collegamento di `gesturectl` e MCP.

> [!NOTE]
> **Requisiti**: macOS 26 o successivo, un Mac con Apple Silicon, Xcode con i runtime del simulatore (testato con Xcode 27.3).
> L'app è firmata con un Developer ID e autenticata da Apple. Usa direttamente i framework del simulatore di Xcode, per questo è distribuita qui invece che sull'App Store.
> L'app è disponibile in 16 lingue e segue la lingua del Mac. Puoi anche sceglierla in Impostazioni > Generali.

## Controllo diretto

Usa il mouse o il trackpad sullo schermo al centro e il movimento arriva al simulatore come multi-touch. La barra dei suggerimenti in alto ti dice cosa faranno i tasti modificatori che stai tenendo premuti, e ogni dito che tocca mostra il suo numero e la sua scia.

| Input | Risultato |
| --- | --- |
| **Trascina** | Tocca con tante dita affiancate quante impostate nella barra degli strumenti a sinistra (⌘1-⌘5) |
| **⇧-clic** | Fissa un dito in quel punto (fino a 10). ⇧-clic su un dito fissato per rimuoverlo, ⇧-trascina per spostarlo |
| Trascina *(con dita fissate)* | Tutte le dita fissate si muovono insieme. Un semplice clic è un tap a N dita |
| **⌥-trascina** | Pinch e rotazione (attorno al centro delle dita fissate, se presenti) |
| **⌘-trascina** *(con dita fissate)* | Le dita fissate restano appoggiate e si muove solo il dito del cursore |
| **⌥⇧-trascina** | Muove più dita in parallelo |
| Trascina da un bordo | Gesti di sistema come l'indicatore Home e il Centro Notifiche (tieni premuto ⌃ per disattivarli) |
| Trackpad | Pinch e rotazione come due dita, scorrimento come trascinamento a un dito |
| Clic destro | Fissa un dito, tap o pressione prolungata, imposta il punto di partenza di un gesto, copia le coordinate |
| Tastiera | Fai clic sullo schermo, poi digita per inviare i tasti al dispositivo (input coreano incluso) |
| Esc | Rimuove tutte le dita fissate |
| **Trascinamento destro · ⇧-scorrimento** *(3D Duo)* | Sposta in 1:1 la posizione del modello 3D del dispositivo (oppure scegli la modalità **Sposta** nella barra 3D in basso) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** riporta al centro frontale la vista 3D ruotata/spostata; **⌘0** ripristina orientamento, rotazione, posizione e zoom 3D, dita fissate e stato di freeze mantenendo l'angolo di piega attuale |

**Vision Pro**: il clic guarda e fa pinch, ⌥-trascina è un pinch a due mani, ⌘-trascina orbita attorno al punto di vista, ⌘⌥-trascina sposta il punto di vista e lo scorrimento ruota la Digital Crown.

## Riga di comando e CI

L'app include `gesturectl`, che usa lo stesso motore (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # swipe verso l'alto a tre dita
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pinch verso l'interno a cinque dita
gesturectl ax describe                                   # albero di accessibilità (o delta compatto)
gesturectl ax tap --label "Sign In"                      # tap per etichetta / identificatore / ruolo AX
gesturectl ax audit                                      # audit automatico di accessibilità HIG (target 44pt, etichette)
gesturectl ocr tap "Sign In"                             # estrazione testo Vision OCR in 0,26 s e tap istantaneo
gesturectl freeze && gesturectl thaw                     # freeze istantaneo a 0% CPU e risveglio in <10 ms
gesturectl saved save clean-auth                         # snapshot istantaneo del simulatore tramite APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # mocking guasti URLSession in-process senza proxy
gesturectl profile com.example.App --secs 5 --out p.json # profiler a campionamento CPU compatibile con Speedscope
gesturectl serve --port 8080 --lan --token T             # Web Hub live + link condivisibili + /api/mcp remoto
scripts/gesturectl-remote --url http://mac:8080 --token T list # bridge CLI e MCP remoto su Linux, Windows e WSL
gesturectl logs com.example.App --seconds 5              # streaming dei log unificati dell'app
gesturectl webinspector list                             # target WKWebView senza Safari (sim e USB)
gesturectl budget --json                                 # budget di avvio dell'host e titolari
gesturectl physical list                                 # iPhone / iPad / Watch fisici collegati
gesturectl run login.json --junit report.xml             # esegue uno scenario come test, output JUnit
gesturectl run login.json --all-devices                  # su ogni dispositivo avviato, uno dopo l'altro
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` termina con un codice diverso da zero in caso di errore, quindi si inserisce direttamente in GitHub Actions o Jenkins.

## Agenti IA e MCP

`gesturectl mcp` avvia un server **MCP v2** efficiente in termini di token con 8 strumenti di dominio multiplexati per azione (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`) che riducono `tools/list` del 48%, restituiscono `structuredContent` con riepiloghi su una riga, supportano screenshot JPEG 1x con guide AX numerate opzionali e includono i delta AX nelle risposte delle azioni (`describe: true`). Passa `--legacy-tools` per mantenere per nome i 41 strumenti originali. Una skill pronta all'uso per gli agenti è inclusa in [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Prenotazione dispositivi, budget e passaggio di consegne cooperativo** impediscono a più agenti e persone di interferire sullo stesso simulatore: i budget RAM/disco dell'host evitano avvii incontrollati (riservando sempre uno slot per Xcode Previews), le esecuzioni esterne di `xcodebuild` e `simctl` vengono rilevate in sicurezza, i dispositivi protetti o usati da una persona non vengono mai sottratti e gli agenti possono richiedere o cedere con cortesia i dispositivi tramite `handoff`.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Temi

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Impostazioni dei temi">

Scegline uno in Impostazioni (⌘,) > **Temi**, oppure cambialo al volo da Vista > Tema.

- Di base: Sistema, Chiaro, Scuro
- 12 palette di strumenti per sviluppatori: Catppuccin Latte e Mocha, Dracula, GitHub Dark e Light, Gruvbox Dark e Light, Nord, One Dark, Solarized Dark e Light, Tokyo Night
- **Trasparenza**: la scrivania si intravede attraverso l'area di lavoro dietro al dispositivo. Disattivata quando "Riduci trasparenza" è attivo.
- **Sfoglia temi**: installa i temi direttamente dal repository pubblico [gesturehub-themes](https://github.com/Froloth/gesturehub-themes), oppure trascina un file `.ghtheme` sull'app.

Hai creato un tema tutto tuo? Invialo come pull request al repository dei temi.

<br clear="right">

## Compilare dal codice sorgente

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compila e apre build/GestureHub.app
swift test                       # test unitari
```

- DMG di release (firmato e autenticato): `./scripts/package-release.sh`
- Come funziona, percorsi di input per dispositivo, limiti: **[ARCHITECTURE.md](ARCHITECTURE.md)** e **[Registro capacità](docs/CAPABILITY_LEDGER.md)**

| Cartella | Cosa fa |
| --- | --- |
| `Sources/GestureHub` | App Simulator Hub nativa per macOS 26 a 3 colonne (SwiftUI · scena pieghevole 3D SceneKit) |
| `Sources/gesturectl` | Strumento da riga di comando e server MCP v2 / legacy |
| `scripts/gesturectl-remote` | Bridge CLI remoto e HTTP `/api/mcp` senza dipendenze per Linux, Windows (`.cmd`) e WSL |
| `Sources/GestureKit` | Motore gesti, freeze 0% CPU, Vision OCR, mocking di rete senza proxy, profiler, snapshot APFS, Web Hub, albero AX, budget/passaggio, WebInspector, bridge dispositivi fisici, server MCP |
| `Sources/SimBridge` | Livello Objective-C per CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation e Vision |
| `Packages/ViewInspector` | Inspector 3D Metal della gerarchia delle viste senza TCC per app del simulatore firmate in debug |
| `Packages/SensorReplay` | Pacchetto Swift indipendente con licenza MIT per usare le timeline di sensori preparate dentro app iOS/watchOS |
| `PhysicalRunner/` | Runner XCTest cifrato (AES-256-GCM) e firmato dall'utente per iPhone, iPad e Apple Watch fisici |
| `skills/gesturehub/` | Skill per agenti e documentazione sintetica di riferimento per i flussi MCP v2 |
| `GestureLab/` | App di test iOS installata nel simulatore per la verifica |
| `site/` · `docs/` | Sito web in 16 lingue, guida utente e blog di ingegneria (GitHub Pages) |

## Buono a sapersi

- GestureHub si basa su **framework privati** di Xcode, quindi un aggiornamento importante di Xcode può romperlo. Cerca ciò che gli serve in fase di esecuzione e ti segnala cosa non è disponibile.
- Il formato dei messaggi per tre o più dita non è pubblicato da Apple; è stato ricostruito tramite osservazione e verificato sul runtime iOS 27.0.
- L'automazione su iPhone, iPad e Apple Watch fisici è disponibile tramite `gesturectl physical` e lo strumento MCP `physical` (richiede l'autorizzazione esplicita dell'UUID per sessione e un dispositivo sbloccato; il blocco con codice rifiuta l'input ma consente comunque gli screenshot).

## Informazioni su Froloth

**[Froloth](https://github.com/Froloth)** è un'organizzazione open source creata da due sviluppatori iOS appassionati. Ci sta molto a cuore costruire e condividere ambienti e strumenti di sviluppo migliori, ed esploriamo e sviluppiamo attivamente piattaforme basate su agenti e flussi di automazione.

## Contribuire

Segnala bug e idee nelle [Issues](https://github.com/Froloth/GestureHub/issues). Le pull request sono benvenute, così come le traduzioni di questo README.

## Contributori

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licenza

[GPL-3.0](LICENSE) per GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) ha una licenza MIT indipendente così le app possono integrarlo senza obblighi GPL. Le icone dell'inspector usano [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) e [Lucide](https://github.com/lucide-icons/lucide) (ISC). Per i dettagli consulta [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV e Vision Pro sono marchi di Apple Inc. GestureHub non è affiliato ad Apple.
