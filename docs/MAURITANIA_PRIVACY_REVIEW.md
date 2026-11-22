# ملف المراجعة القانونية وحماية البيانات / Dossier de revue juridique

Prepared 2026-11-22. This is a review packet, not legal clearance. No authority or clinic has approved the application through this repository.

## Official references to review

- [APD: Loi 2017-020 relative à la protection des données à caractère personnel](https://www.apd.mr/fr/wp-content/uploads/2023/10/Loi-2017-020-sur-la-protection-des-donnees-a-caractere-personnel.pdf).
- [APD: régime de l'autorisation](https://www.apd.mr/fr/formalites-prealables/regime-de-lautorisation/).
- [APD: régime de l'autorisation sur avis de l'APD](https://www.apd.mr/fr/formalites-prealables/regime-de-lautorisation-sur-avis-de-lautorite-de-protection-des-donnees-a-caractere-personnel/).
- [APD: délibération 004/2025 modifiée concernant les transferts à l'étranger](https://www.apd.mr/المداولة-رقم-004-2025-تحدد-شروط-وقواعد-إجراءا/).

The official APD site distinguishes several procedures. A local legal reviewer must determine the applicable procedure for the precise private dental-care service, its hosting and any research or file interconnection. Do not infer that one generic consent form authorizes every processing operation or foreign backup.

## Decisions requiring written validation

| Question | Required record | Status |
|---|---|---|
| من مسؤول المعالجة ومن المعالج؟ / Responsable et sous-traitants | Named clinic/operator, contracts, responsibilities, contact | Unresolved |
| ما البيانات والغرض والأساس القانوني؟ / Données, finalités, base légale | Data inventory, care vs accounting vs optional research, minors/representatives | Unresolved |
| ما الإجراء المسبق المناسب لدى APD؟ / Formalités APD | Counsel opinion and actual filing/authorization evidence if applicable | Unresolved |
| أين توجد كل نسخة؟ / Localisation | Primary server, replicas, S3/SeaweedFS, backups, logs, support, mobile devices, providers/countries | Unresolved; no hosting chosen |
| هل يوجد تحويل للخارج؟ / Transferts internationaux | Review current APD transfer rules and record required measures/approvals | Unresolved |
| كيف يُعلَم المريض ويطلب حقوقه؟ / Information et droits | Reviewed Arabic/French notices and request-handling procedure | Draft required |
| ما مدة الحفظ؟ / Conservation | Clinical/accounting/legal hold periods validated locally; deletion and backup lifecycle | Unresolved; no invented default |
| كيف تعالج الحوادث؟ / Incidents | Named responder, escalation and applicable notification obligations/timelines | Unresolved |
| مشاركة ملف بين عيادتين؟ / Échange inter-cabinets | Specific approved framework, identity, purpose, consent/revocation and audit design | Disabled |

## Dossier technique à joindre

Provide architecture and data-flow diagrams; role matrix; RLS and penetration-test results; encryption/key-custody and rotation procedures; backup/restore evidence; subprocessor inventory; retention/deletion design; patient-rights workflow; and pilot protocol [PILOT_ACCEPTANCE_AR_FR.md](PILOT_ACCEPTANCE_AR_FR.md).

سلّم هذه الوثيقة لمحامٍ محلي مختص وللمسؤول السريري، واستكمل القرارات والأدلة الفعلية قبل استخدام بيانات مرضى. لا تُرسل البيانات الطبية أو المفاتيح إلى المستودع.
