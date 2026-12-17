<div dir="rtl">

<div align="center">

<img src="docs/assets/icon-256.png" width="128" height="128" alt="أيقونة GestureHub">

# GestureHub

### المس المحاكي كأنه بين يديك.

تطبيق لنظام macOS يرسل **لمسًا متعددًا حقيقيًا** إلى Xcode Simulator ويدير أجهزتك من **مركز محاكيات موحّد**.<br>
إيماءات بـ 10 أصابع، ومسرح مفصّل iPhone Duo ثلاثي الأبعاد، وتجميد فوري باستهلاك 0% من المعالج، وتعرّف ضوئي Vision OCR خلال 0.26 ثانية، ومحاكاة شبكة دون وكيل،<br>
بالإضافة إلى أتمتة CLI و MCP v2 عن بُعد عبر المتصفح و Linux · Windows في مكان واحد.

[English](README.md) · [한국어](README.ko.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md) · [繁體中文](README.zh-TW.md) · **العربية** · [Deutsch](README.de.md) · [Français](README.fr.md) · [Español](README.es.md) · [Italiano](README.it.md) · [Português](README.pt.md) · [Nederlands](README.nl.md) · [Polski](README.pl.md) · [Русский](README.ru.md) · [Українська](README.uk.md) · [Svenska](README.sv.md)

