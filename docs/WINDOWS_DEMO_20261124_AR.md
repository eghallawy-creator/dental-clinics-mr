# تشغيل Dental Clinics MR على Windows — عرض 24 نوفمبر 2026

> **نسخة أصلية Flutter للكمبيوتر وليست موقعًا أو PWA أو Vercel.**
> هذه تعليمات لبناء وتشغيل نموذج هندسي على جهاز Windows 10/11 باستخدام سجلات FAKE مولّدة. وجود الخطوات والسكربتات لا يعني أن EXE تم بناؤه أو اختباره على جهاز فعلي. لا تُدخل أسماء أو صورًا أو بيانات مرضى حقيقيين قبل اعتماد الأمان والنسخ الاحتياطي والاستعادة.

## ما الموجود فعليًا في هذه النسخة؟

- واجهة Flutter الأصلية بالعربية، شاشة تسجيل الدخول، وواجهات المرضى والمواعيد والفواتير والعيادات والعمليات العلاجية المتصلة بالخادم عند توافره.
- من **شاشة الدخول قبل تسجيل أي حساب**: زر `تجربة التخزين دون إنترنت — بيانات FAKE` يفتح مختبر Drift/SQLite وPowerSync محليًا، دون API.
- اختبارات منفصلة لصلاحيات التخزين الآمن على Windows، وواجهة Flutter. بعض الوحدات السريرية والمالية المتقدمة ما زالت في PRs أخرى وليست كلها مدمجة في هذا الفرع.
- لا يشغّل هذا السكربت خادم PostgreSQL أو خدمة مزامنة حقيقية؛ التسجيل في العيادة والفواتير الحية يتطلب Backend آمنًا منفصلًا.

## المتطلبات المسبقة على جهاز Windows

