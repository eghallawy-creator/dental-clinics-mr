# Device, platform and signature review — 2026-11-22

Synthetic verification only. This review does not certify clinical production readiness.

## Corrected authorization flaw

The previous offline lease used HS256 with the installation proof secret. Because
the client knows that secret, it could create its own lease with arbitrary expiry,
clinic or role. Renewal proofs still use HMAC-SHA256, but authorization leases now
use RS256 with a separate server-only RSA private key (2048 bits minimum).

Configure `DENTAL_OFFLINE_LEASE_RSA_PRIVATE_KEY_PATH` with an owner-only mounted
private-key file, and `DENTAL_OFFLINE_LEASE_KEY_ID` with its versioned key ID.
Provision the corresponding **public** RSA JWK into the signed Flutter build using
`OFFLINE_LEASE_PUBLIC_JWK`. The JWK contains `kty=RSA`, `alg=RS256`, `use=sig`,
`kid`, `n` and `e`; never include RSA private parameters. Provision the pin through
a trusted release channel. A key delivered by the same unauthenticated response
as a token cannot establish its trust. Missing signer or public pin fails closed.
Clients must re-enroll/renew after upgrading; old HS256 leases are rejected.

Device registration is serializable to enforce the five-active-device limit under
concurrent requests. The same device ID cannot be re-enrolled after revocation,
or taken over by a different user. A proof binds clinic, actor, device, timestamp
and nonce; a consumed timestamp cannot mint another lease. Version concurrency
prevents lease/revocation races from silently overwriting the device state.
The development HTTP exception requires the actual socket address to be loopback;
an attacker-controlled `Host: localhost` alone is insufficient.

## Encryption-key rotation

Existing v1 deployments can retain `DENTAL_DEVICE_SECRET_ENCRYPTION_KEY` during
transition. Versioned keys are read from
`DENTAL_DEVICE_SECRET_ENCRYPTION_KEYS__v1`, `__v2`, etc. Set
`DENTAL_DEVICE_SECRET_ENCRYPTION_ACTIVE_VERSION=v2` to encrypt newly registered
devices using v2 while retaining v1 to decrypt old envelopes. The AES-GCM
associated data binds key version, clinic and device; envelope transplantation
or tampering is rejected. Back up keys separately in a controlled secret store.

An authenticated registration refresh rewraps that device under the active key.
Changing the active key does not immediately re-encrypt other existing envelopes. Keep old versions
until every existing envelope and retained backup has been rewrapped or retired
under an approved procedure. A bulk rewrap job and hardware-backed production
key management are still outstanding. Removing an old key early makes its
devices unavailable; the application does not silently replace the key.

## Platform, subscriptions and RLS HMAC

Platform requests require the separate `platform_admin` role, reserved zero
tenant and `scope=platform`, with online active-account validation. Platform APIs
return directory/subscription metadata and aggregate staff counts, not patient
records. Subscription prices are MRU snapshots; cancellation preserves existing
staff and medical access and reduces the capacity for new staff. Identical PUT
assignment retries preserve the existing subscription ID/history/audit event.
Subscription payment collection, expiry processing and a complete commercial
entitlement policy remain outstanding and require an explicit product decision.

RLS context HMAC binds both clinic ID and an allowed role; the platform role and
reserved tenant must be used together. Transaction-local settings disappear on
commit/rollback, and PostgreSQL verifies the signature with a protected secret.
The HMAC root key is an application/server secret, never a client key. Rotate it
with coordinated application/database secret deployment; rolling key rotation
with overlapping key IDs is not yet implemented.

## Remaining operational limits

An offline device cannot receive immediate remote revocation. A lease issued
before revocation remains valid until expiry (maximum twelve hours); existing
PowerSync download credentials last up to five minutes. Device revocation blocks
new leases, sync tokens and uploads, but does not revoke an independently issued
staff API JWT. Staff deactivation or clinic suspension blocks online requests.
Rooted-device tampering and wall-clock rollback need device-specific controls;
the signed lease alone cannot provide a trusted offline clock. Full penetration
testing, real-device secure-storage tests, MFA and recovery remain release gates.

## العربية / Français

أُصلح توقيع تصاريح العمل دون اتصال: المفتاح الخاص يبقى على الخادم، ويثبت
التطبيق المفتاح العام ضمن إصدار موثوق. إلغاء الجهاز يمنع التجديد والمزامنة؛
وقد يبقى التصريح السابق صالحًا دون اتصال حتى انتهاء اثنتي عشرة ساعة.
الدفع، معالجة انتهاء الاشتراك، وتدوير مفاتيح الإنتاج ما زالت تحتاج استكمالًا.

Les autorisations hors ligne utilisent désormais une clé privée conservée sur le
serveur et une clé publique épinglée dans une version fiable de l'application.
La révocation empêche le renouvellement et la synchronisation. Un permis déjà
émis reste valable hors ligne jusqu'à son expiration, au maximum douze heures.
Le paiement, le traitement des abonnements expirés et la rotation des clés de
production restent à finaliser.
