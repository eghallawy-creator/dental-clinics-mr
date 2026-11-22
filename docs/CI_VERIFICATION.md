# CI — التحقق / Vérification

## عائق GitHub Actions / Blocage GitHub Actions

في 22 نوفمبر 2026 رفض GitHub تخصيص أي runner قبل بدء الخطوات، بالرسالة التالية:

> The job was not started because recent account payments have failed or your spending limit needs to be increased. Please check the 'Billing & plans' section in your settings

الدليل: [Backend CI run 45029651585 / job 137230196484](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45029651585/job/137230196484). أعادت API قيمة `runner_id=0` وقائمة `steps=[]`، وأكد تعليق الفحص سبب الفوترة. يتطلب رفع الحجب إجراءً من مالك الحساب عبر [Billing & plans](https://github.com/settings/billing). تعديل YAML لا يسدد الفواتير ولا يزيد حد الإنفاق، ولم تُغيّر أي إعدادات فوترة.

Le 22 novembre 2026, GitHub a refusé de démarrer les jobs avant toute étape, pour paiement en échec ou plafond de dépenses. Le propriétaire doit résoudre le problème dans [Billing & plans](https://github.com/settings/billing), puis relancer les workflows. Une compilation locale réussie ne prouve pas qu'un runner GitHub a exécuté le workflow.

## أدلة التنفيذ / Preuves d'exécution

`backend-ci.yml` يبني مشروع الاختبارات مع API، ثم يشغّل مجموعتين منفصلتين: اختبارات الوحدة وPostgreSQL الفعلي في Testcontainers. تحتفظ كل مجموعة بنتائج TRX لمدة 14 يومًا. يفشل `scripts/check_test_results.py` عند غياب الملف أو عدم تشغيل اختبارات أو تجاوز اختبار أو فشل نتيجة؛ لا يُعتبر تقرير فارغ نجاحًا.

`backend-ci.yml` construit l'API et les tests, puis exécute séparément les tests unitaires et les tests PostgreSQL avec Testcontainers. Les fichiers TRX sont conservés pendant 14 jours. Un rapport absent ou vide, un test ignoré ou un échec bloque la validation.

Local equivalent / التنفيذ المحلي:

```sh
dotnet restore backend/Dental.Api.Tests/Dental.Api.Tests.csproj
dotnet build backend/Dental.Api.Tests/Dental.Api.Tests.csproj -c Release --no-restore
dotnet test backend/Dental.Api.Tests/Dental.Api.Tests.csproj -c Release --no-build --no-restore --filter 'Category!=Docker' --logger 'trx;LogFileName=unit.trx' --results-directory artifacts/unit
python3 scripts/check_test_results.py artifacts/unit/unit.trx
dotnet test backend/Dental.Api.Tests/Dental.Api.Tests.csproj -c Release --no-build --no-restore --filter 'Category=Docker' --logger 'trx;LogFileName=postgres.trx' --results-directory artifacts/postgres
python3 scripts/check_test_results.py artifacts/postgres/postgres.trx
```

تتطلب المجموعة الثانية Docker متاحًا. جميع البيانات للاختبار اصطناعية. اختبارات عزل HTTP وRLS المباشر تقع في `api-smoke.yml`، ولا تحل محل اختبار اختراق مستقل أو قبول سريري.

La seconde suite exige Docker. Les données sont synthétiques. Les tests HTTP et RLS directs sont dans `api-smoke.yml`; ils ne remplacent ni un audit d'intrusion indépendant ni la recette clinique.

## حدود التحليل الساكن / Limites de l'analyse statique

تم تشغيل pgrls 0.57.1 فعليًا على PostgreSQL 17.12. لم يجد lint أخطاء بمستوى `error`، وأصدر 19 تحذيرًا. صنّف وضع `anon` عدد 18 من 23 جدولًا معزولًا و5 غير قابلة للإثبات. صنّف وضعا `cross-tenant` و`write` الجداول الـ23 «unverified» لأن دوال التحقق الموقعة بـHMAC تقع خارج حدود الإثبات المدعومة. أعاد وضعا `escalation` و`reachability` صفر عناصر مرشحة؛ هذا ليس إثبات اختبار 23 جدولًا. خروج الأداة بالرمز صفر لا يعني اكتمال تدقيق الأمان. ملفات JSON وSARIF متاحة كمرفقات، واختبارات SQL وHTTP المباشرة إلزامية بشكل مستقل.

pgrls 0.57.1 a réellement été exécuté contre PostgreSQL 17.12 : zéro erreur de lint et 19 avertissements. Le mode `anon` a prouvé 18 tables sur 23, avec 5 résultats non vérifiés. Les modes `cross-tenant` et `write` ont laissé les 23 tables non vérifiées : les fonctions personnalisées de validation HMAC dépassent leur fragment décidable. Les modes `escalation` et `reachability` n'ont trouvé aucun candidat. Le code de sortie zéro ne constitue pas un audit de sécurité complet; les tests SQL et HTTP restent des exigences indépendantes.

## PostgreSQL natif / PostgreSQL sans conteneur

يمكن تشغيل اختبار EF نفسه مقابل قاعدة اصطناعية فارغة ومخصصة عبر `DENTAL_TEST_POSTGRES_CONNECTION`. يجب أن يبدأ اسم القاعدة بـ`dental_test_`. ينشئ المشغّل قاعدة مؤقتة منفصلة ويحذفها بعد الاختبار. دون هذا المتغير يستخدم الاختبار Testcontainers افتراضيًا، كما في GitHub Actions. نجاح المسار المحلي لا يُقدَّم بوصفه تشغيلًا لـDocker أو لعمال GitHub.

Le même test EF accepte une base synthétique vide via `DENTAL_TEST_POSTGRES_CONNECTION`, dont le nom doit commencer par `dental_test_`. Sans cette variable, il utilise Testcontainers comme dans GitHub Actions. Un résultat local PostgreSQL ne prouve pas l'exécution de Docker ou d'un runner GitHub.
