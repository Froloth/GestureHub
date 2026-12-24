<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Иконка GestureHub">

# GestureHub

### Управляйте симулятором так, будто он у вас в руке.

Приложение для macOS, которое передаёт в Xcode Simulator **настоящий мультитач** и управляет всеми устройствами из **единого Simulator Hub**.<br>
Жесты 10 пальцами, 3D-сцена шарнира iPhone Duo, мгновенная заморозка с 0% CPU, Vision OCR за 0,26 с и мокинг сети без прокси,<br>
а также удалённая автоматизация через браузер и Linux · Windows по CLI и MCP v2 в одном месте.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · **Русский** · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Последний релиз](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#установка)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Лицензия: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 доменных инструментов)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ии-агенты-и-mcp)
[![Участники](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#участники)

**[Сайт](https://froloth.github.io/GestureHub/ru/)** · **[Руководство пользователя](https://froloth.github.io/GestureHub/ru/guide/)** · **[Блог](https://froloth.github.io/GestureHub/ru/blog/)** · **[Скачать](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Технические заметки](ARCHITECTURE.md)** · **[Таблица возможностей](docs/CAPABILITY_LEDGER.md)** · **[Темы](https://github.com/Froloth/gesturehub-themes)**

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
| MCP-сервер для ИИ-агентов (дерево AX, WebInspector, передача управления) | - | - | **✓** |
| Мгновенная заморозка 0% CPU (&lt;10 мс) · снимки APFS CoW · кэш установки &lt;5 мс | - | - | **✓** |
| Vision OCR за 0,26 с · мокинг сети `URLSession` без прокси · профилировщик CPU | - | - | **✓** |
| 3D-сцена шарнира iPhone Duo · Перемещение 1:1 · Вид спереди (`⌥⌘0`) · Сброс (`⌘0`) | частично | - | **✓** |
| Удалённый Web Hub и MCP без ВМ в Linux · Windows · браузере | - | - | **✓** |
| Автоматизация физических iPhone · iPad · Apple Watch | - | ✓ | **✓** (HID · XCTest) |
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

### 🧭 Дерево AX, WebInspector и сенсоры
Читает дерево доступности симулятора компактными дельтами, выполняет действия над элементами и рисует снимки с нумерованными направляющими. Инспектирует страницы `WKWebView` без Safari (с автоматическим скрытием секретов) и подготавливает многоканальные временные шкалы сенсоров через MIT-лицензированный SDK `SensorReplay`.

</td>
<td width="50%" valign="top">

### 🧪 Тестирование, диагностика и турбо-рантайм
Мгновенная заморозка с 0% CPU (`freeze`), снимки APFS Copy-on-Write (`saved`), кэш установки Mach-O `LC_UUID` `<5 ms` (`app-cache`), нажатие по тексту через Vision OCR за 0,26 с (`ocr tap`), перехват сети и имитация сбоев `URLSession` без прокси (`net`), профилировщик CPU Speedscope (`profile`), аудиты доступности HIG (`ax audit`), JUnit, экспорт в XCUITest и monkey-тесты с заданным seed.

### 🥽 3D-складной экран, Vision Pro, реальные устройства и Web Hub
3D-сцена шарнира iPhone Duo на 31 кости (экраны zero-copy за 0,05 мс, 3D-рейкаст со скиннингом костей, проекция кругов мультитача `⌥`/`⌥⇧`, физические титановые 3D-кнопки, перемещение позиции устройства 1:1, `⌥⌘0` Вид спереди и `⌘0` сброс по умолчанию, двойной снимок), кнопки iPhone/iPad, колёсико и сопряжение Watch, пульт TV, взгляд и щипок на Vision Pro, физический CoreDevice HID и зашифрованный раннер XCTest, а также встроенный Web Hub (`serve`) и `gesturectl-remote` для Linux, Windows и браузеров.

### 🤖 MCP v2 для агентов и бюджеты
8 мультиплексируемых по действиям доменных инструментов MCP v2 (схема на 48% компактнее, структурированный JSON и краткие сводки, снимки JPEG 1x, `--legacy-tools` для прежнего 41 инструмента), автоматические бюджеты RAM и диска хоста для запуска, обнаружение внешних инструментов и вежливая передача управления между агентами.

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

1. **[Скачайте GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Откройте DMG и перетащите GestureHub в папку «Программы».
3. Запустите симулятор и откройте GestureHub. Устройство можно запустить и из меню устройств на панели инструментов.

Впервые пользуетесь GestureHub? В [руководстве пользователя](https://froloth.github.io/GestureHub/ru/guide/) по шагам разобраны прямое управление, сценарии и подключение `gesturectl` и MCP.

> [!NOTE]
> **Требования**: macOS 26 или новее, Mac на Apple Silicon, Xcode с runtime-средами симулятора (проверено на Xcode 27.3).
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
| **Правое перетаскивание · ⇧-прокрутка** *(3D Duo)* | Перемещает позицию 3D-модели устройства в масштабе 1:1 (или выберите режим **Перемещение** на нижней 3D-панели) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** возвращает повёрнутый/сдвинутый 3D-вид по центру спереди; **⌘0** сбрасывает ориентацию, 3D-поворот, позицию и масштаб, закреплённые пальцы и состояние заморозки, сохраняя текущий угол сгиба |

**Vision Pro**: клик - это взгляд и щипок, ⌥-перетаскивание - щипок двумя руками, ⌘-перетаскивание вращает точку обзора по орбите, ⌘⌥-перетаскивание сдвигает её, а прокрутка вращает Digital Crown.

## Командная строка и CI

В приложение входит `gesturectl`, который работает на том же движке (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # свайп вверх тремя пальцами
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # сведение пяти пальцев
gesturectl ax describe                                   # дерево доступности (или компактная дельта)
gesturectl ax tap --label "Sign In"                      # тап по метке / идентификатору / роли AX
gesturectl ax audit                                      # автоматический аудит доступности HIG (области 44pt, метки)
gesturectl ocr tap "Sign In"                             # извлечение текста Vision OCR за 0,26 с и мгновенный тап
gesturectl freeze && gesturectl thaw                     # мгновенная заморозка 0% CPU и пробуждение за <10 мс
gesturectl saved save clean-auth                         # мгновенный снимок симулятора через APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # внутрипроцессный мокинг сбоев URLSession без прокси
gesturectl profile com.example.App --secs 5 --out p.json # сэмплирующий профилировщик CPU, совместимый со Speedscope
gesturectl serve --port 8080 --lan --token T             # живой Web Hub + ссылки для доступа + удалённый /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # удалённый мост CLI и MCP для Linux, Windows и WSL
gesturectl logs com.example.App --seconds 5              # потоковый вывод логов приложения
gesturectl webinspector list                             # цели WKWebView без Safari (симулятор и USB)
gesturectl budget --json                                 # бюджет запуска симуляторов на хосте и владельцы
gesturectl physical list                                 # подключённые физические iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # запустить сценарий как тест, вывод в JUnit
gesturectl run login.json --all-devices                  # по очереди на каждом запущенном устройстве
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

При ошибке `gesturectl run` завершается с ненулевым кодом, поэтому его можно сразу встроить в GitHub Actions или Jenkins.

## ИИ-агенты и MCP

`gesturectl mcp` запускает экономичный по токенам сервер **MCP v2** с 8 мультиплексируемыми по действиям доменными инструментами (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`), которые сокращают `tools/list` на 48%, возвращают `structuredContent` с однострочными сводками, поддерживают снимки JPEG 1x с необязательной нумерацией AX и включают дельты AX прямо в ответы на действия (`describe: true`). Передайте `--legacy-tools`, чтобы сохранить прежний 41 инструмент по именам. Готовый навык для агентов находится в [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Аренда устройств, бюджеты и кооперативная передача управления (`handoff`)** не дают нескольким агентам и людям сталкиваться на одном симуляторе: бюджеты RAM и диска хоста предотвращают бесконтрольный запуск (всегда оставляя один слот для Xcode Previews), внешние запуски `xcodebuild` и `simctl` безопасно обнаруживаются, защищённые или используемые человеком устройства никогда не забираются, а агенты могут вежливо запрашивать или уступать устройства через `handoff`.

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
- **Каталог тем**: устанавливайте темы прямо из открытого репозитория [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) или перетащите файл `.ghtheme` на приложение.

Сделали свою тему? Пришлите её пул-реквестом в репозиторий тем.

<br clear="right">

## Сборка из исходников

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # собирает и открывает build/GestureHub.app
swift test                       # модульные тесты
```

- Релизный DMG (подписанный и нотаризованный): `./scripts/package-release.sh`
- Как это устроено, пути ввода для каждого устройства, ограничения: **[ARCHITECTURE.md](ARCHITECTURE.md)** и **[Таблица возможностей](docs/CAPABILITY_LEDGER.md)**

| Папка | Назначение |
| --- | --- |
| `Sources/GestureHub` | Нативное 3-колоночное приложение Simulator Hub для macOS 26 (SwiftUI · складная 3D-сцена SceneKit) |
| `Sources/gesturectl` | Утилита командной строки и сервер MCP v2 / legacy |
| `scripts/gesturectl-remote` | Удалённый мост CLI и HTTP `/api/mcp` без зависимостей для Linux, Windows (`.cmd`) и WSL |
| `Sources/GestureKit` | Движок жестов, заморозка 0% CPU, Vision OCR, мокинг сети без прокси, профилировщик, снимки APFS, Web Hub, дерево AX, бюджеты и handoff, WebInspector, мост для реальных устройств, MCP-сервер |
| `Sources/SimBridge` | Слой на Objective-C для CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation и Vision |
| `Packages/ViewInspector` | 3D-инспектор иерархии представлений Metal без TCC для отладочных сборок в симуляторе |
| `Packages/SensorReplay` | Отдельный Swift-пакет под лицензией MIT для использования подготовленных временных шкал сенсоров в приложениях iOS и watchOS |
| `PhysicalRunner/` | Подписываемый пользователем и зашифрованный (AES-256-GCM) раннер XCTest для физических iPhone, iPad и Apple Watch |
| `skills/gesturehub/` | Навык агента и краткая документация для сценариев работы с MCP v2 |
| `GestureLab/` | Тестовое iOS-приложение, которое устанавливается в симулятор для проверки |
| `site/` · `docs/` | Сайт на 16 языках, руководство пользователя и инженерный блог (GitHub Pages) |

## Полезно знать

- GestureHub опирается на **приватные фреймворки** Xcode, поэтому крупное обновление Xcode может его сломать. Нужное приложение ищет во время выполнения и сообщает, чего не хватает.
- Формат сообщений для трёх и более пальцев Apple не публикует: он восстановлен по наблюдениям и проверен на runtime iOS 27.0.
- Автоматизация физических iPhone, iPad и Apple Watch доступна через `gesturectl physical` и инструмент MCP `physical` (требуется явное разрешение UUID для каждого сеанса и разблокированное устройство; при блокировке код-паролем ввод отклоняется, но снимки экрана остаются доступны).

## О Froloth

**[Froloth](https://github.com/Froloth)** - это open-source организация, созданная двумя увлечёнными iOS-разработчиками. Мы глубоко заинтересованы в создании и распространении лучших сред и инструментов разработки, а также активно изучаем и создаём платформы на базе агентов и рабочие процессы автоматизации.

## Участие в разработке

Сообщайте об ошибках и делитесь идеями в [Issues](https://github.com/Froloth/GestureHub/issues). Пул-реквесты приветствуются, как и переводы этого README.

## Участники

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Лицензия

[GPL-3.0](LICENSE) для GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) распространяется независимо под лицензией MIT, чтобы приложения могли встраивать его без обязательств GPL. Иконки инспектора взяты из [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) и [Lucide](https://github.com/lucide-icons/lucide) (ISC). Подробности в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV и Vision Pro являются товарными знаками Apple Inc. GestureHub не связан с Apple.