1. **GitHub**: سجل دخولك إلى الحساب الذي يملك حق قراءة المستودع الخاص `eghallawy-creator/dental-clinics-mr`.
2. **كود الفرع الصحيح**: افتح [فرع PR #47](https://github.com/eghallawy-creator/dental-clinics-mr/tree/feat/mobile-release-completion-20261122)، واختر **Code → Download ZIP** ثم فك الضغط في مجلد عادي، أو نفّذ `git clone` ثم `git checkout feat/mobile-release-completion-20261122`. لا تنزّل `main` بالخطأ؛ فملفات التشغيل بنقرة واحدة موجودة في فرع PR #47.
3. ثبّت **Flutter SDK** وأضف `flutter/bin` إلى متغير `PATH`، وثبّت **Visual Studio** مع **Desktop development with C++** (Visual Studio Code وحده لا يكفي). شغّل `flutter doctor -v`، وأصلح قسم **Visual Studio - develop Windows apps** حتى يصبح جاهزًا.
4. فعّل **Developer Mode** في Windows إذا طلبت أدوات Flutter ذلك أثناء استخدام الإضافات ذات الروابط الرمزية (symlinks). تحتاج اتصالًا بالإنترنت لتحميل الحزم في أول بناء.
5. Python 3 اختياري لتخصيص اسم ملف EXE وموارد النافذة؛ إن لم يتوفر، يبقى اسم المشروع الافتراضي الذي يولده Flutter، ولا نخلط هذا مع جاهزية المنتج.

مراجع رسمية:
- Flutter Windows setup: https://docs.flutter.dev/platform-integration/windows/setup
- Flutter Windows build: https://docs.flutter.dev/platform-integration/windows/building
- Flutter Windows deployment: https://docs.flutter.dev/deployment/windows

## تجربة التطبيق مباشرة — دون GitHub Actions

في **المجلد الأعلى للمشروع** انقر مرتين على:

`START-WINDOWS-DEMO.cmd`

أو افتح PowerShell فيه وشغّل:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\windows-local-demo.ps1 -Mode run
```

السكربت يقوم بتهيئة Windows runner من كود Flutter الموجود، ويحاول ضبط العلامة التجارية (إذا توفر Python)، ويجلب dependencies ثم ينفّذ `flutter run -d windows`. لا يفترض وجود API عام. إذا لم تعمل أدوات التطوير سيظهر الخطأ؛ لا توجد نتيجة بناء مزعومة.

## كيف تعرضه أمام اللجنة؟

1. افتح شاشة البداية العربية، وأظهر واجهة التطبيق الحقيقي.
2. اختر **تجربة التخزين دون إنترنت — بيانات FAKE**.
3. أضف سجلًا افتراضيًا، ثم تأكد من ظهوره. أعد فتح التطبيق وتحقق من بقاء السجل في بيئة الاختبار.
4. جرّب حدث PowerSync الاصطناعي المحلي ومخزن مفتاح الجهاز الاختباري، إذا دعمه الجهاز.
5. اشرح وحدات المرضى والمواعيد والعلاج والفواتير المخطط لها، وميّز بين المتصل بالخادم والمتاح محليًا. لا تَعِد بوجود مزامنة عيادات متحققة أو نشر سريري.

## بناء حزمة Windows أصلية قابلة للنقل

انقر مرتين على `BUILD-WINDOWS-DEMO.cmd` من نفس الفرع، أو:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\scripts\windows-local-demo.ps1 -Mode package
```

يعالج السكربت: `flutter analyze --fatal-infos`، اختبار Flutter، اختبار secure storage على Windows، بناء `flutter build windows --release`، ثم يتحقق من وجود محرّك Flutter وملفات البيانات، ويحزم **كل** مجلد `Release` بما فيه `.exe` و`.dll` ومجلد `data`، ويفحص محتويات ZIP ويحفظ checksum `SHA-256`. يحافظ على الحزم السابقة ولا يستبدلها بصمت.

إذا نجحت كل المراحل، تكون الحزمة في:

`apps\clinic_app\build\windows-qa\DentalClinicsMR-Windows-x64-UNSIGNED-FAKE-ONLY-<التاريخ-والوقت>.zip`

**مهم:** هذا المسار هو ناتج *مشروط بنجاح البناء*، وليس رابط تنزيل جاهز الآن. الحزمة غير موقعة وغير معتمدة كمنتج طبي أو Installer، ويجب اختبارها على جهاز Windows نظيف قبل مشاركتها.

## لماذا لا يعمل GitHub Actions حاليًا؟

وثّق PR #72 في `docs/VERIFICATION_RESULTS_20261122.json` رسالة رفض التشغيل:
`The job was not started because recent account payments have failed or your spending limit needs to be increased.`

هذا يعني أن الخطوة التي تتطلب حسابك هي فحص **GitHub Settings → Billing & licensing** ثم **Actions usage/budgets/payment status** وتعديل المشكلة وفق إشعار GitHub. لا نرفع حد إنفاق بموافقة عامة، ولا نجعل مستودع البيانات الطبية عامًا. هذا لا يمنع البناء المحلي على Windows إذا كانت أدواته مثبتة.

## شروط إتاحة بيانات مرضى حقيقية

- عزل كل عيادة في PostgreSQL على مستوى قواعد RLS الفعلية، وسياسات الأدوار ونطاق المعاملات، مع اختبارات cross-tenant مستقلة ونجاح مسار قاعدة البيانات على إصدار الإنتاج.
- تشفير آمن على الجهاز وتشفير النقل والخادم، ونسخ احتياطي خارج الموقع واستعادة فعلية ومفاتيح يمكن استردادها.
- تدقيق أمني مستقل وسياسة خصوصية وامتثال لموريتانيا، وقبول سريري وتشغيلي؛ الفصل بين عيادتين يجب إثباته بسجلات تجريبية من عيادتين، وليس الاستدلال من اختلاف الواجهات.
- **لا تُدخل بيانات مرضى حقيقية في هذه النسخة قبل اجتياز هذه الشروط.**

## متى تُعد المهمة منجزة؟

`flutter run -d windows` يعمل على الجهاز الفعلي، وتنجح اختبارات Windows، ويُبنى EXE مع DLLs، ثم تُفتح الحزمة على جهاز Windows آخر؛ عندئذ نقول «نسخة عرض Windows اختُبرت». أما «8/8 معتمدة للإنتاج» فلها متطلبات أخرى في Issue #70: https://github.com/eghallawy-creator/dental-clinics-mr/issues/70
