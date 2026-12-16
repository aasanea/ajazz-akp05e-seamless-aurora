<div align="center">

# ✨ AJAZZ AKP05E Seamless Aurora Compositor

### شاشة لمس سفلية متصلة (`800×112`) بدون فواصل + خلفية Aurora متحركة ومتزامنة (`~10 FPS`) لكامل جهاز AJAZZ AKP05E

*وكيل `SDLibrary1.dll` مفتوح المصدر بلغة `C++` يعمل حصراً عبر ذاكرة `RAM` المتطايرة دون أي تعديل على Firmware أو Flash؛ يزيل الفواصل السوداء الثلاثة من الشاشة السفلية ويوحّد حركة موجة Aurora من `48` إطاراً عبر الأزرار العلوية الـ `10` والشريط السفلي الكامل `800×112` مع بقاء جميع الإضافات الحية (`Audio %` و`Brightness` و`Profile` و`Page` و`OBS` و`Discord`) تعمل لحظياً 100%.*

**[🇬🇧 English README](README.md)** | **🇸🇦 العربية**

<br/>

[![License: MIT](https://img.shields.io/badge/License-MIT-F59E0B?style=for-the-badge&logo=opensourceinitiative&logoColor=white&labelColor=0F172A)](LICENSE)
[![C++17 / MSVC x64](https://img.shields.io/badge/C%2B%2B17-MSVC%20x64-22D3EE?style=for-the-badge&logo=cplusplus&logoColor=white&labelColor=0F172A)](src/proxy.cpp)
[![Hardware](https://img.shields.io/badge/Device-AJAZZ%20AKP05E-A855F7?style=for-the-badge&logo=usb&logoColor=white&labelColor=0F172A)](docs/PROTOCOL.md)
[![Safety: RAM-Only](https://img.shields.io/badge/Safety-RAM--Only%20(Zero%20Flash)-10B981?style=for-the-badge&logo=shield&logoColor=white&labelColor=0F172A)](SECURITY.md)
[![Touch-Strip](https://img.shields.io/badge/Touch--Strip-800x112%20Zero%20Gaps-38BDF8?style=for-the-badge&labelColor=0F172A)](#-المشكلة-والحل--قبل-وبعد)
[![Performance](https://img.shields.io/badge/Synced%20FPS-9.14%20FPS%20All%2011%20LCDs-10B981?style=for-the-badge&labelColor=0F172A)](#-نتائج-القياس-الفعلي-على-الجهاز)
[![Platform](https://img.shields.io/badge/Platform-Windows%2010%20%2F%2011-0078D4?style=for-the-badge&logo=windows&logoColor=white&labelColor=0F172A)](#-التثبيت-السريع-بأمر-واحد)

<br/>

![عرض حي لحركة Aurora المتزامنة من 48 إطاراً على AJAZZ AKP05E](docs/media/hero-aurora-demo.gif)

</div>

---

<div dir="rtl">

## 📑 فهرس المحتويات

- [🎯 المشكلة والحل — قبل وبعد](#-المشكلة-والحل--قبل-وبعد)

- [✨ أبرز المميزات الهندسية](#-أبرز-المميزات-الهندسية)

- [🏗️ المعمارية ومسار المعالجة الحي](#️-المعمارية-ومسار-المعالجة-الحي)

- [📊 نتائج القياس الفعلي على الجهاز](#-نتائج-القياس-الفعلي-على-الجهاز)

- [🛡️ معمارية الأمان الكامل (Zero-Brick)](#️-معمارية-الأمان-الكامل-zero-brick)

- [🚀 التثبيت السريع بأمر واحد](#-التثبيت-السريع-بأمر-واحد)

- [🎛️ أوضاع التشغيل والتبديل الفوري](#️-أوضاع-التشغيل-والتبديل-الفوري)

- [🎨 استخدام خلفياتك وثيماتك الخاصة](#-استخدام-خلفياتك-وثيماتك-الخاصة)

- [📚 التوثيق الهندسي المعمّق](#-التوثيق-الهندسي-المعمّق)

- [↩️ الرجوع الفوري للنسخة الرسمية](#️-الرجوع-الفوري-للنسخة-الرسمية)

- [📄 الرخصة وإخلاء المسؤولية](#-الرخصة-وإخلاء-المسؤولية)

---

## 🎯 المشكلة والحل — قبل وبعد

يمتلك جهاز **AJAZZ AKP05E** (`VID 0x0300` / `PID 0x3004` / `AKP05EV25`) شاشة لمس سفلية متصلة فعلياً بمقاس `800×112` بكسل دون أي فواصل فيزيائية — وهو ما يظهر بوضوح عند عرض شعار الشركة لحظة تشغيل الجهاز.

لكن التطبيق الرسمي `Stream Dock AJAZZ` يقتطع الشريط السفلي إلى **أربع نوافذ منفصلة بمقاس `176×112`** (`4 × 176 = 704 px`)، تاركاً **`96 px` مهدرة على شكل ثلاث فواصل عمودية سوداء** ودون دعم أصلي لخلفية متحركة متصلة.

</div>

![مقارنة قبل وبعد لإزالة الفواصل الثلاث من الشاشة السفلية](docs/media/before-vs-after.png)

<div dir="rtl">

يعالج هذا المشروع المشكلتين جذرياً من طبقة المستخدم (`User Space`) دون لمس العتاد:

- **إزالة الفواصل الثلاث نهائياً (`800×112`)**: يعترض الوكيل حزم الشرائح الأربع `176×112` الخارجة من التطبيق، ويعزل الأيقونات والنصوص الحية تلقائياً عبر `Pixel-Delta Keying`، ثم يدمجها على لوحة واحدة مستمرة بمقاس `800×112` عند المحاور `x = (12, 212, 412, 612)` ويرسلها عبر ذاكرة `RAM` المتطايرة (`slot=1`, `CRT\0\0BAT`).

- **خلفية متحركة متزامنة بالكامل (`~10 FPS`)**: يبث موجة Aurora دورية ناعمة من `48` إطاراً عبر **الأزرار العلوية الـ `10` والشريط السفلي `800×112` معاً على نفس رقم الإطار تماماً** وبنبضة التزام واحدة (`CRT\0\0STP`) لمنع أي تقطيع أو تفاوت بين العلوي والسفلي.

---

## ✨ أبرز المميزات الهندسية

- **شريط لمس متصل بالكامل `800×112`**: اختفاء تام للفواصل السوداء مع توسيط دقيق للأيقونات الأربع فوق المقابض الدوّارة.

- **تزامن ذري لكامل الجهاز (`9.14 FPS` فعلياً)**: جميع الشاشات الـ `11` (`10` أزرار علوية + شريط `800×112`) تتحرك معاً كلوحة زجاجية واحدة بحلقة `48` إطاراً غير منقطعة تماماً.

- **بقاء جميع الإضافات والقيم الحية 100%**: تظل نسب الصوت الحية (`50%`, `24%`, `MUTED`) والسطوع والصفحات ومؤشرات `OBS` و`Discord` تعمل لحظياً فوق الخلفية المتحركة دون تعديل أي إضافة.

- **مزامنة ذاتية لتفريغ طابور `USB HID`**: يقرأ الوكيل عدّاد الطابور الفعلي `SDDevice + 0x138` وينتظر تفريغه قبل إرسال الإطار التالي، ما يمنع تشبع القناة وتشويه صفوف `MCU` وتأخير الأزرار بالكامل.

- **عزل كامل دون لمس `Program Files`**: يُنشئ التثبيت نسخة معزولة داخل `%LOCALAPPDATA%\AJAZZ-Seamless` ويولّد `exports.h` محلياً من مكتبة المستخدم الأصلية (`1,275` دالة ممرّرة + `3` خطافات)، دون تضمين أي ملف ثنائي مملوك للشركة داخل هذا المستودع.

- **تبديل أوضاع فوري بدون إعادة ترجمة**: يمكنك التبديل بين `ANIM_FULL` و`ANIM_STRIP` و`STATIC` و`BYPASS` أو تعديل `FPS` عبر `scripts\switch-mode.ps1` مباشرة.

---

## 🏗️ المعمارية ومسار المعالجة الحي

</div>

```mermaid
flowchart LR
    APP["Stream Dock AJAZZ.exe<br/>(All Stock Plugins & Live Overlays)"]
    HOOK["SDLibrary1.dll Proxy (src/proxy.cpp)<br/>3 Hooked Exports · 1,275 Forwarded"]
    KEY["Pixel-Delta Keying<br/>Slots 1..4 (176×112) & 6..15 (112×112)"]
    PACK["48-Frame Periodic Aurora Pack<br/>RAM-Cached RGB24 (Zero Disk I/O)"]
    PACE["USB Queue-Drain Self-Pacer<br/>Polls SDDevice + 0x138 == 0"]
    ORIG["SDLibrary1_orig.dll<br/>(Unmodified Vendor Library)"]
    HID["USB HID Output Reports<br/>RAM-Only BAT (0x05) + Atomic STP (0x0D)"]
    HW["AJAZZ AKP05E Hardware<br/>10 Upper Keys + 800×112 Gap-Free LCD"]

    APP -->|"appendSendData / addClearAllCommand"| HOOK
    HOOK -->|"Decode Rot180 JPEG → Upright RGB24"| KEY
    PACK -->|"Synchronized Frame f ∈ [0..47]"| KEY
    KEY -->|"GDI+ Rot180 Baseline JPEG (~35.4 KB/frame)"| PACE
    PACE -->|"10 Upper Keys + 1 Strip (slot=1) + 1 STP"| ORIG
    ORIG --> HID --> HW
```

<div dir="rtl">

---

## 📊 نتائج القياس الفعلي على الجهاز

أُجريت القياسات التالية على جهاز **AJAZZ AKP05E** حقيقي (`VID 0x0300`, `PID 0x3004`, إصدار firmware `V3.AKP05E.01.007`, تطبيق `Stream Dock AJAZZ 3.10.191.0421`):

</div>

| Metric | Measured Production Result | Notes |
| :--- | :--- | :--- |
| **Sustained Full-Device FPS** | **`9.14 FPS`** (target `10 FPS`) | 10 upper keys + `800×112` strip on exact same frame |
| **Periodic Loop Continuity** | **`48` frames** (`max_abs_diff ≤ 5`) | `frame 47 → frame 00` seamless (`phase = 2πf/48`) |
| **Bottom Strip JPEG (`800×112`)** | **`~8.5 KB`** (`q=74`, fallback `q=62`) | Far under `65,535 B` 16-bit `BAT` limit |
| **10 Upper Keys Combined (`112×112`)** | **`~26.8 KB`** (`~2.68 KB`/key, `q=62`) | Crisp legibility on physical LCD keys |
| **Total USB Payload / Frame** | **`~35.4 KB`** (`~324 KB/s`) | Zero HID saturation |
| **Frame Build Time (`avg_build_ms`)** | **`0.0 – 0.6 ms`** | Pure C++ `/O2` keying + GDI+ |
| **Queue Drain Wait (`avg_drain_ms`)** | **`0.0 ms`** | Verified `SDDevice + 0x138` stays drained |
| **Backpressure / HID Errors** | **`0`** across **`29,200+` frames** | Multi-hour live hardware soak test |
| **RAM Footprint (48 Frames)** | **`~31 MB`** | Zero disk reads during playback |

<div dir="rtl">

---

## 🛡️ معمارية الأمان الكامل (`Zero-Brick`)

- **بث عبر ذاكرة `RAM` المتطايرة فقط**: لا يُصدر الوكيل مطلقاً أي أوامر كتابة على الذاكرة الدائمة (`BGPIC` أو `BGCLE` أو تحديث Firmware)؛ إعادة تشغيل الجهاز تعيده فوراً إلى حالته المصنعية.

- **حماية `Program Files` بالكامل**: السكربتات تقرأ فقط من `C:\Program Files (x86)\Stream Dock AJAZZ Global` ولا تعدّل فيه أي بايت واحد.

- **صفر ملفات مملوكة للشركة**: يُولّد `exports.h` محلياً على جهازك من نسختك المثبتة رسمياً عبر `tools\gen_exports.py`، ما يضمن نظافة قانونية وتوافقاً كاملاً.

- **رجوع فوري في ثوانٍ**: أمر واحد (`.\scripts\uninstall.ps1`) يعيدك فوراً إلى النسخة الرسمية.

للتفاصيل الأمنية الكاملة راجع **[SECURITY.md](SECURITY.md)** بالكامل.

---

## 🚀 التثبيت السريع بأمر واحد

### المتطلبات الأساسية

- **نظام `Windows 10 / 11 (x64)`** مع تثبيت التطبيق الرسمي `Stream Dock AJAZZ Global`.

- **أدوات بناء `Visual Studio Build Tools` (مترجم `MSVC x64`)**: توفر `cl.exe` و`link.exe` و`dumpbin.exe`.

- **بيئة `Python 3.10+`** مع مكتبتي `Pillow` و`numpy` لتوليد الإطارات.

</div>

```powershell
pip install pillow numpy
git clone https://github.com/aasanea/ajazz-akp05e-seamless-aurora.git
cd ajazz-akp05e-seamless-aurora

# أغلق النسخة الرسمية من Stream Dock AJAZZ من شريط المهام أولاً ثم نفّذ:
powershell -ExecutionPolicy Bypass -File .\scripts\install.ps1
```

<div dir="rtl">

يقوم `install.ps1` تلقائياً بإنشاء النسخة المعزولة في `%LOCALAPPDATA%\AJAZZ-Seamless` وتوليد `exports.h` وترجمة `SDLibrary1.dll` وتوليد الـ `48` إطاراً وتشغيل التطبيق والتحقق من النبض الحي `[HEARTBEAT]` في `aurora\trace.log` تلقائياً.

---

## 🎛️ أوضاع التشغيل والتبديل الفوري

يمكنك التبديل بين الأوضاع في أي لحظة دون إعادة ترجمة عبر `scripts\switch-mode.ps1` أو تعديل `%LOCALAPPDATA%\AJAZZ-Seamless\aurora\mode.txt` مباشرة:

</div>

```powershell
# حركة متزامنة لكامل الجهاز (الوضع الافتراضي: 10 أزرار علوية + الشريط السفلي)
.\scripts\switch-mode.ps1 -Mode ANIM_FULL -Fps 10 -UpperPerTick 10

# تحريك الشريط السفلي 800x112 فقط بسرعة 12 FPS وإبقاء الأزرار العلوية ثابتة
.\scripts\switch-mode.ps1 -Mode ANIM_STRIP -Fps 12

# شريط سفلي متصل بدون فواصل وبدون حركة (ثابت تماماً)
.\scripts\switch-mode.ps1 -Mode STATIC

# تعطيل فوري وتمرير الحزم الأصلية كما هي بدون تدخل
.\scripts\switch-mode.ps1 -Mode BYPASS
```

<div dir="rtl">

---

## 🎨 استخدام خلفياتك وثيماتك الخاصة

يعمل `tools\generate_aurora.py` تلقائياً بخلفية Aurora إجرائية، كما يمكنك تمرير خلفيتك الخاصة (`600×240` للعلوي و`800×112` للسفلي) لتوليد حركة متزامنة ومراجع عزل مطابقة لثيمك الخاص:

</div>

```powershell
python .\tools\generate_aurora.py `
  --upper-bg .\path\to\my_600x240_upper.png `
  --strip-bg .\path\to\my_800x112_strip.png `
  --out "%LOCALAPPDATA%\AJAZZ-Seamless\aurora\frames" `
  --preview-gif .\preview.gif
```

<div dir="rtl">

---

## 📚 التوثيق الهندسي المعمّق

- **[README.md](README.md)**: النسخة الإنجليزية الكاملة للمشروع.

- **[docs/ARCHITECTURE.md](docs/ARCHITECTURE.md)**: التحليل الثنائي لبنية `ImageStruct` (`0x60` بايت)، وتوافق `Qt5Core QByteArray`، ومزامنة الطابور `SDDevice + 0x138`، وأمان `DllMain`، وتحليل خطأ `MCU row 0` الجنائي.

- **[docs/PROTOCOL.md](docs/PROTOCOL.md)**: مرجع بروتوكول `USB HID` لجهاز `AJAZZ AKP05E` (`0x0300:0x3004`) وتقارير `1025` بايت وحزم `BAT` و`STP` وخريطة القنوات.

- **[docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)**: دليل حل الأعطال الشائعة وإعدادات `MSVC` و`Windows Defender` وفحص السجلات.

- **[SECURITY.md](SECURITY.md)** و**[CONTRIBUTING.md](CONTRIBUTING.md)**: سياسة الأمان وإرشادات المساهمة.

---

## ↩️ الرجوع الفوري للنسخة الرسمية

</div>

```powershell
# إيقاف النسخة المعزولة وتشغيل النسخة الرسمية السليمة في Program Files
.\scripts\uninstall.ps1

# أو حذف المجلد المعزول بالكامل مع تشغيل النسخة الرسمية
.\scripts\uninstall.ps1 -RemoveFiles
```

<div dir="rtl">

---

## 📄 الرخصة وإخلاء المسؤولية

مرخّص بموجب **[رخصة MIT](LICENSE)** © 2026 **عبدالله الصانع ([@aasanea](https://github.com/aasanea))**.

> **إخلاء مسؤولية**: هذا مشروع مجتمعي مستقل ومفتوح المصدر غير تابع أو معتمد رسمياً من AJAZZ أو Mirabox أو HotSpot، ولا يتضمن هذا المستودع أي ملفات ثنائية مملوكة للشركة.

</div>
