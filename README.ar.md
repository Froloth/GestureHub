<div dir="rtl">

<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="أيقونة GestureHub">

# GestureHub

### المس المحاكي كأنه بين يديك.

تطبيق لنظام macOS يرسل **لمسًا متعددًا حقيقيًا** إلى Xcode Simulator.<br>
سحب بثلاثة أصابع، وقرص بخمسة أصابع، ونظرة Vision Pro وقرصته، كل ذلك من الفأرة،<br>
والإيماءات نفسها يمكن أتمتتها عبر السيناريوهات وسطر الأوامر و MCP.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · **العربية** · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/bbdyno/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/bbdyno/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#التثبيت)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![41 MCP tools](https://img.shields.io/badge/MCP-41%20tools-3ee0d0?style=flat-square)](#وكلاء-الذكاء-الاصطناعي-و-mcp)
[![Contributors](https://img.shields.io/github/contributors/bbdyno/GestureHub?style=flat-square&color=ff8a5c)](#المساهمون)

**[الموقع](https://bbdyno.github.io/GestureHub/)** · **[التنزيل](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)** · **[ملاحظات تقنية](ARCHITECTURE.md)** · **[السمات](https://github.com/bbdyno/gesturehub-themes)**

<br>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/assets/screens/hero-light.jpg">
  <img src="docs/assets/screens/hero-dark.jpg" width="900" alt="النافذة الرئيسية لـ GestureHub: شاشة iPhone في المنتصف، وشريط الأدوات على اليسار، والمفتش على اليمين يضبط إيماءة قرص">
</picture>

</div>

<br>

## لماذا GestureHub

تتوقف نافذة الأجهزة في Xcode والمحاكي عند **إصبعين** فقط. وإيماءات الإحداثيات في XCUITest تتوقف كذلك عند القرص والتدوير بإصبعين.
يعمّم GestureHub مسار الإدخال نفسه الذي يستخدمه Xcode، ويزيل حد عدد الأصابع، ويحوّل ما تفعله بيدك إلى شيء يمكنك تكراره وتسجيله والتحقق منه.

|  | Simulator · نافذة الأجهزة | XCUITest | **GestureHub** |
| --- | :---: | :---: | :---: |
| النقر والسحب والقرص بثلاثة أصابع أو أكثر | - | - | **✓** (حتى 10) |
| إيماءات حواف النظام | ✓ | - | **✓** |
| التحكم المباشر بعدة أصابع عبر الفأرة | حتى 2 | - | **✓** |
| التسجيل والإعادة والسيناريوهات | - | بالكود | **✓** |
| اختبارات الانحدار المرئي (صور مرجعية) | - | - | **✓** |
| CLI · CI (JUnit) | - | ✓ | **✓** |
| خادم MCP لوكلاء الذكاء الاصطناعي | - | - | **✓** |
| نظرة Vision Pro والقرص والقرص باليدين | ✓ | جزئيًا | **✓** |

## الميزات

<table>
<tr>
<td width="50%" valign="top">

### 🖐️ أصابع كثيرة بفأرة واحدة
انقر مع ⇧ لتثبيت الأصابع في مكانها، ثم اسحب لتحريكها كلها معًا. يتيح ⌥ القرص والتدوير، ويحرّك ⌘ إصبعًا واحدًا بمفرده. ويتحول القرص والتدوير على لوحة التعقب إلى إصبعين كما هما.

### 🎯 تسع إيماءات دقيقة
النقر، والضغط المطوّل، والسحب، والتمرير السريع، والقرص، والتدوير، والقرص + التدوير، والحافة، والسحب والإفلات. اضبط نصف القطر والزاوية والمدة ومنحنى التسارع بالأرقام، وعاين المسار مسبقًا.

### ⏺️ التسجيل والإعادة
سجّل ما تفعله بيدك كسيناريو، ثم اجمع الإيماءات والأزرار وإدخال النص وفحوص الشاشة وتجميد شريط الحالة والموقع في تدفق واحد.

</td>
<td width="50%" valign="top">

### 🧪 الاختبار في المكان نفسه
تقارن خطوات فحص الشاشة النتيجة بصور مرجعية وتحتفظ بصورة للفروق. يمكنك التصدير إلى كود XCUITest، وكتابة تقارير JUnit، وتشغيل اختبارات monkey ببذرة محددة.

### 🥽 كل جهاز وكل زر
الزر الجانبي وزر الإجراء وزر التحكم بالكاميرا على iPhone و iPad، وتاج الساعة، وجهاز تحكم التلفاز، ومفصل iPhone القابل للطي، ونظرة Vision Pro وقرصته وزاوية الرؤية.

### 🎨 ألوان تعرفها مسبقًا
Dracula و Nord و Tokyo Night و Catppuccin و Gruvbox و Solarized و One Dark و GitHub. السمة مجرد ملف JSON واحد، لذا يمكنك صنع سمتك الخاصة ومشاركتها.

</td>
</tr>
</table>

<div align="center">
<img src="docs/assets/screens/scenario.jpg" width="49%" alt="تبويب السيناريو بسمة Dracula">
<img src="docs/assets/screens/device.jpg" width="49%" alt="تبويب الجهاز بسمة Catppuccin Latte">
</div>

## التثبيت

1. **[نزّل GestureHub.dmg](https://github.com/bbdyno/GestureHub/releases/latest/download/GestureHub.dmg)**
2. افتح ملف DMG واسحب GestureHub إلى مجلد التطبيقات.
3. شغّل محاكيًا ثم افتح GestureHub. يمكنك أيضًا تشغيل جهاز من قائمة الأجهزة في شريط الأدوات.

جديد على GestureHub؟ يشرح [دليل المستخدم](https://bbdyno.github.io/GestureHub/guide/) خطوة بخطوة التحكم المباشر والسيناريوهات وربط `gesturectl` و MCP.

> [!NOTE]
> **المتطلبات**: macOS 26 أو أحدث، وجهاز Mac بمعالج Apple Silicon، و Xcode مع بيئات تشغيل المحاكي (تم الاختبار على Xcode 27.2).
> التطبيق موقّع بشهادة Developer ID وموثّق من Apple. ولأنه يستخدم أطر المحاكي في Xcode مباشرة، فهو يُوزَّع هنا بدلًا من App Store.
> التطبيق متوفر بـ 16 لغة ويتبع لغة جهاز Mac. يمكنك أيضًا اختيار اللغة من الإعدادات > عام.

## التحكم المباشر

استخدم الفأرة أو لوحة التعقب على الشاشة في المنتصف، فتصل الحركة إلى المحاكي كلمس متعدد. يخبرك شريط التلميحات في الأعلى بما ستفعله مفاتيح التعديل التي تضغط عليها، ويظهر لكل إصبع يلمس الشاشة رقمه ومساره.

| الإدخال | النتيجة |
| --- | --- |
| **السحب** | يلمس بعدد الأصابع المحدد في شريط الأدوات على اليسار (⌘1-⌘5) متجاورة |
| **النقر مع ⇧** | يثبّت إصبعًا في ذلك الموضع (حتى 10). انقر مع ⇧ على إصبع مثبّت لإزالته، واسحب مع ⇧ لتحريكه |
| السحب *(مع وجود أصابع مثبّتة)* | تتحرك كل الأصابع المثبّتة معًا. والنقر العادي يصبح نقرًا بعدد N من الأصابع |
| **السحب مع ⌥** | القرص والتدوير (حول مركز الأصابع المثبّتة إن وُجدت) |
| **السحب مع ⌘** *(مع وجود أصابع مثبّتة)* | تبقى الأصابع المثبّتة ملامسة للشاشة بينما يتحرك إصبع المؤشر وحده |
| **السحب مع ⌥⇧** | يحرّك عدة أصابع بشكل متوازٍ |
| السحب من الحافة | إيماءات النظام مثل مؤشر الشاشة الرئيسية ومركز الإشعارات (اضغط ⌃ لتعطيلها) |
| لوحة التعقب | القرص والتدوير كإصبعين، والتمرير كسحب بإصبع واحد |
| النقر بالزر الأيمن | تثبيت إصبع، أو نقر أو ضغط مطوّل، أو تحديد نقطة بداية الإيماءة، أو نسخ الإحداثيات |
| لوحة المفاتيح | انقر على الشاشة ثم اكتب لإرسال المفاتيح إلى الجهاز (يشمل ذلك الإدخال بالكورية) |
| Esc | يزيل كل الأصابع المثبّتة |

**Vision Pro**: النقر ينظر ويقرص، والسحب مع ⌥ قرص باليدين، والسحب مع ⌘ يدور حول زاوية الرؤية، والسحب مع ⌘⌥ ينقل زاوية الرؤية، والتمرير يدير Digital Crown.

## سطر الأوامر و CI

يتضمن التطبيق الأداة `gesturectl` التي تستخدم المحرك نفسه (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

<div dir="ltr">

```bash
gesturectl swipe up --fingers 3                          # سحب لأعلى بثلاثة أصابع
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # قرص للداخل بخمسة أصابع
gesturectl run login.json --junit report.xml             # تشغيل سيناريو كاختبار مع مخرجات JUnit
gesturectl run login.json --all-devices                  # على كل جهاز قيد التشغيل بالتتابع
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

</div>

يخرج `gesturectl run` برمز غير صفري عند الفشل، لذا يندمج مباشرة في GitHub Actions أو Jenkins.

## وكلاء الذكاء الاصطناعي و MCP

`gesturectl mcp` خادم MCP يضم 41 أداة. يستأجر الوكيل جهازًا (`acquire_device`) ثم ينقر ويسحب ويقرص ويكتب ويلتقط لقطات الشاشة ويشغّل السيناريوهات.
تمنع **عقود استئجار الأجهزة** عدة وكلاء وأشخاص من لمس المحاكي نفسه في الوقت ذاته، ولا يستولي الوكلاء أبدًا على جهاز يستخدمه شخص ما أو جهاز معلَّم بأنه محمي.

<div dir="ltr">

```bash
claude mcp add gesturehub -- \
  /Applications/GestureHub.app/Contents/MacOS/gesturectl --owner my-agent mcp
```

</div>

## السمات

<img align="right" src="docs/assets/screens/themes.jpg" width="340" alt="إعدادات السمات">

اختر سمة من الإعدادات (⌘,) > **السمات**، أو بدّل بسرعة من عرض > السمة.

- الأساسية: النظام، فاتح، داكن
- 12 لوحة ألوان من أدوات المطورين: Catppuccin Latte و Mocha، و Dracula، و GitHub Dark و Light، و Gruvbox Dark و Light، و Nord، و One Dark، و Solarized Dark و Light، و Tokyo Night
- **الشفافية**: يظهر سطح المكتب من خلال اللوحة خلف الجهاز. تتعطل عند تفعيل خيار "تقليل الشفافية".
- **تصفح السمات**: ثبّت السمات مباشرة من المستودع العام [gesturehub-themes](https://github.com/bbdyno/gesturehub-themes)، أو أفلت ملف `.ghtheme` على التطبيق.

صنعت سمة خاصة بك؟ أرسلها كطلب سحب (pull request) إلى مستودع السمات.

<br clear="right">

## البناء من المصدر

<div dir="ltr">

```bash
git clone https://github.com/bbdyno/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # يبني build/GestureHub.app ويفتحه
swift test                       # اختبارات الوحدات
```

</div>

- ملف DMG للإصدار (موقّع وموثّق): `./scripts/package-release.sh`
- طريقة العمل، ومسارات الإدخال لكل جهاز، والقيود: **[ARCHITECTURE.md](ARCHITECTURE.md)**

| المجلد | وظيفته |
| --- | --- |
| `Sources/GestureHub` | تطبيق macOS (SwiftUI) |
| `Sources/gesturectl` | أداة سطر الأوامر وخادم MCP |
| `Sources/GestureKit` | تخطيط الإيماءات وتشغيلها، والسيناريوهات، ومقارنة الصور، و JUnit، والتصدير إلى XCUITest |
| `Sources/SimBridge` | طبقة Objective-C تحمّل CoreSimulator و SimulatorKit وقت التشغيل |
| `GestureLab/` | تطبيق اختبار iOS يُثبَّت في المحاكي للتحقق |
| `docs/` | الموقع (GitHub Pages) |

## معلومات مفيدة

- يعتمد GestureHub على **أطر خاصة** في Xcode، لذا قد يتعطل مع تغيير كبير في Xcode. يبحث التطبيق عمّا يحتاجه وقت التشغيل ويخبرك بما هو غير متاح.
- صيغة الرسائل لثلاثة أصابع أو أكثر لم تنشرها Apple؛ وقد بُنيت بالملاحظة وتم التحقق منها على بيئة تشغيل iOS 27.0.
- الأجهزة الفعلية (iPhone عبر USB أو لاسلكيًا) غير مدعومة.

## المساهمة

أبلغ عن الأخطاء وشارك أفكارك في [Issues](https://github.com/bbdyno/GestureHub/issues). طلبات السحب مرحب بها، وكذلك ترجمات ملف README هذا.

## المساهمون

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (120)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## الترخيص

[GPL-3.0](LICENSE). تستخدم أيقونات المفتش [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) و [Lucide](https://github.com/lucide-icons/lucide) (ISC). راجع [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) للتفاصيل.

Apple و Xcode و iPhone و iPad و Apple Watch و Apple TV و Vision Pro علامات تجارية لشركة Apple Inc. ولا يرتبط GestureHub بشركة Apple.

</div>
