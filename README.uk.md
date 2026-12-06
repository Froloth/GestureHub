<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Іконка GestureHub">

# GestureHub

### Керуйте симулятором так, ніби він у вас у руці.

Застосунок для macOS, який передає в Xcode Simulator **справжній мультитач**.<br>
Свайпи трьома пальцями, щипки п'ятьма, погляд і щипок на Vision Pro - усе мишею,<br>
а ті самі жести можна автоматизувати через сценарії, CLI та MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · **Українська** · [Svenska](README.sv.md)

[![Останній реліз](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#встановлення)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Ліцензія: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 інструмент MCP](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#ші-агенти-та-mcp)
[![Учасники](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#учасники)

**[Сайт](https://bbdyno.github.io/GestureHub/)** · **[Завантажити](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Технічні нотатки](ARCHITECTURE.md)** · **[Теми](https://github.com/bbdyno/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="Головне вікно GestureHub: екран iPhone посередині, панель інструментів ліворуч та інспектор праворуч, де налаштовується жест щипка">
</picture>

</div>

<br>

## Навіщо GestureHub

Вікно пристрою в Xcode і Simulator обмежені **двома** пальцями. Координатні жести XCUITest теж не виходять за межі щипка й повороту двома пальцями.
GestureHub узагальнює той самий шлях введення, яким користується Xcode, знімає обмеження на кількість пальців і перетворює ручні дії на те, що можна повторювати, записувати й перевіряти.

|  | Simulator · вікно пристрою | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| Тап, свайп, щипок трьома й більше пальцями | - | - | **✓** (до 10) |
| Системні жести від краю екрана | ✓ | - | **✓** |
| Пряме керування кількома пальцями мишею | до 2 | - | **✓** |
| Запис, відтворення, сценарії | - | у коді | **✓** |
| Візуальні регресійні тести (еталонні знімки) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| MCP-сервер для ШІ-агентів | - | - | **✓** |
| Погляд, щипок і щипок двома руками на Vision Pro | ✓ | частково | **✓** |

## Можливості

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ Багато пальців, одна миша
⇧-клік закріплює пальці на місці, а перетягування рухає їх усі разом. ⌥ вмикає щипок і поворот, ⌘ рухає один палець окремо. Щипок і поворот на трекпаді передаються як є, двома пальцями.

### 🎯 Дев'ять точних жестів
Тап, довге натискання, перетягування, свайп, щипок, поворот, щипок із поворотом, жест від краю, drag and drop. Радіус, кут, тривалість і згладжування задаються числами, а траєкторію можна переглянути заздалегідь.

### ⏺️ Запис і відтворення
Записуйте ручні дії як сценарій, а потім збирайте в один потік жести, кнопки, введення тексту, перевірки екрана, зафіксований рядок стану та геопозицію.

</td>
<td width="50%" valign="top">

### 🧪 Тестування в тому самому місці
Кроки перевірки екрана порівнюють зображення з еталонними знімками й зберігають зображення відмінностей. Експорт у код XCUITest, звіти JUnit і monkey-тести із заданим seed.

### 🥽 Будь-який пристрій, будь-яка кнопка
Бічна кнопка, кнопка дії та Camera Control на iPhone і iPad, коліщатко Watch, пульт TV, шарнір складаного iPhone, а також погляд, щипок і точка огляду на Vision Pro.

### 🎨 Знайомі кольори
Dracula, Nord, Tokyo Night, Catppuccin, Gruvbox, Solarized, One Dark, GitHub. Тема - це один JSON-файл, тож можна створити власну й поділитися нею.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="Вкладка сценаріїв у темі Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="Вкладка пристрою в темі Catppuccin Latte">
</div>

## Встановлення

1. **[Завантажте GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Відкрийте DMG і перетягніть GestureHub у папку «Програми».
3. Запустіть симулятор і відкрийте GestureHub. Пристрій можна запустити й із меню пристроїв на панелі інструментів.

Вперше користуєтеся GestureHub? У [посібнику користувача](https://bbdyno.github.io/GestureHub/guide/) крок за кроком розібрано пряме керування, сценарії та підключення `gesturectl` і MCP.

> [!NOTE]
> **Вимоги**: macOS 26 або новіша, Mac на Apple Silicon, Xcode із runtime-середовищами симулятора (перевірено на Xcode 27.2).
> Застосунок підписано Developer ID і нотаризовано Apple. Він напряму використовує фреймворки симулятора з Xcode, тому поширюється тут, а не через App Store.
> Застосунок доступний 16 мовами й використовує мову вашого Mac. Мову також можна вибрати в Параметри > Загальні.

## Пряме керування

Працюйте мишею або трекпадом на екрані посередині вікна, і рухи потраплять у симулятор як мультитач. Підказка вгорі показує, що зроблять затиснуті клавіші-модифікатори, а біля кожного пальця, що торкається, видно його номер і слід.

| Введення | Результат |
| --- | --- |
| **Перетягування** | Дотик стількома пальцями поруч, скільки вибрано на панелі інструментів ліворуч (⌘1-⌘5) |
| **⇧-клік** | Закріплює палець у цій точці (до 10). ⇧-клік по закріпленому пальцю прибирає його, ⇧-перетягування переміщує |
| Перетягування *(із закріпленими пальцями)* | Усі закріплені пальці рухаються разом. Звичайний клік - тап N пальцями |
| **⌥-перетягування** | Щипок і поворот (навколо центру закріплених пальців, якщо вони є) |
| **⌘-перетягування** *(із закріпленими пальцями)* | Закріплені пальці залишаються притиснутими, рухається лише палець під курсором |
| **⌥⇧-перетягування** | Рухає кілька пальців паралельно |
| Перетягування від краю | Системні жести, наприклад індикатор «Додому» та Центр сповіщень (затисніть ⌃, щоб вимкнути) |
| Трекпад | Щипок і поворот як жест двома пальцями, прокручування як перетягування одним пальцем |
| Правий клік | Закріпити палець, тап або довге натискання, задати початкову точку жесту, скопіювати координати |
| Клавіатура | Клацніть по екрану й друкуйте, щоб надсилати клавіші на пристрій (зокрема корейське введення) |
| Esc | Знімає всі закріплені пальці |

**Vision Pro**: клік - це погляд і щипок, ⌥-перетягування - щипок двома руками, ⌘-перетягування обертає точку огляду по орбіті, ⌘⌥-перетягування зсуває її, а прокручування обертає Digital Crown.

## Командний рядок і CI

До застосунку входить `gesturectl`, який працює на тому самому рушії (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # свайп угору трьома пальцями
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # зведення п'яти пальців
gesturectl run login.json --junit report.xml             # запустити сценарій як тест, вивід у JUnit
gesturectl run login.json --all-devices                  # по черзі на кожному запущеному пристрої
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

У разі помилки `gesturectl run` завершується з ненульовим кодом, тому його можна одразу вбудувати в GitHub Actions або Jenkins.

## ШІ-агенти та MCP

`gesturectl mcp` - це MCP-сервер із 41 інструментом. Агент орендує пристрій (`acquire_device`), а потім тапає, свайпає, робить щипки, вводить текст, знімає скриншоти й запускає сценарії.
**Оренда пристроїв** не дає кільком агентам і людям одночасно чіпати той самий симулятор, а агенти ніколи не забирають пристрій, яким користується людина або який позначено як захищений.

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

## Теми

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="Налаштування теми">

Виберіть тему в Параметрах (⌘,) > **Теми** або швидко перемикайтеся через Вигляд > Тема.

- Базові: Системна, Світла, Темна
- 12 палітр з інструментів розробника: Catppuccin Latte і Mocha, Dracula, GitHub Dark і Light, Gruvbox Dark і Light, Nord, One Dark, Solarized Dark і Light, Tokyo Night
- **Прозорість**: крізь полотно за пристроєм видно робочий стіл. Вимикається, якщо ввімкнено «Зменшити прозорість».
- **Каталог тем**: установлюйте теми просто з відкритого репозиторію [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes) або перетягніть файл `.ghtheme` на застосунок.

Створили власну тему? Надішліть її пул-реквестом до репозиторію тем.

<br clear="right">

## Збирання з вихідного коду

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # збирає та відкриває build/GestureHub.app
swift test                       # модульні тести
```

- Релізний DMG (підписаний і нотаризований): `./scripts/package-release.sh`
- Як це влаштовано, шляхи введення для кожного пристрою, обмеження: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| Папка | Призначення |
| --- | --- |
| `Sources/GestureHub` | Застосунок для macOS (SwiftUI) |
| `Sources/gesturectl` | Утиліта командного рядка та MCP-сервер |
| `Sources/GestureKit` | Планування й відтворення жестів, сценарії, порівняння зображень, JUnit, експорт у XCUITest |
| `Sources/SimBridge` | Шар на Objective-C, який завантажує CoreSimulator і SimulatorKit під час виконання |
| `GestureLab/` | Тестовий iOS-застосунок, який установлюється в симулятор для перевірки |
| `docs/` | Сайт (GitHub Pages) |

## Варто знати

- GestureHub спирається на **приватні фреймворки** Xcode, тому велике оновлення Xcode може його зламати. Потрібне застосунок шукає під час виконання й повідомляє, чого бракує.
- Формат повідомлень для трьох і більше пальців Apple не публікує: його відтворено за спостереженнями й перевірено на runtime iOS 27.0.
- Фізичні пристрої (iPhone через USB або бездротово) не підтримуються.

## Участь у розробці

Повідомляйте про помилки й діліться ідеями в [Issues](https://github.com/bbdyno/GestureHub/issues). Пул-реквести вітаються, як і переклади цього README.

## Учасники

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Ліцензія

[GPL-3.0](LICENSE). Іконки інспектора взято з [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) і [Lucide](https://github.com/lucide-icons/lucide) (ISC). Докладніше в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV і Vision Pro є товарними знаками Apple Inc. GestureHub не пов'язаний з Apple.
