# Paired PostgreSQL and object restore

The isolated acceptance drill creates one synthetic PostgreSQL attachment row and
one generated object. It freezes this fixture (there are no concurrent writers),
takes an encrypted pgBackRest full backup, and writes that **exact backup label**
and the object's SHA-256 into a manifest inside an encrypted Restic snapshot.
Restore selects the exact Restic snapshot ID, reads its manifest, restores the
specified pgBackRest label into a separate cluster, and checks that the recovered
database metadata, manifest and object bytes all agree. A command returning zero
without these assertions is not treated as a successful drill.

Run using Docker, with no mounted application directories or network access:

```bash
DENTAL_BACKUP_DRILL_CONFIRM=SYNTHETIC_ONLY bash scripts/drill_consistent_backup.sh
```

On a constrained development host, install PostgreSQL 17, pgBackRest 2.60.1 and
Restic 0.20.0 and put their binaries in PATH. Run as an unprivileged OS user:

```bash
DENTAL_BACKUP_DRILL_RUNTIME=native DENTAL_BACKUP_DRILL_CONFIRM=SYNTHETIC_ONLY \
  bash scripts/drill_consistent_backup.sh
```

The native variant creates temporary clusters with local Unix sockets and ports
55431/55432, disables TCP listeners, and deletes only its own temporary directory.
It never connects to the application database or reads application object files.
The fixture encryption keys are random per run and deleted after the drill.
GitHub Actions uploads the synthetic result metadata with 14-day retention.

## Production consistency contract — still requires deployment implementation

1. Drain every API, background worker and synchronization writer. Acquire an
   exclusive maintenance fence that every writer enforces. Merely stopping one
   web process or taking a PostgreSQL advisory lock is insufficient.
2. While the fence remains active, finish the object export, record each referenced
   object key/hash, complete the database backup, and put its exact pgBackRest
   label in the export manifest. Back up the export plus manifest with Restic.
3. Record the resulting Restic snapshot ID in an independently protected backup
   catalog. Resume writes only after the paired snapshot is complete or the
   attempt has failed. Alert if the maintenance fence cannot be released safely.
4. Restore into an isolated host from those exact identifiers. Verify DB-to-object
   hashes, clinic isolation, key recovery and application checks before cutover.

The current API has **no coordinated production maintenance fence or object-export
worker**. Consequently, this drill proves the recovery mechanism for an immutable
fixture; it does not prove consistency for live clinical writes. PostgreSQL PITR
alone cannot reconstruct external objects that were never captured in the paired
file backup. Restoring each repository's independent `latest` is unsafe.

An off-host provider, separate account, tested key custody, immutability,
retention/legal hold, schedules, alerts and agreed RPO/RTO remain deployment gates.
The native drill executed on 2026-11-22 with PostgreSQL 17.12, pgBackRest 2.60.1
and Restic 0.20.0 and passed DB/object hash comparison after both restores.
The Docker packaging and remote S3 variants require their own execution evidence.

## العربية

نجحت تجربة محلية معزولة لاستعادة PostgreSQL والملف الاصطناعي من نسختين
مشفرتين مرتبطتين ببيان يحوي معرّف النسخة وبصمة الملف. لا تستخدم التجربة بيانات
مرضى. يبقى ربط إيقاف جميع عمليات الكتابة وتصدير ملفات SeaweedFS في الإنتاج
واختبار النسخ الخارجي وإدارة المفاتيح متطلبات غير مكتملة؛ لا تُستعاد أحدث نسخة
من كل مستودع بصورة مستقلة.

## Français

La répétition locale isolée restaure une base et un fichier synthétiques depuis
deux sauvegardes chiffrées liées par un manifeste, puis vérifie leurs empreintes.
Le gel coordonné de tous les producteurs, l'export SeaweedFS de production, le
dépôt indépendant hors site et la gestion des clés restent à déployer et tester.
