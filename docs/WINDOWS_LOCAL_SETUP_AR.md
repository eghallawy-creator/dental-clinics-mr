# تشغيل Dental Clinics MR على Windows — بيئة محلية اصطناعية

> **تنبيه سلامة:** هذه بيئة Development لاختبار البرمجيات فقط. لا تدخل أسماء مرضى حقيقيين أو تشخيصات أو صور أشعة أو ملفات طبية. وجود PostgreSQL وAPI يعملين لا يعني اعتماد النظام سريريًا.

## ما الذي توفره هذه الحزمة؟

- تطبيق Flutter أصلي لـ Windows x64، وليس موقعًا أو PWA.
- PostgreSQL 17 محليًا داخل Docker.
- ترحيل EF Core للبنية الأساسية، ثم تهيئة مفتاح RLS، ثم ترحيل العزل.
- إنشاء حساب مالك واحد لعيادة اصطناعية.
- API محلي على `http://127.0.0.1:5000`.
- قاعدة البيانات على `127.0.0.1:5432` فقط؛ لا تُنشر المنافذ على الشبكة.
- بناء ZIP محمول وملف Inno Setup EXE غير موقّع.

**حدود مهمة:** ملف Setup يثبت تطبيق Windows فقط؛ لا يضم PostgreSQL أو API. استخدم مشغّل `START-LOCAL-CLINIC.cmd` لتشغيل الخادم وقاعدة البيانات محليًا. تُهيّأ مفاتيح RSA وعنوان خدمة PowerSync في API لاختبارات التوكن والرفع الاصطناعي، لكن حاوية PowerSync السريرية لا تبدأ افتراضيًا؛ لذلك لا يفعّل التطبيق المزامنة دون اتصال تلقائيًا. تفعيلها يتطلب إعداد خدمة PowerSync المنفصلة وربطها صراحةً بالتطبيق. تخزين الملفات الطبية الخارجي معطّل في هذه البيئة (`MedicalStorage__Enabled=false`)، والنسخ الاحتياطي خارج الجهاز غير مفعّل تلقائيًا.

## المتطلبات

1. Windows 10 (build 17763 أو أحدث) أو Windows 11، بنظام x64.
2. Docker Desktop مع Docker Compose v2 وWSL 2.
3. Flutter 3.50.1 أو الإصدار المثبّت في workflow.
4. Visual Studio 2022 مع workload **Desktop development with C++** لبناء Windows.
5. Inno Setup 6 لإنشاء ملف Setup EXE.
6. اتصال إنترنت أول مرة لتنزيل صور Docker واعتماديات Flutter وInno Setup.

## التشغيل لأول مرة

1. فك ضغط المستودع أو استنسخه من فرع `integration/clinic-release-completion-20261123`.
2. شغّل `INIT-LOCAL-ENV.cmd` مرة واحدة. ينشئ ملف `.env` محليًا بكلمات مرور ومفاتيح عشوائية؛ لا ترفعه إلى GitHub ولا ترسله لأحد.
3. شغّل `START-LOCAL-CLINIC.cmd`.
4. ينتظر السكربت اكتمال الخطوات التالية بالترتيب:
   - PostgreSQL يصبح جاهزًا.
   - `InitialSchema` ينشئ البنية الأساسية.
   - `provision-rls-secret.sh` يضع مفتاح HMAC في جدول الأسرار المحمي، ويرفض تدوير مفتاح موجود تلقائيًا.
   - `EnableIsolation` يفعّل FORCE RLS والسياسات.
   - بقية EF migrations تُطبّق، ومنها منع تكرار إنشاء جلسة الأسنان.
   - إنشاء حساب مالك اصطناعي ثم فحص `/health/ready`.
   - تشغيل تطبيق Flutter الأصلي.
5. بيانات دخول المالك التجريبي موجودة محليًا في `.env` تحت `DENTAL_BOOTSTRAP_EMAIL` و`DENTAL_BOOTSTRAP_PASSWORD`. لا تُرسل محتويات `.env` في المحادثات أو الصور.

