<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="Іконка GestureHub">

# GestureHub

### Керуйте симулятором так, ніби він у вас у руці.

Застосунок для macOS, який передає в Xcode Simulator **справжній мультитач** і керує всіма пристроями з **єдиного Simulator Hub**.<br>
Жести 10 пальцями, 3D-сцена шарніра iPhone Duo, миттєве заморожування з 0% CPU, Vision OCR за 0,26 с і мокінг мережі без проксі,<br>
а також віддалена автоматизація через браузер і Linux · Windows за допомогою CLI та MCP v2 в одному місці.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · [العربية](README.ar.md) · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · **Українська** · [Svenska](README.sv.md)

[![Останній реліз](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#встановлення)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![Ліцензія: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 доменних інструментів)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#ші-агенти-та-mcp)
[![Учасники](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#учасники)

**[Сайт](https://froloth.github.io/GestureHub/uk/)** · **[Посібник користувача](https://froloth.github.io/GestureHub/uk/guide/)** · **[Блог](https://froloth.github.io/GestureHub/uk/blog/)** · **[Завантажити](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[Технічні нотатки](ARCHITECTURE.md)** · **[Таблиця можливостей](docs/CAPABILITY_LEDGER.md)** · **[Теми](https://github.com/Froloth/gesturehub-themes)**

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
| Миттєве заморожування 0% CPU (&lt;10 мс) · знімки APFS CoW · кеш встановлення &lt;5 мс | - | - | **✓** |
| Vision OCR за 0,26 с · мокінг мережі `URLSession` без проксі · профайлер CPU | - | - | **✓** |
| 3D-сцена шарніра iPhone Duo · Переміщення 1:1 · Вигляд спереду (`⌥⌘0`) · Скидання (`⌘0`) | частково | - | **✓** |
| Віддалений Web Hub і MCP без ВМ у Linux · Windows · браузері | - | - | **✓** |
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

### 🧪 Тестування, діагностика й турбо-рантайм
Миттєве заморожування з 0% CPU (`freeze`), знімки APFS Copy-on-Write (`saved`), кеш встановлення Mach-O `LC_UUID` `<5 ms` (`app-cache`), натискання за текстом через Vision OCR за 0,26 с (`ocr tap`), перехоплення мережі та імітація збоїв `URLSession` без проксі (`net`), профайлер CPU Speedscope (`profile`), аудити доступності HIG (`ax audit`), JUnit, експорт у XCUITest і monkey-тести із заданим seed.

### 🥽 3D-складаний екран, Vision Pro, фізичні пристрої та Web Hub
3D-сцена шарніра iPhone Duo на 31 кістці (екрани zero-copy за 0,05 мс, 3D-рейкаст зі скінінгом кісток, проєкція кіл мультитачу `⌥`/`⌥⇧`, фізичні титанові 3D-кнопки, переміщення позиції пристрою 1:1, `⌥⌘0` Вигляд спереду та `⌘0` скидання за замовчуванням, подвійний знімок), кнопки iPhone/iPad, коліщатко й сполучення Watch, пульт TV, погляд і щипок на Vision Pro, фізичний CoreDevice HID та зашифрований ранер XCTest, а також вбудований Web Hub (`serve`) і `gesturectl-remote` для Linux, Windows та браузерів.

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

Вперше користуєтеся GestureHub? У [посібнику користувача](https://froloth.github.io/GestureHub/uk/guide/) крок за кроком розібрано пряме керування, сценарії та підключення `gesturectl` і MCP.

> [!NOTE]
> **Вимоги**: macOS 26 або новіша, Mac на Apple Silicon, Xcode із runtime-середовищами симулятора (перевірено на Xcode 27.3).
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
| **Праве перетягування · ⇧-прокручування** *(3D Duo)* | Переміщує позицію 3D-моделі пристрою в масштабі 1:1 (або виберіть режим **Переміщення** на нижній 3D-панелі) |
| **⌥⌘0 · ⌘0** | **⌥⌘0** повертає повернутий/зміщений 3D-вигляд по центру спереду; **⌘0** скидає орієнтацію, 3D-поворот, позицію й масштаб, закріплені пальці та стан заморожування зі збереженням поточного кута згину |

**Vision Pro**: клік - це погляд і щипок, ⌥-перетягування - щипок двома руками, ⌘-перетягування обертає точку огляду по орбіті, ⌘⌥-перетягування зсуває її, а прокручування обертає Digital Crown.

## Командний рядок і CI

До застосунку входить `gesturectl`, який працює на тому самому рушії (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

```bash
gesturectl swipe up --fingers 3                          # свайп угору трьома пальцями
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # зведення п'яти пальців
gesturectl ax describe                                   # дерево доступності (або компактна дельта)
gesturectl ax tap --label "Sign In"                      # тап за міткою / ідентифікатором / роллю AX
gesturectl ax audit                                      # автоматичний аудит доступності HIG (цілі 44pt, мітки)
gesturectl ocr tap "Sign In"                             # розпізнавання тексту Vision OCR за 0,26 с і миттєвий тап
gesturectl freeze && gesturectl thaw                     # миттєве заморожування 0% CPU та пробудження за <10 мс
gesturectl saved save clean-auth                         # миттєвий знімок симулятора через APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # внутрішньопроцесний мокінг збоїв URLSession без проксі
gesturectl profile com.example.App --secs 5 --out p.json # семплювальний профайлер CPU, сумісний зі Speedscope
gesturectl serve --port 8080 --lan --token T             # живий Web Hub + посилання для доступу + віддалений /api/mcp
scripts/gesturectl-remote --url http://mac:8080 --token T list # віддалений міст CLI та MCP для Linux, Windows і WSL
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
| `Sources/GestureHub` | Нативний 3-колонковий застосунок Simulator Hub для macOS 26 (SwiftUI · складана 3D-сцена SceneKit) |
| `Sources/gesturectl` | Утиліта командного рядка та сервер MCP v2 / legacy |
| `scripts/gesturectl-remote` | Віддалений міст CLI та HTTP `/api/mcp` без залежностей для Linux, Windows (`.cmd`) і WSL |
| `Sources/GestureKit` | Рушій жестів, заморожування 0% CPU, Vision OCR, мокінг мережі без проксі, профайлер, знімки APFS, Web Hub, дерево AX, бюджети й handoff, WebInspector, міст для фізичних пристроїв, MCP-сервер |
| `Sources/SimBridge` | Шар на Objective-C для CoreSimulator, SimulatorKit, AccessibilityPlatformTranslation і Vision |
| `Packages/ViewInspector` | 3D-інспектор ієрархії подань Metal без TCC для налагоджувальних збірок у симуляторі |
| `Packages/SensorReplay` | Окремий Swift-пакет за ліцензією MIT для споживання підготовлених часових шкал сенсорів у програмах iOS і watchOS |
| `PhysicalRunner/` | Підписуваний користувачем і зашифрований (AES-256-GCM) ранер XCTest для фізичних iPhone, iPad і Apple Watch |
| `skills/gesturehub/` | Навичка агента й стисла довідкова документація для робочих процесів MCP v2 |
| `GestureLab/` | Тестовий iOS-застосунок, який установлюється в симулятор для перевірки |
| `site/` · `docs/` | Сайт 16 мовами, посібник користувача та інженерний блог (GitHub Pages) |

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
