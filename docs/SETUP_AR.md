# دليل تشغيل النسخة التجريبية — Dental Clinics MR

> تحذير: المشروع ما زال نموذجًا هندسيًا ولا يجوز استخدام بيانات مرضى حقيقية. لا توجد مزامنة طبية مشفرة مكتملة بعد.

## 1. ماذا أنجزنا؟
- خادم ASP.NET Core 10 يتيح واجهات API للمرضى والزيارات والمواعيد والفواتير.
- PostgreSQL لحفظ بيانات التجربة، مع العزل على مستوى العيادة في الاستعلامات.
- تسجيل دخول أساسي وصلاحيات، وحدّ خمسة حسابات نشطة لكل عيادة.
- واجهة Flutter عربية للهاتف والكمبيوتر تحفظ أسماء **وهمية** محليًا دون اتصال.
- اختبارات آلية في GitHub Actions.

## 2. ما الذي تحتاجه لتجربة النظام على الكمبيوتر؟
- جهاز Windows 10/11 أو جهاز تطوير مناسب.
- Docker Desktop أو PostgreSQL محلي.
- .NET SDK 10 لتشغيل الخادم.
- Flutter SDK وبيئة بناء Windows أو Android (واستخدام macOS/Xcode لبناء iPhone).
- Git لسحب نسخة من المستودع الخاص.

## 3. تشغيل الخادم على Windows PowerShell

من مجلد المشروع:

1. انسخ الملف `.env.example` إلى `.env`، وغيّر جميع كلمات المرور التجريبية.
2. نفّذ:
   ```powershell
   docker compose --env-file .env -f infra/compose.yaml up -d
   ```
3. **مثال محلي فقط** على إعداد متغيرات التشغيل، مع تغيير كلمات المرور بما يطابق `.env`:
   ```powershell
   $env:ASPNETCORE_ENVIRONMENT = "Development"
   $env:DENTAL_DEMO_SCHEMA = "true"
   $env:ConnectionStrings__Default = "Host=127.0.0.1;Port=5432;Database=dental_demo;Username=dental_dev;Password=YOUR_DB_PASSWORD"
   $env:DENTAL_JWT_SECRET = "GENERATE_A_RANDOM_SECRET_LONGER_THAN_32_BYTES"
   $env:DENTAL_BOOTSTRAP_EMAIL = "demo@example.invalid"
   $env:DENTAL_BOOTSTRAP_PASSWORD = "REPLACE_WITH_A_STRONG_DEMO_PASSWORD"
   dotnet run --project backend/Dental.Api -- --bootstrap-demo
   ```
4. ابدأ بأسماء وهمية فقط؛ لا تستخدم بيانات طبية حقيقية.

## 4. تشغيل تطبيق Flutter على الكمبيوتر

```powershell
cd apps/clinic_app
flutter create --platforms=windows,android,ios .
flutter pub get
flutter run -d windows
```

حدد هاتف Android متصلًا أو محاكيًا للتجربة عليه. بناء نسخة iOS يتطلب جهاز macOS وأدوات Apple.

## 5. مهم جدًا

- التطبيق يدعم الاتصال بخادم API، لكن مختبر SQLite/PowerSync المحلي لا يزامن ملفات المرضى مع الخادم ولا يمثل ملفًا طبيًا معتمدًا.
- نسخ قواعد البيانات التجريبية غير مشفرة، ولذلك يجب عدم إدخال أسماء أو صور مرضى حقيقيين.
- لا تنشر خادم التجربة على الإنترنت قبل مراجعة الأمان وإضافة الهجرات والتشفير والمراقبة.
- تبادل الملفات بين العيادات لا يزال غير مفعل حتى نستكمل موافقة المريض والمتطلبات القانونية والضوابط التقنية.
- أي خطأ يُفتح له Issue في GitHub دون وضع معلومات شخصية لمرضى.

## 6. أين أتابع التطوير؟

- راجع طلبات الدمج الحديثة وGitHub Actions لمعرفة آخر الملفات وفحوص CI.
- راجع docs/ROADMAP.md ومهام Issues لتحديد المطلوب قبل إصدار قابل للاستخدام في عيادة فعلية.
