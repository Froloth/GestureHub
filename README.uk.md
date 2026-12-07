<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Іконка GestureHub">

# GestureHub

### Керуйте симулятором так, ніби він у вас у руці.

Застосунок для macOS, який передає в Xcode Simulator **справжній мультитач**.<br>
Свайпи трьома пальцями, щипки п'ятьма, погляд і щипок на Vision Pro - усе мишею,<br>
а ті самі жести можна автоматизувати через сценарії, CLI та MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · **Українська** · [Svenska](README.sv.md)

[![Останній реліз](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#встановлення)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Ліцензія: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 доменних інструментів)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ші-агенти-та-mcp)
[![Учасники](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#учасники)

**[Сайт](https://froloth.github.io/GestureHub/)** · **[Завантажити](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Технічні нотатки](ARCHITECTURE.md)** · **[Таблиця можливостей](docs/CAPABILITY_LEDGER.md)** · **[Теми](https://github.com/Froloth/gesturehub-themes)**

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
| MCP-сервер для ШІ-агентів (дерево AX, WebInspector, передача керування) | - | - | **✓** |
| Автоматизація фізичних iPhone · iPad · Apple Watch | - | ✓ | **✓** (HID · XCTest) |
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

### 🧭 Дерево AX, WebInspector і сенсори
Читає дерево доступності симулятора компактними дельтами, виконує дії з елементами та малює знімки з нумерованими орієнтирами. Інспектує сторінки `WKWebView` без Safari (з автоматичним маскуванням секретів) і готує багатоканальні часові шкали сенсорів за допомогою MIT-ліцензованого SDK `SensorReplay`.

</td>
<td width="50%" valign="top">

### 🧪 Тестування в тому самому місці
Кроки перевірки екрана порівнюють зображення з еталонними знімками й зберігають зображення відмінностей. Експорт у код XCUITest, звіти JUnit, потоковий вивід логів програми або `--console-pty`, перевірка можливостей, додавання фото у Фото й monkey-тести із заданим seed.

### 🥽 Будь-який пристрій, симулятор і фізичний
Бічна кнопка, кнопка дії та Camera Control на iPhone і iPad, коліщатко Watch, пульт TV, кут шарніра складаного iPhone Duo в реальному часі й поворот, погляд і щипок на Vision Pro, а також керування фізичними iPhone, iPad і Apple Watch через CoreDevice HID та зашифрований ранер XCTest.

### 🤖 MCP v2 для агентів і бюджети
8 мультиплексованих за діями доменних інструментів MCP v2 (схема на 48% менша, структурований JSON і стислі підсумки, знімки JPEG 1x, `--legacy-tools` для попередніх 41 інструмента), автоматичні бюджети RAM і диска хоста для запуску, виявлення зовнішніх інструментів і ввічлива передача керування між агентами.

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

1. **[Завантажте GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. Відкрийте DMG і перетягніть GestureHub у папку «Програми».
3. Запустіть симулятор і відкрийте GestureHub. Пристрій можна запустити й із меню пристроїв на панелі інструментів.

Вперше користуєтеся GestureHub? У [посібнику користувача](https://froloth.github.io/GestureHub/guide/) крок за кроком розібрано пряме керування, сценарії та підключення `gesturectl` і MCP.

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
gesturectl ax describe                                   # дерево доступності (або компактна дельта)
gesturectl ax tap --label "Sign In"                      # тап за міткою / ідентифікатором / роллю AX
gesturectl logs com.example.App --seconds 5              # потоковий вивід логів програми
gesturectl webinspector list                             # цілі WKWebView без Safari (симулятор і USB)
gesturectl budget --json                                 # бюджет запуску симуляторів на хості й власники
gesturectl physical list                                 # підключені фізичні iPhone / iPad / Watch
gesturectl run login.json --junit report.xml             # запустити сценарій як тест, вивід у JUnit
gesturectl run login.json --all-devices                  # по черзі на кожному запущеному пристрої
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

У разі помилки `gesturectl run` завершується з ненулевим кодом, тому його можна одразу вбудувати в GitHub Actions або Jenkins.

## ШІ-агенти та MCP

`gesturectl mcp` запускає економний щодо токенів сервер **MCP v2** із 8 мультиплексованими за діями доменними інструментами (`device`, `gesture`, `input`, `inspect`, `app`, `library`, `webinspector`, `physical`), які зменшують `tools/list` на 48%, повертають `structuredContent` з однорядковими підсумками, підтримують знімки JPEG 1x з необов'язковою нумерацією AX і додають дельти AX одразу до відповідей на дії (`describe: true`). Передайте `--legacy-tools`, щоб зберегти попередні 41 інструмент за іменами. Готова навичка для агентів міститься в [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

**Оренда пристроїв, бюджети та кооперативна передача керування (`handoff`)** не дають кільком агентам і людям конфліктувати на одному симуляторі: бюджети RAM і диска хоста запобігають неконтрольованим запускам (завжди залишаючи один слот для Xcode Previews), зовнішні запуски `xcodebuild` і `simctl` безпечно виявляються, захищені або керовані людиною пристрої ніколи не забираються, а агенти можуть ввічливо запитувати або передавати пристрої через `handoff`.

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
- **Каталог тем**: установлюйте теми просто з відкритого репозиторію [gesturehub-themes](https://github.com/Froloth/gesturehub-themes) або перетягніть файл `.ghtheme` на застосунок.

Створили власну тему? Надішліть її пул-реквестом до репозиторію тем.

<br clear="right">

## Збирання з вихідного коду

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # збирає та відкриває build/GestureHub.app
swift test                       # модульні тести
```

- Релізний DMG (підписаний і нотаризований): `./scripts/package-release.sh`
- Як це влаштовано, шляхи введення для кожного пристрою, обмеження: **[ARCHITECTURE.md](ARCHITECTURE.md)** і **[Таблиця можливостей](docs/CAPABILITY_LEDGER.md)**

| Папка | Призначення |
| --- | --- |
| `Sources/GestureHub` | Застосунок для macOS (SwiftUI) |
| `Sources/gesturectl` | Утиліта командного рядка та сервер MCP v2 / legacy |
| `Sources/GestureKit` | Рушій жестів, дерево AX, бюджети й handoff, WebInspector, підготовка SensorReplay, міст для фізичних пристроїв, MCP-сервер |
| `Sources/SimBridge` | Шар на Objective-C для CoreSimulator, SimulatorKit та AccessibilityPlatformTranslation |
| `Packages/SensorReplay` | Окремий Swift-пакет за ліцензією MIT для споживання підготовлених часових шкал сенсорів у програмах iOS і watchOS |
| `PhysicalRunner/` | Підписуваний користувачем і зашифрований (AES-256-GCM) ранер XCTest для фізичних iPhone, iPad і Apple Watch |
| `skills/gesturehub/` | Навичка агента й стисла довідкова документація для робочих процесів MCP v2 |
| `GestureLab/` | Тестовий iOS-застосунок, який установлюється в симулятор для перевірки |
| `docs/` | Сайт (GitHub Pages) |

## Варто знати

- GestureHub спирається на **приватні фреймворки** Xcode, тому велике оновлення Xcode може його зламати. Потрібне застосунок шукає під час виконання й повідомляє, чого бракує.
- Формат повідомлень для трьох і більше пальців Apple не публікує: його відтворено за спостереженнями й перевірено на runtime iOS 27.0.
- Автоматизація фізичних iPhone, iPad і Apple Watch доступна через `gesturectl physical` та інструмент MCP `physical` (потрібен явний дозвіл UUID на сеанс і розблокований пристрій; заблокований код-паролем пристрій відхиляє введення, але дозволяє робити знімки екрана).

## Про Froloth

**[Froloth](https://github.com/Froloth)** - це open-source організація, яку створили двоє захоплених iOS-розробників. Ми приділяємо велику увагу створенню й поширенню зручніших середовищ і інструментів розробки, а також активно досліджуємо й будуємо платформи на основі агентів та робочі процеси автоматизації.

## Участь у розробці

Повідомляйте про помилки й діліться ідеями в [Issues](https://github.com/Froloth/GestureHub/issues). Пул-реквести вітаються, як і переклади цього README.

## Участники

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## Ліцензія

[GPL-3.0](LICENSE) для GestureHub; [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) має незалежну ліцензію MIT, щоб програми могли вбудовувати його без зобов'язань GPL. Іконки інспектора взято з [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) і [Lucide](https://github.com/lucide-icons/lucide) (ISC). Докладніше в [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

Apple, Xcode, iPhone, iPad, Apple Watch, Apple TV і Vision Pro є товарними знаками Apple Inc. GestureHub не пов'язаний з Apple.