روابط فحص محلية:
- Liveness: `http://127.0.0.1:5000/health`
- Readiness مع فحص اتصال PostgreSQL: `http://127.0.0.1:5000/health/ready`

## أوامر الإدارة

| الأمر | الوظيفة |
|---|---|
| `INIT-LOCAL-ENV.cmd` | إنشاء أسرار محلية جديدة إذا لم يوجد `.env` |
| `START-LOCAL-CLINIC.cmd` | تشغيل PostgreSQL والترحيلات وAPI ثم تطبيق Windows |
| `CHECK-LOCAL-CLINIC.cmd` | فحص API وحالة الحاويات |
| `STOP-LOCAL-CLINIC.cmd` | إيقاف الخدمات مع الاحتفاظ ببيانات Docker volume |
| `START-WINDOWS-DEMO.cmd` | تشغيل واجهة Windows فقط، دون تشغيل الخادم |
| `BUILD-WINDOWS-DEMO.cmd` | اختبار وبناء ZIP وSetup EXE غير موقّع |

لا تستخدم `docker compose down -v` على قاعدة بيانات تحتوي على أي شيء تريد الاحتفاظ به؛ الخيار `-v` يحذف الـ volume.

## إنشاء ملف تثبيت Windows

من جذر المستودع شغّل `BUILD-WINDOWS-DEMO.cmd` بعد تثبيت Flutter وVisual Studio وInno Setup 6.

المخرجات المتوقعة بعد نجاح البناء الفعلي:
- `apps/clinic_app/build/windows/installer/DentalClinicsMR-Setup-x64-UNSIGNED.exe`
- ملف SHA-256 بجانبه.
- ZIP محمول وملف SHA-256.

الـ Setup **غير موقّع**؛ قد يعرض Windows SmartScreen تحذيرًا. التوقيع الموثوق يتطلب شهادة Code Signing يملكها صاحب المشروع ويوافق على استخدامها. لم تُنشأ هنا شهادة ولم تُستخدم أسرار توقيع.

## حدود الأمان والتشغيل

- HTTP مسموح هنا فقط لأن API يعمل في Development ومربوط بعنوان loopback. لا تغيّر الربط إلى `0.0.0.0` ولا تفتح المنافذ على الإنترنت.
- هذه الحزمة لا تنشئ خادم إنتاج Linux أو نطاقًا أو TLS عامًا.
- لا توجد وجهة S3 خارجية أو مفاتيح OpenBao إنتاجية مهيأة.
- خدمة فحص ClamAV وتخزين الملفات الطبية الخارجي معطّلان في Compose المحلي.
- وحدات قاعدة البيانات المشفرة والمزامنة موجودة في المستودع كأعمال هندسية، لكن واجهة العيادة لم تُقبل بعد كرحلة Offline سريرية كاملة؛ لا تعتبر وجود SQLite/PowerSync classes دليلًا على مزامنة كل المجالات.
- أدلة النسخ والاستعادة المحلية لا تثبت استعادة موقع خارجي مستقل ولا RPO/RTO معتمدًا.
- لا تستخدم بيانات حقيقية قبل اختبار مستقل لعزل RLS، مفاتيح الأجهزة، المزامنة، الاستعادة، الخصوصية، وقبول الأطباء.

## عند فشل التشغيل

من جذر المشروع:

```powershell
docker compose --env-file .env -f infra/compose.yaml ps
docker compose --env-file .env -f infra/compose.yaml logs --tail 150
```

إذا كان مجلد PostgreSQL موجودًا من تشغيل قديم، فلن يعيد Docker تنفيذ ملفات `/docker-entrypoint-initdb.d` تلقائيًا. لا تحذف الـ volume لمعالجة ذلك؛ افحص حالة قاعدة البيانات وترحيلاتها أولًا.
