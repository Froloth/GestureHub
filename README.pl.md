<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Ikona GestureHub">

# GestureHub

### Obsługuj Simulator tak, jakby był w twojej dłoni.

Aplikacja na macOS, która wysyła **prawdziwy multi-touch** do Simulatora z Xcode i zarządza twoją flotą ze **zunifikowanego Simulator Huba**.<br>
Gesty 10-palcowe, scena 3D z zawiasem iPhone'a Duo, natychmiastowe zamrożenie przy 0% CPU, Vision OCR w 0,26 s i mockowanie sieci bez proxy,<br>
a do tego zdalna automatyzacja z przeglądarki oraz Linuxa · Windowsa przez CLI i MCP v2 w jednym miejscu.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · **Polski** · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#instalacja)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 narzędzi domenowych)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#agenci-ai-i-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#współtwórcy)

**[Strona](https://froloth.github.io/GestureHub/pl/)** · **[Przewodnik użytkownika](https://froloth.github.io/GestureHub/pl/guide/)** · **[Blog](https://froloth.github.io/GestureHub/pl/blog/)** · **[Pobierz](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notatki techniczne](ARCHITECTURE.md)** · **[Rejestr możliwości](docs/CAPABILITY_LEDGER.md)** · **[Motywy](https://github.com/Froloth/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Główne okno GestureHub: ekran iPhone'a pośrodku, pasek narzędzi po lewej i inspektor po prawej z ustawieniami gestu szczypania">
</picture>

</div>

<br>

## Dlaczego GestureHub

Okno urządzeń w Xcode i Simulator kończą się na **dwóch** palcach. Gesty oparte na współrzędnych w XCUITest też nie wychodzą poza szczypanie i obrót dwoma palcami.
GestureHub uogólnia tę samą ścieżkę wejścia, z której korzysta Xcode, znosi limit palców i zamienia to, co robisz ręcznie, w coś, co można powtarzać, nagrywać i weryfikować.

|  | Simulator · okno urządzeń | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Stuknięcie, przesunięcie, szczypanie 3+ palcami | - | - | **✓** (do 10) |
| Systemowe gesty od krawędzi | ✓ | - | **✓** |
| Bezpośrednie sterowanie wieloma palcami za pomocą myszy | do 2 | - | **✓** |
| Nagrywanie, odtwarzanie, scenariusze | - | w kodzie | **✓** |
| Wizualne testy regresji (obrazy wzorcowe) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| Serwer MCP dla agentów AI (drzewo AX, WebInspector, handoff) | - | - | **✓** |
| Natychmiastowe zamrożenie 0% CPU (&lt;10 ms) · migawki APFS CoW · pamięć podręczna instalacji &lt;5 ms | - | - | **✓** |
| Vision OCR w 0,26 s · mockowanie sieci `URLSession` bez proxy · profiler CPU | - | - | **✓** |
| Scena 3D z zawiasem iPhone'a Duo · Przesuwanie 1:1 · Widok z przodu (`⌥⌘0`) · Reset (`⌘0`) | częściowo | - | **✓** |
| Zdalny Web Hub i MCP bez VM na Linuxie · Windowsie · w przeglądarce | - | - | **✓** |
| Automatyzacja fizycznego iPhone'a · iPada · Apple Watcha | - | ✓ | **✓** (HID · XCTest) |
| Wzrok, szczypnięcie i szczypnięcie oburącz na Vision Pro | ✓ | częściowo | **✓** |

## Funkcje

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Wiele palców, jedna mysz
⇧-kliknięcie przypina palce w miejscu, a przeciągnięcie przesuwa je wszystkie razem. ⌥ szczypie i obraca, ⌘ porusza jednym palcem niezależnie od reszty. Szczypanie i obrót na gładziku trafiają do symulatora po prostu jako dwa palce.

### 🎯 Dziewięć precyzyjnych gestów
Stuknięcie, długie naciśnięcie, przeciąganie, przesunięcie, szczypanie, obrót, szczypanie + obrót, krawędź, przeciągnij i upuść. Promień, kąt, czas trwania i krzywą przejścia (easing) ustawiasz liczbowo, a ścieżkę widzisz w podglądzie.

### ⏺️ Nagrywanie i odtwarzanie
Nagraj jako scenariusz to, co robisz ręcznie, a potem połącz gesty, przyciski, wpisywanie tekstu, sprawdzanie ekranu, zamrożony pasek statusu i lokalizację w jeden przepływ.

### 🧭 Drzewo AX, WebInspector i SensorReplay
Odczytuj drzewo dostępności symulatora ze zwięzłymi deltami, akcjami na elementach i zrzutami ekranu z ponumerowanymi prowadnicami. Badaj widoki `WKWebView` bez Safari (z automatycznym maskowaniem sekretów) i przygotowuj wielokanałowe osie czasu czujników za pomocą `SensorReplay` SDK na licencji MIT.

</td>
<td width="50%" valign="top">

### 🧪 Testy, diagnostyka i środowisko turbo
Natychmiastowe zamrożenie przy 0% CPU (`freeze`), migawki APFS Copy-on-Write (`saved`), pamięć podręczna instalacji Mach-O `LC_UUID` `<5 ms` (`app-cache`), stuknięcie po tekście dzięki Vision OCR w 0,26 s (`ocr tap`), przechwytywanie ruchu i symulacja awarii `URLSession` bez proxy (`net`), profiler CPU Speedscope (`profile`), audyty dostępności HIG (`ax audit`), JUnit, eksport XCUITest i testy monkey z ziarnem (seed).

### 🥽 Składane 3D, Vision Pro, fizyczne i Web Hub
Scena 3D iPhone'a Duo z 31-kostnym zawiasem (ekrany na żywo zero-copy 0,05 ms, raycasting 3D z bone skinningiem, rzutowane okręgi multi-touch `⌥`/`⌥⇧`, fizyczne tytanowe przyciski 3D, przesuwanie pozycji urządzenia 1:1, `⌥⌘0` Widok z przodu i `⌘0` reset do domyślnych, podwójny zrzut), przyciski iPhone'a/iPada, koronka i parowanie Watcha, pilot TV, wzrok/szczypnięcie na Vision Pro, fizyczne CoreDevice HID i szyfrowany runner XCTest, a także wbudowany Web Hub (`serve`) oraz `gesturectl-remote` dla Linuxa, Windowsa i przeglądarek.

### 🤖 Gotowy dla agentów MCP v2 i budżety
8 narzędzi domenowych MCP v2 multipleksowanych po akcji (schemat narzędzi mniejszy o 48%, ustrukturyzowany JSON + zwięzłe podsumowania, zrzuty JPEG 1x, `--legacy-tools` dla dotychczasowych 41 narzędzi), automatyczne budżety uruchamiania pod kątem RAM-u/dysku hosta, wykrywanie zewnętrznych narzędzi i kooperacyjne przekazanie (handoff).

### 🎨 Kolory, które już znasz
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Motyw to jeden plik JSON, więc łatwo stworzyć własny i się nim podzielić.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Karta Scenariusz w motywie Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Karta Urządzenie w motywie Catppuccin Latte">
</div>

## Instalacja

1. **[Pobierz GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Otwórz DMG i przeciągnij GestureHub do folderu Aplikacje.
3. Uruchom symulator i otwórz GestureHub. Urządzenie możesz też uruchomić z menu urządzeń na pasku narzędzi.

Pierwszy raz z GestureHub? [Przewodnik użytkownika](https://froloth.github.io/GestureHub/pl/guide/) omawia bezpośrednie sterowanie, scenariusze oraz podłączanie `gesturectl` i MCP.

> [!NOTE]
> **Wymagania**: macOS 26 lub nowszy, Mac z Apple Silicon, Xcode ze środowiskami uruchomieniowymi symulatora (testowano na Xcode 27.3).
> Aplikacja jest podpisana certyfikatem Developer ID i notaryzowana przez Apple. Korzysta bezpośrednio z frameworków symulatora w Xcode, dlatego jest dystrybuowana tutaj, a nie przez App Store.
> Aplikacja jest dostępna w 16 językach i używa języka ustawionego na Macu. Język możesz też wybrać w Ustawienia > Ogólne.

## Bezpośrednie sterowanie

Używaj myszy lub gładzika na ekranie pośrodku, a ruch trafi do symulatora jako multi-touch. Pasek podpowiedzi u góry pokazuje, co zrobią przytrzymane klawisze modyfikujące, a każdy palec dotykający ekranu wyświetla swój numer i ślad.

| Wejście | Efekt |
| --- | --- |
| **Przeciągnięcie** | Dotyk tyloma palcami obok siebie, ile ustawiono na pasku narzędzi po lewej (⌘1-⌘5) |
| **⇧ kliknięcie** | Przypina tam palec (do 10). ⇧-kliknięcie przypiętego palca go usuwa, a ⇧-przeciągnięcie go przesuwa |
| Przeciągnięcie *(z przypiętymi palcami)* | Wszystkie przypięte palce poruszają się razem. Zwykłe kliknięcie to stuknięcie N palcami |
| **⌥ przeciągnięcie** | Szczypanie i obrót (wokół środka przypiętych palców, jeśli są) |
| **⌘ przeciągnięcie** *(z przypiętymi palcami)* | Przypięte palce zostają na ekranie, a porusza się tylko palec pod kursorem |
| **⌥⇧ przeciągnięcie** | Przesuwa kilka palców równolegle |
| Przeciągnięcie od krawędzi | Gesty systemowe, np. wskaźnik ekranu początkowego i centrum powiadomień (przytrzymaj ⌃, aby wyłączyć) |
| Gładzik | Szczypanie i obrót jako dwa palce, przewijanie jako przeciąganie jednym palcem |
| Prawy klik | Przypięcie palca, stuknięcie lub długie naciśnięcie, ustawienie punktu początkowego gestu, kopiowanie współrzędnych |
| Klawiatura | Kliknij ekran i pisz, aby wysyłać klawisze do urządzenia (także wprowadzanie po koreańsku) |
| Esc | Usuwa wszystkie przypięte palce |
| **Przeciągnięcie prawym · ⇧ przewijanie** *(3D Duo)* | Przesuwa pozycję modelu 3D urządzenia w skali 1:1 (albo wybierz tryb **Przesuwanie** na dolnym pasku 3D) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** przywraca obrócony/przesunięty widok 3D na środek z przodu; **⌘0** przywraca domyślną orientację, obrót, pozycję i zoom 3D, przypięte palce oraz stan zamrożenia z zachowaniem bieżącego kąta złożenia |

**Vision Pro**: kliknięcie to spojrzenie i szczypnięcie, ⌥ przeciągnięcie to szczypnięcie oburącz, ⌘ przeciągnięcie obraca punkt widzenia po orbicie, ⌘⌥ przeciągnięcie przesuwa punkt widzenia, a przewijanie obraca koronkę Digital Crown.

## Wiersz poleceń i CI

Aplikacja zawiera `gesturectl`, który korzysta z tego samego silnika (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # przesunięcie trzema palcami w górę
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # szczypanie pięcioma palcami do środka
gesturectl ax describe                                   # drzewo dostępności (lub zwięzła delta)
gesturectl ax tap --label "Sign In"                      # stuknięcie po etykiecie / identyfikatorze / roli AX
gesturectl ax audit                                      # automatyczny audyt dostępności HIG (cele 44pt, etykiety)
gesturectl ocr tap "Sign In"                             # odczyt tekstu Vision OCR w 0,26 s i natychmiastowe stuknięcie
gesturectl freeze && gesturectl thaw                     # natychmiastowe zamrożenie 0% CPU i wybudzenie w <10 ms
gesturectl saved save clean-auth                         # błyskawiczna migawka symulatora APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # mockowanie błędów URLSession w procesie bez proxy
gesturectl profile com.example.App --secs 5 --out p.json # próbkowany profiler CPU zgodny ze Speedscope
gesturectl serve --port 8080 --lan --token T             # Web Hub na żywo + linki do udostępniania + zdalne /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # zdalny mostek CLI i MCP na Linuxie, Windowsie i WSL
gesturectl logs com.example.App --seconds 5              # strumieniowanie zunifikowanych logów aplikacji
gesturectl webinspector list                             # cele WKWebView bez Safari (symulator i USB)
gesturectl budget --json                                 # budżet uruchamiania symulatorów i właściciele na hoście
gesturectl physical list                                 # podłączone fizyczne iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # scenariusz jako test, wynik w formacie JUnit
gesturectl run login.json --all-devices                  # na każdym uruchomionym urządzeniu po kolei
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` w razie błędu kończy się niezerowym kodem wyjścia, więc od razu pasuje do GitHub Actions czy Jenkinsa.

## Agenci AI i MCP

`gesturectl mcp` uruchamia wydajny tokenowo serwer **MCP v2** z 8 narzędziami domenowymi multipleksowanymi po akcji (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`), które zmniejszają rozmiar `tools/list` o 48%, zwracają `structuredContent` z jednowierszowymi podsumowaniami, obsługują zrzuty ekranu JPEG 1x z opcjonalnymi ponumerowanymi prowadnicami AX i dołączają delty AX do odpowiedzi po akcjach (`describe: true`). Przekaż `--legacy-tools`, aby zachować dotychczasowe 41 narzędzi po nazwie. Gotowy skill dla agentów znajduje się w [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Dzierżawa urządzeń, budżety i kooperacyjne przekazanie (handoff)** zapobiegają kolizjom wielu agentów i ludzi na tym samym symulatorze: budżety RAM-u i dysku hosta blokują nadmierne uruchamianie (zawsze zostawiając miejsce dla Xcode Previews), zewnętrzne wywołania `xcodebuild`/`simctl` są bezpiecznie wykrywane, urządzenia chronione lub obsługiwane przez człowieka nigdy nie są przejmowane, a agenci mogą uprzejmie poprosić o urządzenie lub je zwolnić za pomocą `handoff`.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Motywy

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Ustawienia motywów">

Wybierz motyw w Ustawieniach (⌘,) > **Motywy** albo szybko przełącz go w menu Widok > Motyw.

- Podstawowe: Systemowy, Jasny, Ciemny
- 12 palet z narzędzi deweloperskich: Catppuccin Latte i Mocha, Dracula, GitHub Dark i Light, Gruvbox Dark i Light, Nord, One Dark, Solarized Dark i Light, Tokyo Night
- **Półprzezroczystość**: biurko prześwituje przez płótno za urządzeniem. Wyłączona, gdy włączona jest opcja „Zmniejsz przezroczystość”.
- **Przeglądaj motywy**: instaluj motywy prosto z publicznego repozytorium [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) albo upuść plik `.ghtheme` na aplikację.

Masz własny motyw? Wyślij go jako pull request do repozytorium motywów.

<br clear="right">

## Kompilacja ze źródeł

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # buduje i otwiera build/GestureHub.app
swift test                       # testy jednostkowe
```

- DMG wydania (podpisany i notaryzowany): `./scripts/package-release.sh`
- Jak to działa, ścieżki wejścia dla poszczególnych urządzeń, ograniczenia: **[ARCHITECTURE.md](ARCHITECTURE.md)** i **[Rejestr możliwości](docs/CAPABILITY_LEDGER.md)**

| Folder | Do czego służy |
| --- | --- |
| `Sources/GestureHub` | Natywna 3-kolumnowa aplikacja Simulator Hub na macOS 26 (SwiftUI · składana scena 3D SceneKit) |
| `Sources/gesturectl` | Narzędzie wiersza poleceń i serwer MCP v2 / legacy |
| `scripts/gesturectl-remote` | Zdalny mostek CLI i HTTP `/api/mcp` bez zależności dla Linuxa, Windowsa (`.cmd`) i WSL |
| `Sources/GestureKit` | Silnik gestów, zamrażanie 0% CPU, Vision OCR, mockowanie sieci bez proxy, profiler, migawki APFS, Web Hub, drzewo AX, budżety/handoff, WebInspector, mostek urządzeń fizycznych, serwer MCP |
| `Sources/SimBridge` | Warstwa w Objective-C dla CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation i Vision |
| `Packages/ViewInspector` | Inspektor hierarchii widoków 3D Metal bez TCC dla aplikacji symulatora podpisanych w trybie debug |
| `Packages/SensorReplay` | Niezależny pakiet Swift na licencji MIT do odczytu przygotowanych osi czasu czujników w aplikacjach iOS/watchOS |
| `PhysicalRunner/` | Podpisany przez użytkownika i szyfrowany (AES-256-GCM) runner XCTest dla fizycznego iPhone'a, iPada i Apple Watcha |
| `skills/gesturehub/` | Skill agenta i zwięzła dokumentacja referencyjna dla przepływów MCP v2 |
| `GestureLab/` | Testowa aplikacja iOS instalowana w symulatorze do weryfikacji |
| `site/` · `docs/` | Strona internetowa w 16 językach, przewodnik użytkownika i blog inżynierski (GitHub Pages) |

## Warto wiedzieć

- GestureHub opiera się na **prywatnych frameworkach** Xcode, więc duża zmiana w Xcode może go zepsuć. Potrzebne elementy wyszukuje w czasie działania i informuje, czego brakuje.
- Apple nie publikuje formatu komunikatów dla trzech i więcej palców; odtworzono go na podstawie obserwacji i zweryfikowano w środowisku iOS 27.0.
- Automatyzacja fizycznego iPhone'a, iPada i Apple Watcha jest dostępna przez `gesturectl physical` i MCP `physical` (wymaga jawnego zezwolenia na UUID dla sesji oraz odblokowanego urządzenia; blokada kodem blokuje wprowadzanie danych, ale wciąż pozwala robić zrzuty ekranu).

## O Froloth

**[Froloth](https://github.com/Froloth)** to organizacja open source założona przez dwóch pełnych pasji programistów iOS. Zależy nam na budowaniu i dzieleniu się lepszymi środowiskami oraz narzędziami programistycznymi, a także aktywnie badamy i tworzymy platformy oparte na agentach AI oraz przepływy automatyzacji.

## Współtworzenie

Błędy i pomysły zgłaszaj w [Issues](https://github.com/Froloth/GestureHub/issues). Pull requesty są mile widziane, podobnie jak tłumaczenia tego README.

## Współtwórcy

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licencja

[GPL-3.0](LICENSE) dla GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) ma niezależną licencję MIT, dzięki czemu aplikacje mogą go osadzać bez zobowiązań GPL. Ikony inspektora pochodzą z [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) i [Lucide](https://github.com/lucide-icons/lucide) (ISC). Szczegóły znajdziesz w [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV i Vision Pro są znakami towarowymi Apple Inc. GestureHub nie jest powiązany z Apple.
