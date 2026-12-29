# Avix (آویکس) — بیس اولیه کیبورد صوتی آفلاین (`ohid.app`)

این پوشه، اسکلت استاندارد و آماده برای شروع **آویکس (Avix)** روی **iOS** است و شناسه‌های آن طوری نام‌گذاری شده‌اند که در آینده با **Android**، **macOS**، **Windows** و **اکستنشن مرورگر** کاملاً یکدست باشد.

## استاندارد نام‌گذاری و شناسه‌ها در تمام پلتفرم‌ها
| پلتفرم | شناسه (Bundle / Package ID) |
| :--- | :--- |
| **iOS (اپ اصلی)** | `app.ohid.avix` |
| **iOS (کیبورد)** | `app.ohid.avix.keyboard` |
| **iOS (App Group)** | `group.app.ohid.avix` |
| **URL Scheme** | `avix://dictate` |
| **Android (آینده)** | `app.ohid.avix` |
| **macOS (آینده)** | `app.ohid.avix.mac` |
| **Windows (آینده)** | `app.ohid.avix.desktop` |

## ساختار پوشه‌ها
- `project.yml` — تعریف پروژه Xcode برای ساخت خودکار با **XcodeGen**
- `AvixApp/` — اپ اصلی (SwiftUI + ضبط صدا 16kHz مونو + نرمال‌سازی متن فارسی)
- `AvixKeyboard/` — کیبورد سبک iOS (بدون لود کردن مدل در کیبورد)
- `Shared/` — کلیدها و ثابت‌های مشترک (`group.app.ohid.avix` و `avix://dictate`)
- `scripts/build_ios.sh` — اسکریپت کامپایل `tinyasr` به `TinyASR.xcframework`
- `AGENTS.md` — فایل راهنمای اختصاصی برای **Antigravity + Gemini Helium**

## راه‌اندازی سریع روی مک (۴ قدم)
۱. مخزن `tinyasr` را کنار همین پوشه کلون کن:
```bash
git clone https://github.com/dkaraush/tinyasr.git ../tinyasr
```
۲. پروژه Xcode را تولید کن:
```bash
brew install xcodegen
xcodegen generate
```
۳. کتابخانه `TinyASR.xcframework` را برای iOS کامپایل کن:
```bash
chmod +x scripts/build_ios.sh
./scripts/build_ios.sh ../tinyasr
```
۴. فایل `Avix.xcodeproj` را در **Xcode** باز کن، تیم Signing را انتخاب کن و `Frameworks/TinyASR.xcframework` را **فقط به Target اپ اصلی (`AvixApp`)** اضافه کن (هرگز به `AvixKeyboard` اضافه نکن).

## ادامه کار با Antigravity + Gemini Helium
پوشه `Avix` را در **Antigravity** باز کن و این پرامپت را بده:
> «فایل `AGENTS.md` را بخوان و مرحله ۲ (اتصال دقیق `tinyasr.h` در `AvixApp/TinyASREngine.swift`) را پیاده‌سازی کن.»

## نکته لایسنس
مخزن `dkaraush/tinyasr` و مدل‌های آن تحت لایسنس **GPL-3.0** (همراه با `LICENSE-EXCEPTION.md` برای اپ‌استور) منتشر شده‌اند.
