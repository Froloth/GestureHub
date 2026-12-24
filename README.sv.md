<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="GestureHub-ikon">

# GestureHub

### Rör vid simulatorn som om du höll den i handen.

En macOS-app som skickar **riktig multitouch** till Xcode Simulator och hanterar dina enheter från en **gemensam Simulator Hub**.<br>
Gester med 10 fingrar, 3D-gångjärnsscen för iPhone Duo, omedelbar frysning med 0 % CPU, Vision OCR på 0,26 s och proxyfri nätverksmockning,<br>
plus fjärrstyrning via webbläsare och Linux · Windows med CLI och MCP v2 på ett och samma ställe.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · **Svenska**

[![Senaste versionen](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#installation)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Licens: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domänverktyg)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ai-agenter-och-mcp)
[![Bidragsgivare](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#bidragsgivare)

**[Webbplats](https://froloth.github.io/GestureHub/sv/)** · **[Användarguide](https://froloth.github.io/GestureHub/sv/guide/)** · **[Blogg](https://froloth.github.io/GestureHub/sv/blog/)** · **[Ladda ner](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Tekniska anteckningar](ARCHITECTURE.md)** · **[Funktionsöversikt](docs/CAPABILITY_LEDGER.md)** · **[Teman](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="GestureHubs huvudfönster: en iPhone-skärm i mitten, verktygsfältet till vänster och inspektören till höger där en nypgest ställs in">
</picture>

</div>

<br>

## Varför GestureHub

Xcodes enhetsfönster och Simulator stannar vid **två** fingrar. Koordinatbaserade gester i XCUITest stannar också vid nyp och rotation med två fingrar.
GestureHub generaliserar samma indataväg som Xcode använder, tar bort gränsen för antalet fingrar och gör det du gör för hand till något du kan upprepa, spela in och verifiera.

|  | Simulator · enhetsfönster | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Tryck, svep och nyp med 3+ fingrar | - | - | **✓** (upp till 10) |
| Systemgester från skärmkanten | ✓ | - | **✓** |
| Direkt styrning av flera fingrar med musen | upp till 2 | - | **✓** |
| Inspelning, uppspelning, scenarier | - | i kod | **✓** |
| Visuella regressionstester (referensbilder) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| MCP-server för AI-agenter (AX-träd, WebInspector, överlämning) | - | - | **✓** |
| Omedelbar frysning med 0 % CPU (&lt;10 ms) · APFS CoW-ögonblicksbilder · installationscache &lt;5 ms | - | - | **✓** |
| Vision OCR på 0,26 s · proxyfri `URLSession`-nätverksmockning · CPU-profilerare | - | - | **✓** |
| 3D-gångjärnsscen för iPhone Duo · 1:1-flytt · Framvy (`⌥⌘0`) · Återställ (`⌘0`) | delvis | - | **✓** |
| VM-fri fjärrstyrd Web Hub &amp; MCP för Linux · Windows · webbläsare | - | - | **✓** |
| Automatisering av fysiska iPhone · iPad · Apple Watch | - | ✓ | **✓** (HID · XCTest) |
| Blick, nyp och tvåhandsnyp på Vision Pro | ✓ | delvis | **✓** |

## Funktioner

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Många fingrar, en mus
⇧-klicka för att fästa fingrar på plats och dra sedan för att flytta alla samtidigt. ⌥ nyper och roterar, ⌘ flyttar ett enskilt finger. Nyp och rotation på styrplattan blir två fingrar precis som de är.

### 🎯 Nio precisa gester
Tryck, långt tryck, dra, svep, nyp, rotera, nyp + rotera, kantgest, dra och släpp. Ställ in radie, vinkel, längd och easing med siffror och förhandsgranska banan.

### ⏺️ Spela in och spela upp
Spela in det du gör för hand som ett scenario och kombinera sedan gester, knappar, textinmatning, skärmkontroller, en låst statusrad och plats i ett och samma flöde.

### 🧭 AX-träd, WebInspector och sensoruppspelning
Läs simulatorns tillgänglighetsträd med kompakta deltan, elementåtgärder och numrerade skärmbildsguider. Inspektera `WKWebView`-sidor utan Safari (med automatisk maskering av hemligheter) och förbered flerkanaliga sensortidslinjer med det MIT-licensierade paketet `SensorReplay`.

</td>
<td width="50%" valign="top">

### 🧪 Testning, diagnostik och turboruntime
Omedelbar frysning med 0 % CPU (`freeze`), APFS Copy-on-Write-ögonblicksbilder (`saved`), `<5 ms` Mach-O `LC_UUID`-installationscache (`app-cache`), tryck på text via Vision OCR på 0,26 s (`ocr tap`), proxyfri `URLSession`-nätverksinspelning och felsimulering (`net`), Speedscope CPU-profilerare (`profile`), HIG-tillgänglighetsgranskning (`ax audit`), JUnit, XCUITest-export och seedade monkey-tester.

### 🥽 Vikbar 3D, Vision Pro, fysiska enheter och Web Hub
3D-gångjärnsscen med 31 ben för iPhone Duo (0,05 ms zero-copy liveskärmar, skelettanpassad 3D-raycast, projicerade `⌥`/`⌥⇧`-multitouchcirklar, fysiska 3D-knappar i titan, 1:1-flytt av enhetens position, `⌥⌘0` Framvy och `⌘0` återställ till standard, dubbel skärmbild), knappar på iPhone/iPad, Watch-krona och parkoppling, TV-fjärrkontroll, blick/nyp på Vision Pro, fysisk CoreDevice HID och krypterad XCTest-körare samt en inbyggd Web Hub (`serve`) och `gesturectl-remote` för Linux, Windows och webbläsare.

### 🤖 Agentklar MCP v2 och budgetar
8 åtgärdsmultiplexade domänverktyg i MCP v2 (48 % mindre verktygsschema, strukturerad JSON med korta sammanfattningar, 1x JPEG-skärmbilder, `--legacy-tools` för de ursprungliga 41 verktygen), automatiska startbudgetar för värdens RAM och disk, identifiering av externa verktyg och artig överlämning mellan agenter.

### 🎨 Färger du redan känner igen
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Ett tema är en enda JSON-fil, så du kan göra och dela egna.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Fliken Scenario i temat Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Fliken Enhet i temat Catppuccin Latte">
</div>

## Installation

1. **[Ladda ner GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Öppna DMG-filen och dra GestureHub till mappen Program.
3. Starta en simulator och öppna GestureHub. Du kan också starta en enhet från enhetsmenyn i verktygsfältet.

Ny med GestureHub? [Användarguiden](https://froloth.github.io/GestureHub/sv/guide/) går igenom direktstyrning, scenarier och hur du kopplar in `gesturectl` och MCP.

> [!NOTE]
> **Krav**: macOS 26 eller senare, en Mac med Apple Silicon, Xcode med simulatorkörmiljöer (testat med Xcode 27.3).
> Appen är signerad med Developer ID och notariserad av Apple. Den använder Xcodes simulatorramverk direkt och distribueras därför här i stället för i App Store.
> Appen finns på 16 språk och följer språket på din Mac. Du kan också välja språk under Inställningar > Allmänt.

## Direktstyrning

Använd musen eller styrplattan på skärmen i mitten så når rörelsen simulatorn som multitouch. Tipsfältet högst upp visar vad de modifierartangenter du håller ned kommer att göra, och varje finger som rör skärmen visar sitt nummer och sitt spår.

| Indata | Resultat |
| --- | --- |
| **Dra** | Rör med så många fingrar sida vid sida som är inställt i verktygsfältet till vänster (⌘1-⌘5) |
| **⇧-klick** | Fäster ett finger där (upp till 10). ⇧-klicka på ett fäst finger för att ta bort det, ⇧-dra för att flytta det |
| Dra *(med fästa fingrar)* | Alla fästa fingrar rör sig tillsammans. Ett vanligt klick är ett tryck med N fingrar |
| **⌥-dra** | Nyp och rotera (runt de fästa fingrarnas mittpunkt om det finns några) |
| **⌘-dra** *(med fästa fingrar)* | De fästa fingrarna ligger kvar medan bara fingret under pekaren rör sig |
| **⌥⇧-dra** | Flyttar flera fingrar parallellt |
| Dra från en kant | Systemgester som hemindikatorn och Notiscenter (håll ned ⌃ för att stänga av) |
| Styrplatta | Nyp och rotation som två fingrar, rullning som dragning med ett finger |
| Högerklick | Fäst ett finger, tryck eller långt tryck, ange en gests startpunkt, kopiera koordinater |
| Tangentbord | Klicka på skärmen och skriv för att skicka tangenter till enheten (koreansk inmatning ingår) |
| Esc | Tar bort alla fästa fingrar |
| **Högerdra · ⇧-rullning** *(3D Duo)* | Flyttar 3D-enhetsmodellens position 1:1 (eller välj läget **Flytta** i det nedre 3D-fältet) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** återställer en roterad/flyttad 3D-vy rakt framifrån i mitten; **⌘0** återställer riktning, 3D-rotation, position och zoom, fästa fingrar och fryst läge med bibehållen vikvinkel |

**Vision Pro**: klick tittar och nyper, ⌥-dra är ett tvåhandsnyp, ⌘-dra kretsar runt synvinkeln, ⌘⌥-dra flyttar synvinkeln och rullning vrider Digital Crown.

## Kommandorad och CI

Appen innehåller `gesturectl`, som använder samma motor (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # svep uppåt med tre fingrar
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # nyp ihop med fem fingrar
gesturectl ax describe                                   # tillgänglighetsträd (eller kompakt delta)
gesturectl ax tap --label "Sign In"                      # tryck via AX-etikett / identifierare / roll
gesturectl ax audit                                      # automatisk HIG-tillgänglighetsgranskning (44pt-ytor, etiketter)
gesturectl ocr tap "Sign In"                             # textutläsning med Vision OCR på 0,26 s och direkt tryck
gesturectl freeze && gesturectl thaw                     # omedelbar frysning med 0 % CPU och väckning på <10 ms
gesturectl saved save clean-auth                         # omedelbar ögonblicksbild av simulatorn med APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # proxyfri URLSession-felmockning direkt i processen
gesturectl profile com.example.App --secs 5 --out p.json # Speedscope-kompatibel samplande CPU-profilerare
gesturectl serve --port 8080 --lan --token T             # live Web Hub + delningslänkar + fjärråtkomst till /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # fjärrbrygga för CLI och MCP på Linux, Windows och WSL
gesturectl logs com.example.App --seconds 5              # strömma appens enhetliga loggar
gesturectl webinspector list                             # WKWebView-mål utan Safari (simulator och USB)
gesturectl budget --json                                 # värdens startbudget för simulatorer och ägare
gesturectl physical list                                 # anslutna fysiska iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # kör ett scenario som test, JUnit-utdata
gesturectl run login.json --all-devices                  # på varje startad enhet i tur och ordning
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` avslutas med en nollskild kod vid fel, så det passar direkt in i GitHub Actions eller Jenkins.

## AI-agenter och MCP

`gesturectl mcp` kör en tokeneffektiv **MCP v2**-server med 8 åtgärdsmultiplexade domänverktyg (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`) som minskar `tools/list` med 48 %, returnerar `structuredContent` med enradssammanfattningar, stöder 1x JPEG-skärmbilder med valfria numrerade AX-guider och bakar in AX-deltan direkt i åtgärdssvar (`describe: true`). Skicka med `--legacy-tools` för att behålla de ursprungliga 41 verktygen vid namn. En färdig agentskill ingår i [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Enhetslån, budgetar och samarbetsinriktad överlämning (`handoff`)** hindrar flera agenter och människor från att krocka på samma simulator: startbudgetar för värdens RAM och disk förhindrar okontrollerade starter (och reserverar alltid en plats för Xcode Previews), externa körningar av `xcodebuild` och `simctl` upptäcks på ett säkert sätt, skyddade eller manuellt styrda enheter tas aldrig över, och agenter kan artigt begära eller lämna ifrån sig enheter med `handoff`.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Teman

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Temainställningar">

Välj ett i Inställningar (⌘,) > **Teman**, eller byt snabbt via Visa > Tema.

- Grundteman: System, Ljust, Mörkt
- 12 paletter från utvecklarverktyg: Catppuccin Latte och Mocha, Dracula, GitHub Dark och Light, Gruvbox Dark och Light, Nord, One Dark, Solarized Dark och Light, Tokyo Night
- **Genomskinlighet**: skrivbordet syns genom ytan bakom enheten. Av när "Minska genomskinlighet" är på.
- **Bläddra bland teman**: installera teman direkt från det publika förrådet [gesturehub-themes](https://github.com/Froloth/gesturehub-themes), eller släpp en `.ghtheme`-fil på appen.

Har du gjort ett eget tema? Skicka det som en pull request till temaförrådet.

<br clear="right">

## Bygg från källkod

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # bygger och öppnar build/GestureHub.app
swift test                       # enhetstester
```

- Release-DMG (signerad och notariserad): `./scripts/package-release.sh`
- Hur det fungerar, indatavägar per enhet, begränsningar: **[ARCHITECTURE.md](ARCHITECTURE.md)** och **[Funktionsöversikt](docs/CAPABILITY_LEDGER.md)**

| Mapp | Vad den gör |
| --- | --- |
| `Sources/GestureHub` | Inbyggd macOS 26 Simulator Hub-app i 3 kolumner (SwiftUI · vikbar 3D-scen i SceneKit) |
| `Sources/gesturectl` | Kommandoradsverktyg och MCP v2 / legacy-server |
| `scripts/gesturectl-remote` | Fjärrbrygga utan beroenden för CLI och HTTP `/api/mcp` på Linux, Windows (`.cmd`) och WSL |
| `Sources/GestureKit` | Gestmotor, 0 % CPU-frysning, Vision OCR, proxyfri nätverksmockning, profilerare, APFS-ögonblicksbilder, Web Hub, AX-träd, budgetar och handoff, WebInspector, brygga för fysiska enheter, MCP-server |
| `Sources/SimBridge` | Objective-C-lager för CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation och Vision |
| `Packages/ViewInspector` | TCC-fri 3D-inspektör i Metal för vyhierarkier i felsökningssignerade simulatorappar |
| `Packages/SensorReplay` | Fristående MIT-licensierat Swift-paket för att läsa förberedda sensortidslinjer i iOS- och watchOS-appar |
| `PhysicalRunner/` | Användarsignerad krypterad (AES-256-GCM) XCTest-körare för fysiska iPhone, iPad och Apple Watch |
| `skills/gesturehub/` | Agentskill och kortfattad referensdokumentation för MCP v2-arbetsflöden |
| `GestureLab/` | iOS-testapp som installeras i simulatorn för verifiering |
| `site/` · `docs/` | Webbplats på 16 språk, användarguide och teknikblogg (GitHub Pages) |

## Bra att veta

- GestureHub bygger på Xcodes **privata ramverk**, så en större ändring i Xcode kan få det att sluta fungera. Appen letar upp det den behöver vid körning och talar om vad som saknas.
- Meddelandeformatet för tre eller fler fingrar är inte publicerat av Apple. Det har tagits fram genom observation och verifierats på körmiljön för iOS 27.0.
- Automatisering för fysiska iPhone, iPad och Apple Watch finns via `gesturectl physical` och MCP `physical` (kräver explicit UUID-tillåtelse per session och en upplåst enhet; lösenkodslås nekar inmatning men tillåter fortfarande skärmbilder).

## Om Froloth

**[Froloth](https://github.com/Froloth)** är en organisation för öppen källkod skapad av två passionerade iOS-utvecklare. Vi bryr oss mycket om att bygga och dela bättre utvecklingsmiljöer och verktyg, och vi utforskar och skapar aktivt agentbaserade plattformar och automatiseringsarbetsflöden.

## Bidra

Rapportera buggar och idéer under [Issues](https://github.com/Froloth/GestureHub/issues). Pull requests är välkomna, liksom översättningar av den här README-filen.

## Bidragsgivare

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licens

[GPL-3.0](LICENSE) för GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) är separat licensierat under MIT så att appar kan bädda in det utan GPL-åtaganden. Ikonerna i inspektören kommer från [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) och [Lucide](https://github.com/lucide-icons/lucide) (ISC). Se [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) för detaljer.

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV och Vision Pro är varumärken som tillhör Apple Inc. GestureHub är inte knutet till Apple.
