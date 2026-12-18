# PCDisplaySwitch 1.0.5

**PCDisplaySwitch** یک ابزار Windows برای جابه‌جایی بین ورودی رایانه و کنسول روی نمایشگر سازگار و بازیابی چیدمان دسکتاپ Windows است.

- تغییر ورودی نمایشگر از طریق DDC/CI و VCP `0x60`
- دو حالت کاری: PC و Console
- ذخیره و بازیابی چیدمان نمایشگر و موقعیت پنجره‌ها
- میانبر سراسری و System Tray
- حالت امن به‌صورت پیش‌فرض و حالت جداکردن خروجی به‌صورت انتخابی
- ابزارهای تشخیص و بازیابی برای عیب‌یابی

## سازگاری

- Windows 10 یا Windows 11، معماری x64
- Windows PowerShell 5.1 و WPF
- دو نمایشگر فیزیکی: یک نمایشگر با ورودی قابل‌تغییر و یک نمایشگر برای دسکتاپ Windows
- نمایشگر ورودی باید DDC/CI و انتخاب ورودی VCP `0x60` را پشتیبانی کند.

پشتیبانی به مدل نمایشگر، Firmware، کابل، درگاه، آداپتور، Dock و درایور گرافیک بستگی دارد. برخی دستگاه‌ها DDC/CI را از DisplayPort یا مسیرهای واسط عبور نمی‌دهند. عملکرد روی همه مانیتورها تضمین نمی‌شود.

## دریافت نسخه 1.0.5 (Preview)

