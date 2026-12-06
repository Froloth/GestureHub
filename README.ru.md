<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Иконка GestureHub">

# GestureHub

### Управляйте симулятором так, будто он у вас в руке.

Приложение для macOS, которое передаёт в Xcode Simulator **настоящий мультитач**.<br>
Свайпы тремя пальцами, щипки пятью, взгляд и щипок на Vision Pro - всё мышью,<br>
а те же жесты можно автоматизировать через сценарии, CLI и MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · **Русский** · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Последний релиз](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#установка)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Лицензия: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 инструмент MCP](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#ии-агенты-и-mcp)
[![Участники](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#участники)

**[Сайт](https://bbdyno.github.io/GestureHub/)** · **[Скачать](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Технические заметки](ARCHITECTURE.md)** · **[Темы](https://github.com/bbdyno/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Главное окно GestureHub: экран iPhone в центре, панель инструментов слева и инспектор справа, в котором настраивается жест щипка">
</picture>

</div>

<br>

## Зачем нужен GestureHub

Окно устройства в Xcode и Simulator ограничены **двумя** пальцами. Координатные жесты XCUITest тоже не идут дальше щипка и поворота двумя пальцами.
GestureHub обобщает тот же путь ввода, которым пользуется Xcode, снимает ограничение на число пальцев и превращает ручные действия в то, что можно повторять, записывать и проверять.

|  | Simulator · окно устройства | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Тап, свайп, щипок тремя и более пальцами | - | - | **✓** (до 10) |
| Системные жесты от края экрана | ✓ | - | **✓** |
| Прямое управление несколькими пальцами мышью | до 2 | - | **✓** |
| Запись, воспроизведение, сценарии | - | в коде | **✓** |
| Визуальные регрессионные тесты (эталонные снимки) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| MCP-сервер для ИИ-агентов | - | - | **✓** |
| Взгляд, щипок и щипок двумя руками на Vision Pro | ✓ | частично | **✓** |

## Возможности

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Много пальцев, одна мышь
⇧-клик закрепляет пальцы на месте, а перетаскивание двигает их все вместе. ⌥ включает щипок и поворот, ⌘ двигает один палец отдельно. Щипок и поворот на трекпаде передаются как есть, двумя пальцами.

### 🎯 Девять точных жестов
Тап, долгое нажатие, перетаскивание, свайп, щипок, поворот, щипок с поворотом, жест от края, drag and drop. Радиус, угол, длительность и сглаживание задаются числами, а траекторию можно посмотреть заранее.

### ⏺️ Запись и воспроизведение
Записывайте ручные действия как сценарий, а затем собирайте в один поток жесты, кнопки, ввод текста, проверки экрана, зафиксированную строку состояния и геопозицию.

</td>
<td width="50%" valign="top">

### 🧪 Тестирование там же
Шаги проверки экрана сравнивают картинку с эталонными снимками и сохраняют изображение различий. Экспорт в код XCUITest, отчёты JUnit и monkey-тесты с заданным seed.

### 🥽 Любое устройство, любая кнопка
Боковая кнопка, кнопка действия и Camera Control на iPhone и iPad, колёсико Watch, пульт TV, шарнир складного iPhone, а также взгляд, щипок и точка обзора на Vision Pro.

### 🎨 Знакомые цвета
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Тема - это один JSON-файл, так что можно сделать свою и поделиться ею.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Вкладка сценариев в теме Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Вкладка устройства в теме Catppuccin Latte">
</div>

## Установка

1. **[Скачайте GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Откройте DMG и перетащите GestureHub в папку «Программы».
3. Запустите симулятор и откройте GestureHub. Устройство можно запустить и из меню устройств на панели инструментов.

Впервые пользуетесь GestureHub? В [руководстве пользователя](https://bbdyno.github.io/GestureHub/guide/) по шагам разобраны прямое управление, сценарии и подключение `gesturectl` и MCP.

> [!NOTE]
> **Требования**: macOS 26 или новее, Mac на Apple Silicon, Xcode с runtime-средами симулятора (проверено на Xcode 27.2).
> Приложение подписано Developer ID и нотаризовано Apple. Оно напрямую использует фреймворки симулятора из Xcode, поэтому распространяется здесь, а не через App Store.
> Приложение доступно на 16 языках и следует языку вашего Mac. Язык можно выбрать и в Настройки > Основные.

## Прямое управление

Работайте мышью или трекпадом на экране в центре окна, и движения попадут в симулятор как мультитач. Подсказка вверху показывает, что сделают зажатые клавиши-модификаторы, а у каждого коснувшегося пальца видны его номер и след.

| Ввод | Результат |
| --- | --- |
| **Перетаскивание** | Касание стольким числом пальцев рядом, сколько выбрано на панели инструментов слева (⌘1-⌘5) |
| **⇧-клик** | Закрепляет палец в этой точке (до 10). ⇧-клик по закреплённому пальцу убирает его, ⇧-перетаскивание двигает |
| Перетаскивание *(с закреплёнными пальцами)* | Все закреплённые пальцы двигаются вместе. Простой клик - тап N пальцами |
| **⌥-перетаскивание** | Щипок и поворот (вокруг центра закреплённых пальцев, если они есть) |
| **⌘-перетаскивание** *(с закреплёнными пальцами)* | Закреплённые пальцы остаются прижатыми, двигается только палец под курсором |
| **⌥⇧-перетаскивание** | Двигает несколько пальцев параллельно |
| Перетаскивание от края | Системные жесты, например индикатор «Домой» и Центр уведомлений (зажмите ⌃, чтобы отключить) |
| Трекпад | Щипок и поворот как жест двумя пальцами, прокрутка как перетаскивание одним пальцем |
| Правый клик | Закрепить палец, тап или долгое нажатие, задать начальную точку жеста, скопировать координаты |
| Клавиатура | Кликните по экрану и печатайте, чтобы отправлять клавиши на устройство (включая корейский ввод) |
| Esc | Снимает все закреплённые пальцы |

**Vision Pro**: клик - это взгляд и щипок, ⌥-перетаскивание - щипок двумя руками, ⌘-перетаскивание вращает точку обзора по орбите, ⌘⌥-перетаскивание сдвигает её, а прокрутка вращает Digital Crown.

## Командная строка и CI

В приложение входит `gesturectl`, который работает на том же движке (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # свайп вверх тремя пальцами
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # сведение пяти пальцев
gesturectl run login.json --junit report.xml             # запустить сценарий как тест, вывод в JUnit
gesturectl run login.json --all-devices                  # по очереди на каждом запущенном устройстве
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

При ошибке `gesturectl run` завершается с ненулевым кодом, поэтому его можно сразу встроить в GitHub Actions или Jenkins.

## ИИ-агенты и MCP

`gesturectl mcp` - это MCP-сервер с 41 инструментом. Агент арендует устройство (`acquire_device`), а затем тапает, свайпает, делает щипки, вводит текст, снимает скриншоты и запускает сценарии.
**Аренда устройств** не даёт нескольким агентам и людям одновременно трогать один и тот же симулятор, а агенты никогда не забирают устройство, которым пользуется человек или которое помечено как защищённое.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Темы

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Настройки темы">

Выберите тему в Настройках (⌘,) > **Темы** или быстро переключайтесь через Вид > Тема.

- Базовые: Системная, Светлая, Тёмная
- 12 палитр из инструментов разработчика: Catppuccin Latte и Mocha, Dracula, GitHub Dark и Light, Gruvbox Dark и Light, Nord, One Dark, Solarized Dark и Light, Tokyo Night
- **Прозрачность**: сквозь холст за устройством виден рабочий стол. Отключается, если включено «Уменьшить прозрачность».
- **Каталог тем**: устанавливайте темы прямо из открытого репозитория [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes) или перетащите файл `.ghtheme` на приложение.

Сделали свою тему? Пришлите её пул-реквестом в репозиторий тем.

<br clear="right">

## Сборка из исходников

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # собирает и открывает build/GestureHub.app
swift test                       # модульные тесты
```

- Релизный DMG (подписанный и нотаризованный): `./scripts/package-release.sh`
- Как это устроено, пути ввода для каждого устройства, ограничения: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Папка | Назначение |
| --- | --- |
| `Sources/GestureHub` | Приложение для macOS (SwiftUI) |
| `Sources/gesturectl` | Утилита командной строки и MCP-сервер |
| `Sources/GestureKit` | Планирование и воспроизведение жестов, сценарии, сравнение изображений, JUnit, экспорт в XCUITest |
| `Sources/SimBridge` | Слой на Objective-C, который загружает CoreSimulator и SimulatorKit во время выполнения |
| `GestureLab/` | Тестовое iOS-приложение, которое устанавливается в симулятор для проверки |
| `docs/` | Сайт (GitHub Pages) |

## Полезно знать

- GestureHub опирается на **приватные фреймворки** Xcode, поэтому крупное обновление Xcode может его сломать. Нужное приложение ищет во время выполнения и сообщает, чего не хватает.
- Формат сообщений для трёх и более пальцев Apple не публикует: он восстановлен по наблюдениям и проверен на runtime iOS 27.0.
- Физические устройства (iPhone по USB или по сети) не поддерживаются.

## Участие в разработке

Сообщайте об ошибках и делитесь идеями в [Issues](https://github.com/bbdyno/GestureHub/issues). Пул-реквесты приветствуются, как и переводы этого README.

## Участники

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Лицензия

[GPL-3.0](LICENSE). Иконки инспектора взяты из [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) и [Lucide](https://github.com/lucide-icons/lucide) (ISC). Подробности в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV и Vision Pro являются товарными знаками Apple Inc. GestureHub не связан с Apple.
