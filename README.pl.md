<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Ikona GestureHub">

# GestureHub

### Obsługuj Simulator tak, jakby był w twojej dłoni.

Aplikacja na macOS, która wysyła **prawdziwy multi-touch** do Simulatora z Xcode.<br>
Przesunięcia trzema palcami, szczypanie pięcioma palcami, wzrok i szczypnięcie na Vision Pro, a wszystko to myszą,<br>
plus te same gesty zautomatyzowane przez scenariusze, CLI i MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · **Polski** · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#instalacja)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#agenci-ai-i-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#współtwórcy)

**[Strona](https://bbdyno.github.io/GestureHub/)** · **[Pobierz](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Notatki techniczne](ARCHITECTURE.md)** · **[Motywy](https://github.com/bbdyno/gesturehub-themes)**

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
| Serwer MCP dla agentów AI | - | - | **✓** |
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

</td>
<td width="50%" valign="top">

### 🧪 Testy w tym samym miejscu
Kroki sprawdzania ekranu porównują obraz ze wzorcem i zapisują obraz różnic. Eksportuj do kodu XCUITest, generuj raporty JUnit i uruchamiaj testy monkey z ziarnem (seed).

### 🥽 Każde urządzenie, każdy przycisk
Przycisk boczny, przycisk czynności i Sterowanie aparatem na iPhonie i iPadzie, koronka Watcha, pilot Apple TV, zawias składanego iPhone'a oraz wzrok, szczypnięcie i punkt widzenia na Vision Pro.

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

1. **[Pobierz GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Otwórz DMG i przeciągnij GestureHub do folderu Aplikacje.
3. Uruchom symulator i otwórz GestureHub. Urządzenie możesz też uruchomić z menu urządzeń na pasku narzędzi.

Pierwszy raz z GestureHub? [Przewodnik użytkownika](https://bbdyno.github.io/GestureHub/guide/) omawia bezpośrednie sterowanie, scenariusze oraz podłączanie `gesturectl` i MCP.

> [!NOTE]
> **Wymagania**: macOS 26 lub nowszy, Mac z Apple Silicon, Xcode ze środowiskami uruchomieniowymi symulatora (testowano na Xcode 27.2).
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

**Vision Pro**: kliknięcie to spojrzenie i szczypnięcie, ⌥ przeciągnięcie to szczypnięcie oburącz, ⌘ przeciągnięcie obraca punkt widzenia po orbicie, ⌘⌥ przeciągnięcie przesuwa punkt widzenia, a przewijanie obraca koronkę Digital Crown.

## Wiersz poleceń i CI

Aplikacja zawiera `gesturectl`, który korzysta z tego samego silnika (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # przesunięcie trzema palcami w górę
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # szczypanie pięcioma palcami do środka
gesturectl run login.json --junit report.xml             # scenariusz jako test, wynik w formacie JUnit
gesturectl run login.json --all-devices                  # na każdym uruchomionym urządzeniu po kolei
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

`gesturectl run` w razie błędu kończy się niezerowym kodem wyjścia, więc od razu pasuje do GitHub Actions czy Jenkinsa.

## Agenci AI i MCP

`gesturectl mcp` to serwer MCP z 41 narzędziami. Agent rezerwuje urządzenie (`acquire_device`), a potem stuka, przesuwa, szczypie, pisze, robi zrzuty ekranu i uruchamia scenariusze.
**Rezerwacje urządzeń** nie pozwalają, by kilku agentów i ludzi naraz dotykało tego samego symulatora, a agenci nigdy nie przejmują urządzenia, którego używa człowiek, ani takiego, które oznaczono jako chronione.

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
- **Przeglądaj motywy**: instaluj motywy prosto z publicznego repozytorium [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes) albo upuść plik `.ghtheme` na aplikację.

Masz własny motyw? Wyślij go jako pull request do repozytorium motywów.

<br clear="right">

## Kompilacja ze źródeł

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # buduje i otwiera build/GestureHub.app
swift test                       # testy jednostkowe
```

- DMG wydania (podpisany i notaryzowany): `./scripts/package-release.sh`
- Jak to działa, ścieżki wejścia dla poszczególnych urządzeń, ograniczenia: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Folder | Do czego służy |
| --- | --- |
| `Sources/GestureHub` | Aplikacja na macOS (SwiftUI) |
| `Sources/gesturectl` | Narzędzie wiersza poleceń i serwer MCP |
| `Sources/GestureKit` | Planowanie i odtwarzanie gestów, scenariusze, porównywanie obrazów, JUnit, eksport do XCUITest |
| `Sources/SimBridge` | Warstwa w Objective-C, która ładuje CoreSimulator i SimulatorKit w czasie działania |
| `GestureLab/` | Testowa aplikacja iOS instalowana w symulatorze do weryfikacji |
| `docs/` | Strona internetowa (GitHub Pages) |

## Warto wiedzieć

- GestureHub opiera się na **prywatnych frameworkach** Xcode, więc duża zmiana w Xcode może go zepsuć. Potrzebne elementy wyszukuje w czasie działania i informuje, czego brakuje.
- Apple nie publikuje formatu komunikatów dla trzech i więcej palców; odtworzono go na podstawie obserwacji i zweryfikowano w środowisku iOS 27.0.
- Urządzenia fizyczne (iPhone przez USB lub bezprzewodowo) nie są obsługiwane.

## Współtworzenie

Błędy i pomysły zgłaszaj w [Issues](https://github.com/bbdyno/GestureHub/issues). Pull requesty są mile widziane, podobnie jak tłumaczenia tego README.

## Współtwórcy

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Licencja

[GPL-3.0](LICENSE). Ikony inspektora pochodzą z [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) i [Lucide](https://github.com/lucide-icons/lucide) (ISC). Szczegóły znajdziesz w [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV i Vision Pro są znakami towarowymi Apple Inc. GestureHub nie jest powiązany z Apple.
