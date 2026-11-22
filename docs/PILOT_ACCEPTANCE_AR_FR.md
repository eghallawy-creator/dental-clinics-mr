# قبول العيادات التجريبية / Recette des cabinets pilotes

حالة الوثيقة: بروتوكول جاهز للتنفيذ، وليس محضر قبول. لا يوجد توقيع طبيب أو عيادة على هذه النسخة.

Statut : protocole à exécuter, sans validation clinique signée. Utiliser uniquement des données fictives jusqu'à la levée des prérequis de sécurité et juridiques.

## التحضير / Préparation

سجّل نسخة التطبيق وSHA للخادم، الجهاز ونظامه، اللغة، الطبيب المسؤول، والنتائج الفعلية. أنشئ عيادتين تجريبيتين A وB وحسابًا لكل دور. يمنع استخدام هويات مرضى أو صور طبية حقيقية في الملاحظات ولقطات الشاشة وتقارير الأعطال.

Consigner la version, le SHA, l'appareil, le système, la langue, le praticien et les résultats. Préparer deux cabinets fictifs et les rôles propriétaire, dentiste, assistant, accueil et comptable.

| السيناريو / Scénario | معيار القبول / Résultat attendu |
|---|---|
| دخول بالعربية والفرنسية / Connexion AR-FR | اتجاه الكتابة والرسائل صحيحان؛ الخطأ لا يكشف وجود حساب / Direction et erreurs cohérentes |
| مريض وفحص أسنان FDI / Patient et schéma FDI | الطبيب يؤكد ترقيم الأسنان، الحقول وسلامة حفظ الملاحظات / Validation du praticien |
| الصلاحيات / Autorisations | موظف الاستقبال والمحاسب لا يقرآن الملاحظات السريرية؛ مدير المنصة لا يقرأ المرضى / Cloisonnement par rôle |
| عزل العيادات / Isolation | طلبات A بمعرّفات B لا تعيد بيانات ولا تعدلها / Aucun accès croisé |
| موعد وكرسي وطبيب / Rendez-vous | رفض التعارض؛ تسجيل الوصول والمغادرة والإلغاء حسب الحالة / Transitions et conflits corrects |
| انتظار / Liste d'attente | لا تضيع الحالة عند تحديث الشاشة أو إعادة الطلب / État persistant et reprise sûre |
| فاتورة ودفع وإيصال / Facturation | MRU بدقة منزلتين؛ إعادة نفس العملية لا تضاعف المبلغ؛ الإيصال ثابت / Montants et reprise idempotente |
| استرجاع دفع / Remboursement | السبب إلزامي، لا تجاوز للمبلغ المدفوع، وسجل لا يُمحى / Justification et traçabilité |
| جهاز مفقود / Appareil perdu | إلغاء الجهاز يمنع تجديد التصريح والمزامنة؛ توثيق حد التصريح الموجود / Révocation et limite du bail existant |
| شبكة ضعيفة / Réseau instable | لا نجاح وهمي؛ العمليات المتعارضة تظهر للمستخدم وتحتاج قرارًا / Conflits visibles, sans écrasement silencieux |
| ملف طبي / Pièce jointe | فحص الفيروسات قبل الإتاحة؛ فشل الفاحص يمنع النشر؛ لا رابط عام / Analyse obligatoire, accès privé |
| نسخ واستعادة / Sauvegarde-restauration | قاعدة البيانات والملفات لنفس نقطة القطع؛ تحقق التجزئات وإعادة اختبار العزل / Cohérence et vérification |
| Android وiPhone فعليان / Appareils physiques | تثبيت إصدار موقّع، حفظ آمن للجلسة، خروج، إعادة تشغيل، تغيير الدور / Preuves par appareil |

## سجل النتائج / Procès-verbal

لكل سيناريو: `ID — version/SHA — appareil — langue — attendu — observé — preuve sans données personnelles — anomalie — responsable — date du nouvel essai`.

قرار العيادة: غير منفذ / مرفوض / مقبول مع تحفظات / مقبول. لا تعني الاختبارات الآلية موافقة طبيب. لا تبدأ تجربة ببيانات حقيقية حتى توقيع المسؤول السريري، وإكمال مراجعة الخصوصية، والتحقق من الاستعادة، وموافقة مالك المشروع على الإصدار.

Décision : non exécuté / refusé / accepté avec réserves / accepté. Les tests automatisés ne constituent pas une validation médicale. Les signatures et preuves restent à recueillir auprès des personnes concernées.