[![Latest release](https://img.shields.io/github/v/release/Froloth/GestureHub?style=flat-square&label=release&color=8b5cff)](https://github.com/Froloth/GestureHub/releases/latest)
[![macOS 26+](https://img.shields.io/badge/macOS-26%2B-6e6e73?style=flat-square&logo=apple)](#التثبيت)
[![Swift](https://img.shields.io/badge/Swift-6.2-F05138?style=flat-square&logo=swift&logoColor=white)](Package.swift)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-4f8cff?style=flat-square)](LICENSE)
[![MCP v2 (8 domain tools)](https://img.shields.io/badge/MCP%20v2-8%20domain%20tools-3ee0d0?style=flat-square)](#وكلاء-الذكاء-الاصطناعي-و-mcp)
[![Contributors](https://img.shields.io/github/contributors/Froloth/GestureHub?style=flat-square&color=ff8a5c)](#المساهمون)

**[الموقع](https://froloth.github.io/GestureHub/ar/)** · **[دليل المستخدم](https://froloth.github.io/GestureHub/ar/guide/)** · **[المدونة](https://froloth.github.io/GestureHub/ar/blog/)** · **[التنزيل](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)** · **[ملاحظات تقنية](ARCHITECTURE.md)** · **[سجل القدرات](docs/CAPABILITY_LEDGER.md)** · **[السمات](https://github.com/Froloth/gesturehub-themes)**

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
| خادم MCP لوكلاء الذكاء الاصطناعي (شجرة AX، WebInspector، التسليم) | - | - | **✓** |
| تجميد فوري باستهلاك 0% من المعالج (&lt;10 مللي ثانية) · لقطات APFS CoW · ذاكرة تثبيت مؤقتة (&lt;5 مللي ثانية) | - | - | **✓** |
| تعرّف ضوئي Vision OCR خلال 0.26 ثانية · محاكاة شبكة `URLSession` دون وكيل · محلل أداء المعالج | - | - | **✓** |
| مسرح مفصّل iPhone Duo ثلاثي الأبعاد · تحريك 1:1 · العرض الأمامي (`⌥⌘0`) · إعادة الضبط (`⌘0`) | جزئيًا | - | **✓** |
| Web Hub و MCP عن بُعد عبر المتصفح و Linux · Windows دون آلة افتراضية | - | - | **✓** |
| أتمتة أجهزة iPhone · iPad · Apple Watch الفعلية | - | ✓ | **✓** (HID · XCTest) |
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

### 🧭 شجرة AX ومفتّش الويب وإعادة تشغيل المستشعرات
اقرأ أشجار إمكانية الوصول في المحاكي بفروقات مضغوطة، مع إجراءات العناصر وأدلة لقطات الشاشة المرقّمة. افحص صفحات `WKWebView` دون Safari (مع إخفاء الأسرار تلقائيًا)، وجهّز خطوط زمنية متعددة القنوات للمستشعرات باستخدام حزمة `SensorReplay` SDK المرخّصة تحت MIT.

</td>
<td width="50%" valign="top">

### 🧪 الاختبار والتشخيص وبيئة التشغيل الفائقة
تجميد فوري باستهلاك 0% من المعالج (`freeze`)، ولقطات APFS بنظام النسخ عند الكتابة (`saved`)، وذاكرة تثبيت Mach-O `LC_UUID` مؤقتة في أقل من 5 مللي ثانية (`app-cache`)، ونقر بالنص عبر Vision OCR خلال 0.26 ثانية (`ocr tap`)، والتقاط الشبكة ومحاكاة أعطال `URLSession` دون وكيل (`net`)، ومحلل أداء المعالج المتوافق مع Speedscope (`profile`)، وتدقيق إمكانية الوصول وفق HIG (`ax audit`)، وتقارير JUnit، والتصدير إلى XCUITest، واختبارات monkey ببذرة محددة.

### 🥽 الأجهزة القابلة للطي ثلاثية الأبعاد و Vision Pro والأجهزة الفعلية و Web Hub
مسرح مفصّل iPhone Duo ثلاثي الأبعاد بـ 31 عظمة (شاشات حية دون نسخ خلال 0.05 مللي ثانية، وتتبّع أشعة ثلاثي الأبعاد مرتبط بالتحريك العظمي، ودوائر لمس متعدد مسقطة عبر `⌥` و`⌥⇧`، وأزرار تيتانيوم فيزيائية ثلاثية الأبعاد، وتحريك موضع الجهاز بنسبة 1:1، والعرض الأمامي `⌥⌘0` وإعادة الضبط للوضع الافتراضي `⌘0`، والتقاط مزدوج)، وأزرار iPhone و iPad، وتاج الساعة واقترانها، وجهاز تحكم التلفاز، ونظرة Vision Pro وقرصته، والتحكم في الأجهزة الفعلية عبر CoreDevice HID ومشغّل XCTest مشفّر، بالإضافة إلى Web Hub مدمج (`serve`) وأداة `gesturectl-remote` لأنظمة Linux و Windows والمتصفحات.

### 🤖 MCP v2 جاهز للوكلاء والميزانيات
8 أدوات نطاق MCP v2 متعدّدة الإجراءات (مخطط أدوات أصغر بنسبة 48%، وبيانات JSON منظّمة مع ملخصات مختصرة، ولقطات شاشة JPEG بمقياس 1x، و`--legacy-tools` للأدوات الـ 41 الأصلية)، مع ميزانيات تلقائية لذاكرة RAM والقرص عند الإقلاع، واكتشاف الأدوات الخارجية، والتسليم التعاوني المهذّب بين الوكلاء.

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

1. **[نزّل GestureHub.dmg](https://github.com/Froloth/GestureHub/releases/latest/download/GestureHub.dmg)**
2. افتح ملف DMG واسحب GestureHub إلى مجلد التطبيقات.
3. شغّل محاكيًا ثم افتح GestureHub. يمكنك أيضًا تشغيل جهاز من قائمة الأجهزة في شريط الأدوات.

جديد على GestureHub؟ يشرح [دليل المستخدم](https://froloth.github.io/GestureHub/ar/guide/) خطوة بخطوة التحكم المباشر والسيناريوهات وربط `gesturectl` و MCP.

> [!NOTE]
> **المتطلبات**: macOS 26 أو أحدث، وجهاز Mac بمعالج Apple Silicon، و Xcode مع بيئات تشغيل المحاكي (تم الاختبار على Xcode 27.3).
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
| **السحب بالزر الأيمن · التمرير مع ⇧** *(3D Duo)* | يحرّك موضع مجسّم الجهاز ثلاثي الأبعاد بحرية بنسبة 1:1 (أو اختر وضع **تحريك الموضع** من شريط 3D السفلي) |
| **⌥⌘0 · ⌘0** | يعيد **⌥⌘0** زاوية الرؤية والموضع في 3D إلى المنتصف الأمامي مع الإبقاء على زاوية المفصّل؛ ويعيد **⌘0** التدوير والمفصّل (180°) وزاوية 3D وموضعها والأصابع المثبّتة وحالة التجميد إلى الإعدادات الافتراضية |

**Vision Pro**: النقر ينظر ويقرص، والسحب مع ⌥ قرص باليدين، والسحب مع ⌘ يدور حول زاوية الرؤية، والسحب مع ⌘⌥ ينقل زاوية الرؤية، والتمرير يدير Digital Crown.

## سطر الأوامر و CI

يتضمن التطبيق الأداة `gesturectl` التي تستخدم المحرك نفسه (`/Applications/GestureHub.app/Contents/MacOS/gesturectl`).

<div dir="ltr">

```bash
gesturectl swipe up --fingers 3                          # سحب لأعلى بثلاثة أصابع
gesturectl pinch 0.5 0.5 --from 0.3 --to 0.1 --fingers 5 # قرص للداخل بخمسة أصابع
gesturectl ax describe                                   # شجرة إمكانية الوصول (أو فروقات مضغوطة)
gesturectl ax tap --label "Sign In"                      # النقر حسب تسمية أو معرّف أو دور AX
gesturectl ax audit                                      # تدقيق تلقائي لإمكانية الوصول وفق HIG (أهداف 44pt والتسميات)
gesturectl ocr tap "Sign In"                             # استخراج النص عبر Vision OCR خلال 0.26 ثانية والنقر الفوري
gesturectl freeze && gesturectl thaw                     # تجميد فوري باستهلاك 0% من المعالج وإيقاظ في أقل من 10 مللي ثانية
gesturectl saved save clean-auth                         # لقطة فورية للمحاكي بتقنية APFS Copy-on-Write
gesturectl net mock-add "/api/pay" --status 503          # محاكاة أعطال شبكة URLSession داخل العملية دون وكيل
gesturectl profile com.example.App --secs 5 --out p.json # محلل عينات المعالج متوافق مع Speedscope
gesturectl serve --port 8080 --lan                       # Web Hub مباشر + روابط مشاركة + /api/mcp عن بُعد
scripts/gesturectl-remote --url http://mac:8080 list     # جسر CLI و MCP عن بُعد على Linux و Windows و WSL
gesturectl logs com.example.App --seconds 5              # بث سجلات التطبيق الموحّدة
gesturectl webinspector list                             # أهداف WKWebView دون Safari (محاكي وUSB)
gesturectl budget --json                                 # ميزانية إقلاع محاكيات المضيف والمالكون
gesturectl physical list                                 # أجهزة iPhone / iPad / Watch الفعلية المتصلة
gesturectl run login.json --junit report.xml             # تشغيل سيناريو كاختبار مع مخرجات JUnit
gesturectl run login.json --all-devices                  # على كل جهاز قيد التشغيل بالتتابع
gesturectl export-xctest login.json --out LoginUITests.swift
gesturectl monkey --app com.example.App --count 200 --seed 42 --out repro.json
```

</div>

يخرج `gesturectl run` برمز غير صفري عند الفشل، لذا يندمج مباشرة في GitHub Actions أو Jenkins.

## وكلاء الذكاء الاصطناعي و MCP

يشغّل `gesturectl mcp` خادم **MCP v2** موفّرًا للرموز يضم 8 أدوات نطاق متعدّدة الإجراءات (`device`، و`gesture`، و`input`، و`inspect`، و`app`، و`library`، و`webinspector`، و`physical`) تقلّص `tools/list` بنسبة 48%، وتعيد `structuredContent` مع ملخصات من سطر واحد، وتدعم لقطات شاشة JPEG بمقياس 1x مع أدلة AX مرقّمة اختيارية، وتُدرج فروقات AX مباشرة في ردود الإجراءات (`describe: true`). مرّر `--legacy-tools` للاحتفاظ بالأدوات الـ 41 الأصلية بأسمائها. كما تتوفر مهارة جاهزة للوكلاء في [`skills/gesturehub/`](skills/gesturehub/SKILL.md).

تمنع **عقود استئجار الأجهزة والميزانيات والتسليم التعاوني** عدة وكلاء وأشخاص من التصادم على المحاكي نفسه: فميزانيات ذاكرة RAM والقرص في المضيف تمنع الإقلاع المفرط (مع حجز خانة دائمًا لـ Xcode Previews)، وتُكتشف عمليات `xcodebuild`/`simctl` الخارجية بأمان، ولا يُستولى أبدًا على الأجهزة المحمية أو التي يديرها شخص، ويمكن للوكلاء طلب الأجهزة أو تحريرها بلباقة عبر `handoff`.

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
- **تصفح السمات**: ثبّت السمات مباشرة من المستودع العام [gesturehub-themes](https://github.com/Froloth/gesturehub-themes)، أو أفلت ملف `.ghtheme` على التطبيق.

صنعت سمة خاصة بك؟ أرسلها كطلب سحب (pull request) إلى مستودع السمات.

<br clear="right">

## البناء من المصدر

<div dir="ltr">

```bash
git clone https://github.com/Froloth/GestureHub.git
cd GestureHub
./scripts/build-app.sh --open    # يبني build/GestureHub.app ويفتحه
swift test                       # اختبارات الوحدات
```

</div>

- ملف DMG للإصدار (موقّع وموثّق): `./scripts/package-release.sh`
- طريقة العمل، ومسارات الإدخال لكل جهاز، والقيود: **[ARCHITECTURE.md](ARCHITECTURE.md)** و**[سجل القدرات](docs/CAPABILITY_LEDGER.md)**

| المجلد | وظيفته |
| --- | --- |
| `Sources/GestureHub` | تطبيق مركز محاكيات أصيل بثلاثة أعمدة لنظام macOS 26 (SwiftUI · مسرح SceneKit ثلاثي الأبعاد للأجهزة القابلة للطي) |
| `Sources/gesturectl` | أداة سطر الأوامر وخادم MCP v2 / القديم |
| `scripts/gesturectl-remote` | جسر CLI عن بُعد و HTTP `/api/mcp` بلا تبعيات لأنظمة Linux و Windows (`.cmd`) و WSL |
| `Sources/GestureKit` | محرك الإيماءات، والتجميد بـ 0% معالج، و Vision OCR، ومحاكاة الشبكة دون وكيل، ومحلل الأداء، ولقطات APFS، و Web Hub، وشجرة AX، والميزانيات/التسليم، و WebInspector، وجسر الأجهزة الفعلية، وخادم MCP |
| `Sources/SimBridge` | طبقة Objective-C لأطر CoreSimulator و SimulatorKit و AccessibilityPlatformTranslation و Vision |
| `Packages/ViewInspector` | مفتش تسلسل الواجهات ثلاثي الأبعاد عبر Metal دون صلاحيات TCC لتطبيقات المحاكي الموقّعة للتصحيح |
| `Packages/SensorReplay` | حزمة Swift مستقلة بترخيص MIT لاستهلاك الخطوط الزمنية المجهّزة للمستشعرات داخل تطبيقات iOS/watchOS |
| `PhysicalRunner/` | مشغّل XCTest موقّع من المستخدم ومشفّر (AES-256-GCM) لأجهزة iPhone و iPad و Apple Watch الفعلية |
| `skills/gesturehub/` | مهارة الوكلاء ووثائق مرجعية موجزة لسير عمل MCP v2 |
| `GestureLab/` | تطبيق اختبار iOS يُثبَّت في المحاكي للتحقق |
| `site/` · `docs/` | الموقع ودليل المستخدم والمدونة الهندسية بـ 16 لغة (GitHub Pages) |

## معلومات مفيدة

- يعتمد GestureHub على **أطر خاصة** في Xcode، لذا قد يتعطل مع تغيير كبير في Xcode. يبحث التطبيق عمّا يحتاجه وقت التشغيل ويخبرك بما هو غير متاح.
- صيغة الرسائل لثلاثة أصابع أو أكثر لم تنشرها Apple؛ وقد بُنيت بالملاحظة وتم التحقق منها على بيئة تشغيل iOS 27.0.
- تتوفر أتمتة أجهزة iPhone و iPad و Apple Watch الفعلية عبر `gesturectl physical` وأداة MCP `physical` (وتتطلب سماحًا صريحًا بمعرّف UUID لكل جلسة وجهازًا مفتوح القفل؛ يرفض قفل رمز الدخول الإدخال مع السماح بالتقاط لقطات الشاشة).

## عن Froloth

**[Froloth](https://github.com/Froloth)** هي مؤسسة مفتوحة المصدر أسّسها مطوّرا iOS شغوفان. نهتم بعمق ببناء ومشاركة بيئات وأدوات تطوير أفضل، ونعمل بنشاط على استكشاف وصناعة المنصات المعتمدة على الوكلاء وسير عمل الأتمتة.

## المساهمة

أبلغ عن الأخطاء وشارك أفكارك في [Issues](https://github.com/Froloth/GestureHub/issues). طلبات السحب مرحب بها، وكذلك ترجمات ملف README هذا.

## المساهمون

<!-- CONTRIBUTORS:START -->
<table>
<tr><td align="center"><a href="https://github.com/bbdyno" title="bbdyno (18)"><img src="https://github.com/bbdyno.png?size=128" width="64" height="64" alt="bbdyno"><br><sub><b>bbdyno</b></sub></a></td><td align="center"><a href="https://github.com/oozoofrog" title="oozoofrog (8)"><img src="https://github.com/oozoofrog.png?size=128" width="64" height="64" alt="oozoofrog"><br><sub><b>oozoofrog</b></sub></a></td></tr>
</table>
<!-- CONTRIBUTORS:END -->

## الترخيص

[GPL-3.0](LICENSE) لـ GestureHub؛ بينما حزمة [`Packages/SensorReplay`](Packages/SensorReplay/LICENSE) مرخّصة بشكل مستقل تحت MIT لتتمكّن التطبيقات من تضمينها دون التزامات GPL. تستخدم أيقونات المفتش [Phosphor Icons](https://github.com/phosphor-icons/core) (MIT) و [Lucide](https://github.com/lucide-icons/lucide) (ISC). راجع [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) للتفاصيل.

Apple و Xcode و iPhone و iPad و Apple Watch و Apple TV و Vision Pro علامات تجارية لشركة Apple Inc. ولا يرتبط GestureHub بشركة Apple.

</div>