- [دریافت بسته ویندوز x64 (ZIP) — پیشنهادشده](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/PCDisplaySwitch-1.0.5-win-x64.zip)
- [دریافت فایل اجرایی مستقل ویندوز x64 (EXE)](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/PCDisplaySwitch.exe)
- [دریافت کد منبع (Source ZIP)](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/PCDisplaySwitch-1.0.5-source.zip)
- [دریافت فهرست SHA-256 برای بررسی فایل‌ها](https://github.com/power0matin/PCDisplaySwitch/releases/download/v1.0.5/SHA256SUMS.txt)
- [مشاهده صفحه کامل انتشار و یادداشت‌ها](https://github.com/power0matin/PCDisplaySwitch/releases/tag/v1.0.5)

برای نصب، فایل ZIP را استخراج و `Install.cmd` را اجرا کن. برای استفاده پرتابل، می‌توانی مستقیماً `PCDisplaySwitch.exe` را اجرا کنی. فایل اجرایی مستقل هم بدون استخراج ZIP قابل اجراست. پیش از اجرا، هش فایل دانلودشده را با `SHA256SUMS.txt` تطبیق بده.

## راه‌اندازی

1. فایل `PCDisplaySwitch.exe` را اجرا کن. برنامه نیاز به نصب جداگانه ندارد و فایل‌هایش را در `%LOCALAPPDATA%\PCDisplaySwitch\runtime` باز می‌کند.
2. در Setup، نمایشگر ورودی و نمایشگر دوم Windows را انتخاب کن.
3. DDC/CI را در OSD نمایشگر فعال کن و قابلیت‌های ورودی را بخوان.
4. کدهای DisplayPort و HDMI را بررسی کن؛ در صورت نیاز کد معتبر را دستی وارد کن.
5. هر ورودی را جداگانه آزمایش کن و فقط پس از مشاهده تصویر واقعی، تأیید تصویری بده.
6. چیدمان PC را ذخیره کن و ابتدا حالت امن را آزمایش کن.

**کد ورودی را حدس نزن.** ذخیره کد یا پاسخ موفق فرمان به‌تنهایی اثبات نمی‌کند که تصویر فیزیکی درست است. تأییدهای DP و HDMI جداگانه و برای همان شناسه فیزیکی نمایشگر ذخیره می‌شوند.

## نصب و حذف

- اجرای پرتابل: `PCDisplaySwitch.exe`
- نصب برای کاربر فعلی: `Install.cmd` (یا `PCDisplaySwitch.exe --install`). مسیر نصب `%LOCALAPPDATA%\Programs\PCDisplaySwitch` است و Administrator لازم ندارد. گزینه‌ها: `--desktop-shortcut` برای میانبر دسکتاپ و `--no-launch` برای اجرا نشدن بعد از نصب.
- شروع کوچک‌شده در System Tray: `PCDisplaySwitch.exe --start-minimized`
- حذف نصب: `Uninstall.cmd` (یا `PCDisplaySwitch.exe --uninstall`). داده‌های کاربر به‌صورت پیش‌فرض باقی می‌مانند؛ برای حذف آن‌ها `--remove-user-data` را اضافه کن.
- اگر قبلاً نسخهٔ ScreenShift را داشتی، تنظیمات و چیدمان ذخیره‌شده در اولین اجرا از `%LOCALAPPDATA%\ScreenShift` به پوشهٔ جدید کپی می‌شود. نسخهٔ قدیمی را جداگانه حذف کن.

## میانبرها

- `Ctrl + Alt + P`: حالت PC
- `Ctrl + Alt + 5`: حالت Console

برنامه می‌تواند در System Tray اجرا شود. شروع خودکار همراه Windows اختیاری است.

## بازیابی

اگر نمایشگر تصویر نداشت، ابتدا ورودی را از OSD فیزیکی انتخاب کن. سپس در صورت نیاز از `Recover-PC-Display.ps1` برای بازیابی اتصال نمایشگرها و نمایشگر اصلی استفاده کن. این ابزار ورودی فیزیکی مانیتور را تغییر نمی‌دهد.

`Diagnose-PCDisplaySwitch-DDC.ps1` فقط‌خواندنی است و برای ثبت اطلاعات VCP `0x60` به کار می‌رود.

## داده و حریم خصوصی

تنظیمات، کالیبراسیون، Snapshot و Logها در `%LOCALAPPDATA%\PCDisplaySwitch` ذخیره می‌شوند. برنامه حساب کاربری ابری، Telemetry یا Analytics ندارد. دریافت اولیه فونت و ابزارهای جانبی از منابع رسمی انجام می‌شود. فایل‌های Log و Diagnostic ممکن است شناسه نمایشگر و مسیرهای محلی داشته باشند؛ پیش از انتشار آن‌ها را بازبینی کن.

## توسعه‌دهنده و پیوندها

- وب‌سایت: https://matinshahabadi.ir/
- نمایه GitHub: https://github.com/power0matin
- توسعه‌دهنده: Matin Shahabadi

## مجوز

کد منبع PCDisplaySwitch و هفت فایل تصویر و لوگوی ساخته‌شده توسط مالک پروژه، تحت مجوز MIT منتشر می‌شوند؛ متن کامل در `LICENSE` و محدودهٔ آن در `LICENSE-STATUS.md` آمده است. فونت Dastkhat و سایر اجزای ثالث مشمول شرایط و مجوزهای مستقل خود هستند و مجوز MIT آن‌ها را تغییر نمی‌دهد. جزئیات و انتساب فونت در `THIRD_PARTY_NOTICES.md` و `OFL.txt` قرار دارد.

## وضعیت انتشار

`PCDisplaySwitch.exe` یک اجرایی Windows است که برنامهٔ PowerShell/WPF را در خودش دارد و با Windows PowerShell 5.1 اجرا می‌کند. این فایل Authenticode-signed نیست؛ Windows SmartScreen یا نرم‌افزار امنیتی ممکن است در اولین اجرا هشدار بدهد. SHA-256 فایل را با `SHA256SUMS.txt` مقایسه کن. روی همهٔ مانیتورها، کارت‌های گرافیک و داک‌ها تست نشده است؛ سازگاری را تضمین‌شده فرض نکن.

## وضعیت انتشار و اعتبارسنجی

- سازنده تأیید کرده است که نسخه 1.0.5 را روی Windows PowerShell 5.1 و سخت‌افزار واقعی خودش با موفقیت آزمایش کرده است. گزارش خام این آزمایش‌ها و شناسه `package_digest` هنوز به مخزن اضافه نشده‌اند؛ بنابراین Build Gate تا زمان ثبت فایل‌های JSON متصل به همان `package_digest`، این دو مورد را به‌صورت خودکار PASS نمی‌کند.
- این نسخه همچنان Preview است و Stable نیست؛ امضای Authenticode و Pin مستقل ControlMyMonitor نیز هنوز حل نشده‌اند.
- امضای Authenticode: فایل اجرایی فقط وقتی ناشر تأییدشده دارد که در `RELEASE_MANIFEST.json` وضعیت `signed-verified` ثبت شده باشد. نام «Matin Shahabadi» در متادیتای فایل به‌تنهایی اثبات ناشر نیست.
- فهرست آزمون‌های Windows و سخت‌افزار و محدودیت‌های شناخته‌شدهٔ DDC/CI، VCP 0x60، کابل، مبدل، داک و درایور: `WINDOWS_VALIDATION.md`. موارد باز: `RELEASE_CHECKLIST.md`.


## تنظیمات پیشرفته و اتوماسیون

از مسیر «تنظیم نمایشگرها ← تنظیمات پیشرفته و اتوماسیون» می‌توان میانبرهای PC و Console را تغییر داد. میانبر باید حداقل یک کلید اصلاح‌کننده Ctrl، Alt یا Win و یک کلید اصلی داشته باشد. میانبرهای یکسان یا میانبرهایی که Windows نتواند ثبت کند، پذیرفته نمی‌شوند.

### تغییر ورودی هنگام Sleep یا Shutdown

این قابلیت به‌صورت پیش‌فرض خاموش است. هنگام Sleep، فرمان VCP 0x60 برای ورودی انتخاب‌شده ارسال می‌شود. هنگام Shutdown، برنامه رویداد System شماره 1074 را بررسی می‌کند و فقط وقتی Power Off تأیید شود فرمان را می‌فرستد؛ Logoff، Restart و وضعیت نامشخص را رد می‌کند. این تشخیص به دسترسی خواندن System Event Log نیاز دارد. چیدمان و اتصال نمایشگرهای Windows تغییر نمی‌کند و تأیید تصویری انجام نمی‌شود. به‌دلیل زمان‌بندی Windows و محدودیت Firmware/DDC/CI، تکمیل فرمان تضمین‌شده نیست.

### Local HTTP API

API به‌صورت پیش‌فرض خاموش است و پس از فعال‌سازی فقط روی `127.0.0.1` گوش می‌دهد. درخواست‌ها به توکن Bearer نیاز دارند. توکن را در Git، Log یا فایل عمومی قرار نده.

نمونه PowerShell:

```powershell
$headers = @{ Authorization = "Bearer $env:PCDS_API_TOKEN" }
Invoke-RestMethod http://127.0.0.1:17842/api/status -Headers $headers
Invoke-RestMethod http://127.0.0.1:17842/api/switch/pc -Method Post -Headers $headers
Invoke-RestMethod http://127.0.0.1:17842/api/switch/console -Method Post -Headers $headers
```

- `GET /api/status`: وضعیت برنامه
- `POST /api/switch/pc`: صف‌کردن درخواست PC
- `POST /api/switch/console`: صف‌کردن درخواست Console

پاسخ `202 Accepted` فقط به معنی قرارگرفتن درخواست در صف است، نه تکمیل تعویض ورودی. API فاقد CORS است و مرز امنیتی در برابر سایر Processهای اجراشده با همان حساب Windows محسوب نمی‌شود.
