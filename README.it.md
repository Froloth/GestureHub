<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Icona di GestureHub">

# GestureHub

### Tocca il Simulator come se lo avessi in mano.

Un'app per macOS che invia **vero multi-touch** al Simulator di Xcode.<br>
Swipe a tre dita, pinch a cinque dita, sguardo e pinch su Vision Pro, tutto dal mouse,<br>
e gli stessi gesti automatizzati con scenari, una CLI e MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · **Italiano** · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installazione)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#agenti-ia-e-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#contributori)

**[Sito web](https://bbdyno.github.io/GestureHub/)** · **[Download](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Note tecniche](ARCHITECTURE.md)** · **[Temi](https://github.com/bbdyno/gesturehub-themes)**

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
| Server MCP per agenti IA | - | - | **✓** |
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

</td>
<td width="50%" valign="top">

### 🧪 I test nello stesso posto
I passaggi di controllo dello schermo confrontano con immagini di riferimento e salvano un'immagine delle differenze. Esporta in codice XCUITest, genera JUnit ed esegui monkey test con seed.

### 🥽 Ogni dispositivo, ogni tasto
Tasto laterale, tasto Azione e Controllo fotocamera su iPhone e iPad, la corona di Watch, il telecomando della TV, la cerniera dell'iPhone pieghevole, e sguardo, pinch e punto di vista su Vision Pro.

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

1. **[Scarica GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Apri il DMG e trascina GestureHub nella cartella Applicazioni.
3. Avvia un simulatore e apri GestureHub. Puoi anche avviare un dispositivo dal menu dei dispositivi nella barra degli strumenti.

Prima volta con GestureHub? La [guida utente](https://bbdyno.github.io/GestureHub/guide/) illustra il controllo diretto, gli scenari e il collegamento di `gesturectl` e MCP.

> [!NOTE]
> **Requisiti**: macOS 26 o successivo, un Mac con Apple Silicon, Xcode con i runtime del simulatore (testato con Xcode 27.2).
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

**Vision Pro**: il clic guarda e fa pinch, ⌥-trascina è un pinch a due mani, ⌘-trascina orbita attorno al punto di vista, ⌘⌥-trascina sposta il punto di vista e lo scorrimento ruota la Digital Crown.

## Riga di comando e CI

L'app include `gesturectl`, che usa lo stesso motore (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # swipe verso l'alto a tre dita
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # pinch verso l'interno a cinque dita
gesturectl run login.json --junit report.xml             # esegue uno scenario come test, output JUnit
gesturectl run login.json --all-devices                  # su ogni dispositivo avviato, uno dopo l'altro
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` termina con un codice diverso da zero in caso di errore, quindi si inserisce direttamente in GitHub Actions o Jenkins.

## Agenti IA e MCP

`gesturectl mcp` è un server MCP con 41 strumenti. Un agente prende in prestito un dispositivo (`acquire_device`) e fa tap, swipe, pinch, digita testo, cattura screenshot ed esegue scenari.
I **lease dei dispositivi** impediscono a più agenti e persone di usare lo stesso simulatore contemporaneamente, e gli agenti non prendono mai un dispositivo in uso da una persona o contrassegnato come protetto.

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
- **Sfoglia temi**: installa i temi direttamente dal repository pubblico [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes), oppure trascina un file `.ghtheme` sull'app.

Hai creato un tema tutto tuo? Invialo come pull request al repository dei temi.

<br clear="right">

## Compilare dal codice sorgente

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # compila e apre build/GestureHub.app
swift test                       # test unitari
```

- DMG di release (firmato e autenticato): `./scripts/package-release.sh`
- Come funziona, percorsi di input per dispositivo, limiti: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Cartella | Cosa fa |
| --- | --- |
| `Sources/GestureHub` | L'app per macOS (SwiftUI) |
| `Sources/gesturectl` | Strumento da riga di comando e server MCP |
| `Sources/GestureKit` | Pianificazione e riproduzione dei gesti, scenari, confronto immagini, JUnit, esportazione XCUITest |
| `Sources/SimBridge` | Livello Objective-C che carica CoreSimulator e SimulatorKit in fase di esecuzione |
| `GestureLab/` | App di test iOS installata nel simulatore per la verifica |
| `docs/` | Sito web (GitHub Pages) |

## Buono a sapersi

- GestureHub si basa su **framework privati** di Xcode, quindi un aggiornamento importante di Xcode può romperlo. Cerca ciò che gli serve in fase di esecuzione e ti segnala cosa non è disponibile.
- Il formato dei messaggi per tre o più dita non è pubblicato da Apple; è stato ricostruito tramite osservazione e verificato sul runtime iOS 27.0.
- I dispositivi fisici (iPhone via USB o wireless) non sono supportati.

## Contribuire

Segnala bug e idee nelle [Issues](https://github.com/bbdyno/GestureHub/issues). Le pull request sono benvenute, così come le traduzioni di questo README.

## Contributori

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licenza

[GPL-3.0](LICENSE). Le icone dell'inspector usano [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) e [Lucide](https://github.com/lucide-icons/lucide) (ISC). Per i dettagli consulta [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV e Vision Pro sono marchi di Apple Inc. GestureHub non è affiliato ad Apple.
