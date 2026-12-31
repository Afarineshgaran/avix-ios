# Privacy Policy — Avix (آویکس) for iOS

*Last updated: December 31, 2026*

## English

Avix for iOS (`app.ohid.avix` and keyboard extension `app.ohid.avix.keyboard`) is designed to run **100% offline** on your device with **zero network calls**.

### Permissions & System Access
- **Microphone (`NSMicrophoneUsageDescription`):** Requested **only inside the main app (`AvixApp`, `app.ohid.avix`)**. `AvixKeyboard` (`app.ohid.avix.keyboard`) does not access the microphone and does not load the speech recognition model. Audio is captured strictly while you actively dictate inside `AvixApp` (including when triggered from the keyboard via `avix://dictate`).
- **Allow Full Access (`RequestsOpenAccess = true`):** iOS requires Full Access on `AvixKeyboard` solely to share data locally with `AvixApp` via the App Group (`group.app.ohid.avix`), open `AvixApp` for offline dictation/settings, provide haptic feedback, and paste from the clipboard when you explicitly tap the paste chip. **Avix makes zero network requests** and never transmits keystrokes, audio, or any personal data off your device.
- **Clipboard (`UIPasteboard`):** `AvixKeyboard` only checks `UIPasteboard.general.hasStrings` (without reading clipboard text or triggering the iOS paste prompt) to decide whether to show a **"پیست"** chip. Actual clipboard contents (`UIPasteboard.general.string`) are read **only** when you explicitly tap that paste chip.

### Data Processing & Storage
- **Speech Recognition:** Audio is processed entirely on-device inside `AvixApp` using **`dkaraush/tinyasr`** and **`Silero VAD`**. Audio recordings are neither saved to disk nor uploaded.
- **Keystrokes & Text:** Typed text and dictation output are delivered directly to the host app through iOS `UITextDocumentProxy` (or handed off locally via App Group `group.app.ohid.avix`). No keylogging, analytics, telemetry, crash reporting, third-party SDKs, or ads exist in this app.
- **Local User Data:** Up to 30 recent dictation history items, your custom dictionary/replacements, keyboard preferences, and learned word-prediction n-grams are stored locally on your device inside the App Group container (`group.app.ohid.avix`) — using local App Group storage (including `UserDefaults` / on-device SQLite learning data where used). You can inspect or clear history, custom dictionary entries, and learned data inside `AvixApp` at any time.
- **OS Backups:** Standard iOS device/iCloud backups managed by your device settings may include local app preferences and user data according to your iOS backup configuration.

### Contact
For privacy questions or security reports: `support@ohid.app` ([ohid.app](https://ohid.app)).

---

## فارسی

آویکس برای iOS (اپ اصلی `app.ohid.avix` و اکستنشن کیبورد `app.ohid.avix.keyboard`) به‌گونه‌ای طراحی شده است که **۱۰۰٪ آفلاین** روی دستگاه شما اجرا شود و **هیچ‌گونه اتصال شبکه‌ای** برقرار نکند.

### مجوزها و دسترسی‌های سیستم
- **میکروفون (`NSMicrophoneUsageDescription`):** **صرفاً داخل اپ اصلی (`AvixApp` با شناسه `app.ohid.avix`)** درخواست می‌شود. اکستنشن کیبورد (`AvixKeyboard` با شناسه `app.ohid.avix.keyboard`) به میکروفون دسترسی ندارد و مدل تشخیص گفتار را بارگذاری نمی‌کند. ضبط صدا فقط زمانی انجام می‌شود که شما به‌صورت فعال دیکته را شروع کنید (از جمله از طریق `avix://dictate`).
- **دسترسی کامل کیبورد (`RequestsOpenAccess = true`):** سیستم‌عامل iOS این گزینه را صرفاً برای اشتراک‌گذاری محلی داده بین کیبورد و اپ اصلی از طریق App Group (`group.app.ohid.avix`)، باز کردن `AvixApp` برای دیکته یا تنظیمات، بازخورد لرزشی (Haptic) و جای‌گذاری از کلیپ‌بورد هنگام تپ مستقیم کاربر الزام می‌کند. **آویکس هیچ درخواست شبکه‌ای ارسال نمی‌کند** و متن، صدا یا هیچ داده شخصی را از دستگاه خارج نمی‌سازد.
- **کلیپ‌بورد (`UIPasteboard`):** کیبورد برای نمایش چیپ **«پیست»** فقط `UIPasteboard.general.hasStrings` را بررسی می‌کند (بدون خواندن محتوا و بدون نمایش مکرر اعلان سیستم iOS). محتوای واقعی کلیپ‌بورد (`UIPasteboard.general.string`) **فقط** زمانی خوانده می‌شود که شما خودتان روی چیپ «پیست» ضربه بزنید.

### پردازش و ذخیره‌سازی داده‌ها
- **تشخیص گفتار:** صدا به‌صورت کامل روی دستگاه و داخل `AvixApp` با موتور **`dkaraush/tinyasr`** و **`Silero VAD`** پردازش می‌شود؛ فایل صوتی ذخیره یا ارسال نمی‌گردد.
- **متن و تایپ:** متن تایپ‌شده و خروجی دیکته مستقیماً از طریق `UITextDocumentProxy` به اپلیکیشن مقصد تحویل داده می‌شود (یا به‌صورت محلی از طریق App Group `group.app.ohid.avix` منتقل می‌شود). هیچ‌گونه کی‌لاگر، آنالیتیکس، تله‌متری، SDK شخص ثالث یا تبلیغاتی در برنامه وجود ندارد.
- **داده‌های محلی کاربر:** تاریخچه (تا ۳۰ مورد اخیر)، دیکشنری اختصاصی و جایگزینی‌ها، تنظیمات کیبورد و داده‌های یادگیری پیش‌بینی کلمه (n-grams) به‌صورت محلی در کانتینر App Group (`group.app.ohid.avix`) روی دستگاه شما ذخیره می‌شوند و در هر زمان از داخل `AvixApp` قابل مشاهده یا پاک‌سازی هستند.
- **پشتیبان‌گیری سیستم‌عامل:** در صورت فعال بودن بکاپ دستگاه یا iCloud در تنظیمات iOS، تنظیمات و داده‌های محلی ممکن است مطابق تنظیمات سیستم‌عامل شما پشتیبان‌گیری شوند.

### تماس
برای سؤالات حریم خصوصی یا گزارش مشکلات امنیتی: `support@ohid.app` ([ohid.app](https://ohid.app)).
