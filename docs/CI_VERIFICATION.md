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

## نتيجة التنفيذ المحلي / Résultats locaux du 22 novembre 2026

| المسار / Suite | النتيجة / Résultat | الدليل / Preuve |
|---|---|---|
| Backend unit tests | 123 ناجحًا، 0 متجاوز / 123 réussis, aucun ignoré | `artifacts/unit/unit.trx`؛ تم التحقق من السجلات والعدادات / compteurs et résultats vérifiés |
| EF PostgreSQL integration | 1 ناجح، 0 متجاوز / 1 réussi, aucun ignoré | `artifacts/postgres/postgres.trx`؛ PostgreSQL 17.12 أصلي في قاعدة مؤقتة منفصلة / serveur natif, base temporaire dédiée |
| API, platform, devices, authorization | 209 علامة تحقق ناجحة / 209 validations | `artifacts/api-smoke/smoke_api.txt` |
| Billing, refunds, queue, waitlist | 60 علامة تحقق ناجحة / 60 validations | `artifacts/api-smoke/smoke_business.txt` |
| Sync upload API | 5 مجموعات تحقق ناجحة / 5 groupes de validations | `artifacts/api-smoke/smoke_sync.txt`؛ لا تشمل خدمة النسخ عن بعد / hors réplication distante |
| Production transport | حالتان ناجحتان / 2 scénarios réussis | `artifacts/transport/`؛ HTTPS ورفض انتحال proxy و`no-store` / HTTPS, confiance proxy explicite et absence de cache |
| Direct PostgreSQL RLS | 24 علامة تحقق ناجحة، 23 جدولًا و46 سياسة / 24 validations, 23 tables et 46 politiques | `artifacts/direct-rls.txt`؛ قراءات وكتابات وأدوار وقيود فعلية / lectures, écritures, rôles et contraintes réels |
| EF migration lifecycle | ترقية وتراجع وإعادة ترقية ناجحة / montée, retour arrière et réapplication réussis | `scripts/drill_migrations.sh`؛ يحافظ تراجع سياسات الأمان على المنع الافتراضي / rétrogradation avec accès applicatif révoqué |

أُصلحت أثناء التنفيذ ثلاثة أعطال فعلية: توفير مسؤول المنصة كان يحاول الكتابة باستخدام دور تشغيل يملك القراءة فقط؛ مسار اختيار مرضى الفوترة فُقد عند استخراج نقاط النهاية؛ ونقل ملكية دوال SECURITY DEFINER أزال صلاحية تنفيذ الدور المخصص للترحيلات. أُعيد تشغيل مجموعات HTTP بعد الإصلاحات على قاعدة اصطناعية أعيد إنشاؤها باستخدام ترحيلات EF، وتُختبر صلاحيات الدور المخصص للترحيلات في تمرين الترقية والتراجع.

Trois défauts réels ont été corrigés : le provisionnement de l'administrateur utilisait le rôle applicatif limité à la lecture de cette table; la route du sélecteur de patients de facturation avait été perdue; le transfert de propriété des fonctions SECURITY DEFINER supprimait une permission du rôle de migration. Les suites HTTP ont été relancées après correction sur une base synthétique recréée par les migrations EF. Le cycle de migration vérifie aussi les permissions du rôle de migration.

لم يُشغَّل مسار Testcontainers نفسه محليًا؛ جرى تشغيل الاختبار ذاته عبر خيار PostgreSQL الأصلي. ولم تبدأ أي وظائف GitHub مستضافة بسبب عائق الفوترة الموثق أعلاه. هذه النتائج تخص الشيفرة الاصطناعية والمسارات المذكورة، ولا تشمل أجهزة Android/iOS فعلية أو توقيع المتاجر أو اختبارات قبول سريرية.

Le chemin Testcontainers lui-même n'a pas été exécuté localement; le même test a tourné via PostgreSQL natif. Aucun runner GitHub hébergé n'a démarré, en raison du blocage de facturation décrit plus haut. Ces résultats n'incluent pas les appareils Android/iOS physiques, la signature de publication ni la recette clinique.

## Current draft verification

Draft PR [#72](https://github.com/eghallawy-creator/dental-clinics-mr/pull/72) was pushed and checked. At source commit `95b994874b398ba49b25798ac4ae3acc88a7c8ff`, hosted [unit job 137320169244](https://github.com/eghallawy-creator/dental-clinics-mr/actions/runs/45058900238/job/137320169244) failed before execution: `runner_id=0`, `steps=[]`. Its check annotation explicitly says recent account payments failed or the spending limit needs to be increased. Local passing suites do not clear that account-level blocker. No hosted run is reported as passing.
