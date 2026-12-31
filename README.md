# Avix (آویکس) — Offline Persian Voice Typing & Bilingual iOS Keyboard

Native iOS offline-first Persian voice typing suite and bilingual (Persian / English) keyboard (`app.ohid.avix`, `ohid.app`), powered by **`dkaraush/tinyasr`** and **`Silero VAD`**.

- **100% Offline & Zero Network Calls:** All ASR inference, VAD, suggestions, auto-correction, and Persian text normalization run locally on-device. See [PRIVACY.md](PRIVACY.md).
- **Jetsam-Safe Split Architecture:** `TinyASR.xcframework` and microphone capture run strictly inside `AvixApp` (`app.ohid.avix`). `AvixKeyboard` (`app.ohid.avix.keyboard`) stays lightweight and communicates locally via App Group `group.app.ohid.avix`.
- **License:** GNU GPL-3.0 ([LICENSE](LICENSE)) — trademark/branding excluded (see [License & Attribution](#license--attribution)).

[نسخه فارسی ↓](#نسخه-فارسی)

---

## Cross-Platform Brand & Identifier Standard

| Platform | Bundle / Package ID |
| :--- | :--- |
| **iOS (Main App)** | `app.ohid.avix` |
| **iOS (Keyboard Extension)** | `app.ohid.avix.keyboard` |
| **iOS (App Group)** | `group.app.ohid.avix` |
| **URL Scheme** | `avix://dictate` / `avix://settings` |
| **Android** | `app.ohid.avix` |
| **macOS (Planned)** | `app.ohid.avix.mac` |
| **Windows (Planned)** | `app.ohid.avix.desktop` |
| **Browser Extension (Planned)** | `avix-extension` (WASM) |

## Key Features & Engineering Highlights

- **Custom Canvas Bilingual Keyboard (`KeyboardCanvasView`):** Single-pass CoreGraphics/UIKit Canvas renderer backed by `KeyboardLayoutGeometry` with midpoint-expanded touch targets, nearest-key fallback, multi-touch rollover, native iOS Light/Dark palette, bevel shadow, dynamic Return key, floating key preview (`KeyPreviewOverlayView`), persistent number row, Shift/Caps Lock, dual symbol pages (`1/2`, `2/2`), ZWNJ key, Spacebar language swipe, and configurable haptics (`HapticFeedbackController`).
- **Spacebar Trackpad Cursor Control:** Hold the Spacebar (`0.35s`) to turn the keyboard into a precision trackpad with RTL-aware cursor movement, velocity scaling, dimmed key glyphs, and haptic ticks.
- **Prompt-Free Smart Paste Chip:** Checks `pendingTranscript` in App Group first and falls back to `UIPasteboard.general.hasStrings` (never triggers repeated iOS "Allow Paste" prompts). Shows a preview chip for pending dictation or a clean `"پیست"` chip for clipboard text, reading `UIPasteboard.general.string` **only** on explicit tap.
- **Live Persian Voice Dictation (`AvixApp` + `TinyASREngine`):** 16 kHz mono `AVAudioEngine` capture with leading silence guard so initial words aren't dropped, Persian (`fa`) locked decoding, Silero VAD, streaming live committed/partial preview, `beam=4` final pass, and seamless App Group handoff with auto-insert and 1-tap Undo inside `AvixKeyboard`.
- **Persian Voice Commands & Normalization:** `PersianVoiceCommands` (punctuation, line/paragraph breaks, brackets, filler removal) and `PersianTextNormalizer` (ZWNJ prefixes/suffixes, Arabic-to-Persian character normalization, longest-match custom replacements).
- **Offline Suggestions, Auto-Correction & 3-Layer Prediction:** `WordSuggestionEngine` runs off the main thread with compact FA/EN lexicons (`Shared/Dict/`), Damerau-Levenshtein distance-1 correction, custom replacements, and 3-layer unigram/bigram/trigram prediction persisted locally in `group.app.ohid.avix` (`AvixLearnedMemory`, with local SQLite/on-device learning architecture aligned with Android).
- **Companion App (SwiftUI):** Offline model status, live transcript view, return-to-host-app banner, setup guide, recent history (up to 30 items), custom dictionary manager, and keyboard settings.
- **Unit Tests (`AvixTests`):** XCTest suite (`AvixTests/AvixCoreTests.swift`) covering voice commands, Persian normalization, keyboard state transitions, layout geometry, suggestions/auto-correction, and 3-layer prediction/learning.

## Architecture

```mermaid
flowchart LR
    subgraph App["AvixApp (app.ohid.avix)"]
        Mic["AVAudioEngine (16 kHz Float32)"] --> Engine["TinyASREngine"]
        Engine --> XC["TinyASR.xcframework (Rust + Silero VAD)"]
        XC --> Engine
        Engine --> Norm["PersianVoiceCommands + PersianTextNormalizer"]
    end
    Norm -->|"App Group (group.app.ohid.avix)"| KB["AvixKeyboard (app.ohid.avix.keyboard)"]
    KB -->|"avix://dictate"| App
    KB --> Canvas["KeyboardCanvasView + Spacebar Trackpad"]
    KB --> Sug["WordSuggestionEngine (off-main-thread)"]
```

## Critical iOS Architecture Rules

1. **Never link or embed `TinyASR.xcframework` into `AvixKeyboard`.** iOS keyboard extensions have a ~30–60 MB Jetsam RAM cap and no direct microphone access.
2. Keep all microphone capture and `tinyasr` inference inside `AvixApp`.
3. Communicate transcripts, preferences, and learning state strictly through App Group `group.app.ohid.avix`.

## Project Structure

- `project.yml` — XcodeGen project specification (`AvixApp`, `AvixKeyboard`, `AvixTests`)
- `AvixApp/` — Main SwiftUI companion app, `AVAudioEngine` capture, `TinyASREngine`, entitlements, and bundled offline model resources (`fa.tzf`, `silero_vad.onnx`)
- `AvixKeyboard/` — Lightweight keyboard extension (`KeyboardViewController`, `KeyboardCanvasView`, `KeyPreviewOverlayView`, `HapticFeedbackController`)
- `Shared/` — Shared layout geometry, state controller, Persian normalizer, voice commands, suggestion engine, font (`Vazirmatn.ttf`), dictionaries (`Shared/Dict/`), and `SharedConstants`
- `AvixTests/` — XCTest unit tests (`AvixCoreTests.swift`)
- `scripts/build_ios.sh` — Builds `Frameworks/TinyASR.xcframework` from `dkaraush/tinyasr`
- `scripts/build_dict_bin.py` — Builds binary lexicon/n-gram assets under `Shared/Dict/`

## Build & Setup Prerequisites

- macOS with Xcode (iOS 16.0+ deployment target, Swift 5.9)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Rust (`rustup`) with iOS targets required by `scripts/build_ios.sh`
- `dkaraush/tinyasr` source repository cloned alongside this folder (`../tinyasr`)

## Setup & Build Steps

### 1. Clone `tinyasr` next to this directory
```bash
git clone https://github.com/dkaraush/tinyasr.git ../tinyasr
```

### 2. Build `TinyASR.xcframework`
```bash
chmod +x scripts/build_ios.sh
./scripts/build_ios.sh ../tinyasr
```
This outputs `Frameworks/TinyASR.xcframework` and `Frameworks/headers/tinyasr.h`.

### 3. Add offline model files to `AvixApp/Resources/`
Keep large model binaries out of git. Ensure `AvixApp/Resources/` contains:
```text
AvixApp/Resources/fa.tzf
AvixApp/Resources/silero_vad.onnx
```

### 4. Generate the Xcode project and build
```bash
xcodegen generate
open Avix.xcodeproj
```
Select your signing team in Xcode and verify `Frameworks/TinyASR.xcframework` is linked **only to `AvixApp`** (never to `AvixKeyboard`).

### 5. Run XCTest unit tests
Run the `AvixTests` scheme inside Xcode (`Cmd+U`), or via `xcodebuild test` against your installed iOS Simulator.

## Privacy

Avix runs 100% offline with zero network calls. Read the full policy in [PRIVACY.md](PRIVACY.md).

## License & Attribution

- **Source code:** Licensed under the **GNU General Public License v3.0 (GPL-3.0)** — see [LICENSE](LICENSE).
- **Trademark & Branding:** The names **"Avix"** / **"آویکس"**, logo/icons, and `ohid.app` branding are **not** granted under the GPL-3.0 license. Any modified fork or redistribution must use a distinct name, branding, and bundle identifier.
- **Third-Party Components:**
  - [`dkaraush/tinyasr`](https://github.com/dkaraush/tinyasr) and its models — **Apache-2.0** (as of December 29, 2026; older pre-migration builds used GPL-3.0-or-later with `LICENSE-EXCEPTION.md`).
  - **Silero VAD** — **MIT** License.
  - **Vazirmatn** font — **SIL Open Font License 1.1 (OFL-1.1)**.

---

## نسخه فارسی

نسخه نیتیو iOS **آویکس (Avix)** (`app.ohid.avix`، `ohid.app`) — کیبورد دوزبانه (فارسی + English) و دیکته صوتی **۱۰۰٪ آفلاین فارسی** با موتور **`dkaraush/tinyasr`** و **`Silero VAD`**.

- **۱۰۰٪ آفلاین و بدون تماس شبکه‌ای:** تمام پردازش‌های تشخیص گفتار، VAD، پیشنهاد کلمه و نرمال‌سازی فارسی روی دستگاه انجام می‌شوند. جزئیات در [PRIVACY.md](PRIVACY.md).
- **معماری ایمن در برابر محدودیت حافظه (Jetsam):** `TinyASR.xcframework` و ضبط میکروفون **فقط داخل `AvixApp`** اجرا می‌شوند و اکستنشن `AvixKeyboard` سبک باقی می‌ماند (ارتباط محلی از طریق App Group `group.app.ohid.avix`).

### ویژگی‌های اصلی
- **کیبورد اختصاصی Canvas (`KeyboardCanvasView`):** رندر سبک و سریع با هندسه `KeyboardLayoutGeometry`، پشتیبانی از multi-touch rollover، پیش‌نمایش شناور کلید (`KeyPreviewOverlayView`)، حالت روشن/تاریک هماهنگ با iOS، ردیف اعداد دائمی، Shift/Caps Lock، دو صفحه نماد (`1/2` و `2/2`)، کلید نیم‌فاصله، سوییچ زبان با کشیدن روی `Space` و لرزش قابل تنظیم (`HapticFeedbackController`).
- **ترک‌پد روی Spacebar:** با نگه داشتن کلید `Space` (`0.35s`) می‌توانید مکان‌نما را با دقت و هماهنگ با جهت RTL و بازخورد لرزشی جابه‌جا کنید.
- **چیپ پیست هوشمند بدون اعلان مزاحم iOS:** ابتدا `pendingTranscript` در App Group را بررسی می‌کند و در غیر این صورت فقط `UIPasteboard.general.hasStrings` را چک می‌کند تا اعلان تکراری *«Allow Paste»* نمایش داده نشود. محتوای کلیپ‌بورد فقط هنگام تپ مستقیم روی چیپ **«پیست»** خوانده می‌شود.
- **دیکته صوتی زنده فارسی (`AvixApp`):** ضبط 16 kHz مونو با `AVAudioEngine`، حفظ سکوت ابتدایی برای جلوگیری از بریده شدن کلمه اول، قفل روی زبان فارسی (`fa`)، `Silero VAD`، نمایش زنده متن (committed/partial)، pass نهایی `beam=4` و درج خودکار با Undo یک‌لمسی پس از بازگشت به اپ قبلی.
- **دستورات صوتی و نرمال‌سازی فارسی:** `PersianVoiceCommands` (نقطه، ویرگول، خط بعد، پاراگراف جدید، پرانتز و حذف مکث‌های اضافه) و `PersianTextNormalizer` (نیم‌فاصله‌ها، یکسان‌سازی حروف و جایگزینی‌های اختصاصی).
- **پیشنهاد کلمه، اصلاح خودکار و پیش‌بینی ۳لایه:** `WordSuggestionEngine` (خارج از ترد اصلی) همراه با دیکشنری‌های فشرده فارسی/انگلیسی، اصلاح فاصله ۱ (Damerau-Levenshtein)، و حافظه یادگیری محلی unigram/bigram/trigram در `group.app.ohid.avix`.
- **تست‌های واحد (`AvixTests`):** مجموعه تست XCTest در `AvixTests/AvixCoreTests.swift` برای بررسی دستورات صوتی، نرمال‌سازی فارسی، ماشین حالت کیبورد، پیشنهاد کلمه و پیش‌بینی ۳لایه.

### استاندارد نام‌گذاری و شناسه‌ها
| پلتفرم | شناسه (Bundle / Package ID) |
| :--- | :--- |
| **iOS (اپ اصلی)** | `app.ohid.avix` |
| **iOS (کیبورد)** | `app.ohid.avix.keyboard` |
| **iOS (App Group)** | `group.app.ohid.avix` |
| **URL Scheme** | `avix://dictate` / `avix://settings` |
| **Android** | `app.ohid.avix` |
| **macOS (آینده)** | `app.ohid.avix.mac` |
| **Windows (آینده)** | `app.ohid.avix.desktop` |

### پیش‌نیازها و راه‌اندازی
- macOS و Xcode (هدف استقرار iOS 16.0+، Swift 5.9)
- ابزار `xcodegen` (`brew install xcodegen`)
- Rust (`rustup`) با تارگت‌های iOS و مخزن `dkaraush/tinyasr` در مسیر `../tinyasr`

۱. کلون کردن `tinyasr` کنار این پوشه و کامپایل `TinyASR.xcframework`:
```bash
git clone https://github.com/dkaraush/tinyasr.git ../tinyasr
chmod +x scripts/build_ios.sh
./scripts/build_ios.sh ../tinyasr
```

۲. قرار دادن فایل‌های مدل آفلاین (خارج از git) در `AvixApp/Resources/`:
```text
AvixApp/Resources/fa.tzf
AvixApp/Resources/silero_vad.onnx
```

۳. تولید پروژه Xcode و باز کردن آن:
```bash
xcodegen generate
open Avix.xcodeproj
```
در Xcode تیم Signing را تنظیم کنید و مطمئن شوید `Frameworks/TinyASR.xcframework` **فقط به `AvixApp`** متصل است (هرگز به `AvixKeyboard` اضافه نکنید). برای اجرای تست‌های واحد، اسکیم `AvixTests` را با `Cmd+U` اجرا کنید.

### حریم خصوصی و لایسنس
- آویکس ۱۰۰٪ آفلاین است و هیچ درخواست شبکه‌ای ندارد. جزئیات در [PRIVACY.md](PRIVACY.md).
- سورس‌کد آویکس تحت لایسنس **GNU GPL-3.0** ([LICENSE](LICENSE)) منتشر می‌شود. نام و برند **«آویکس / Avix»**، لوگو و `ohid.app` خارج از مجوز GPL-3.0 هستند.
- `dkaraush/tinyasr` و مدل‌های آن از تاریخ ۲۹ دسامبر ۲۰۲۶ تحت **Apache-2.0** هستند (بیلدهای قدیمی‌تر تحت GPL-3.0-or-later همراه با `LICENSE-EXCEPTION.md` بودند). **Silero VAD** تحت **MIT** و فونت **Vazirmatn** تحت **OFL-1.1** ارائه می‌شوند.
