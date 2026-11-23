import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/clinical_device_key_vault.dart';
import 'package:dental_clinic_mr/offline_lease.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/offline_lease_fixture.dart';

late OfflineLeaseFixture signingFixture;

class MemoryClinicalSecretStore implements ClinicalDeviceSecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

String encode(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');

Future<String> createLeaseToken({
  required String deviceId,
  required String userId,
  required String clinicId,
  required String role,
  required int issuedAt,
}) async {
  final payload = <String, Object?>{
    'iss': OfflineLeaseVerifier.issuer,
    'aud': OfflineLeaseVerifier.audience,
    'sub': userId,
    'clinic_id': clinicId,
    'device_id': deviceId,
    'role': role,
    'scope': 'clinical_offline:read',
    'offline_write': role == 'owner' || role == 'dentist' || role == 'reception'
        ? 'patients'
        : 'none',
    'iat': issuedAt,
    'exp': issuedAt + OfflineLeaseVerifier.maximumLifetimeSeconds,
    'jti': 'fake-offline-lease-jti',
  };
  return signingFixture.sign(payload);
}

void main() {
  setUpAll(() {
    signingFixture = OfflineLeaseFixture();
  });
  test(
    'offline lease verifies identity, device binding, role, scope and expiry',
    () async {
      const deviceId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2';
      const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
      const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
      final now = DateTime.now().toUtc();
      final issuedAt = now.millisecondsSinceEpoch ~/ 1000;
      final token = await createLeaseToken(
        deviceId: deviceId,
        userId: userId,
        clinicId: clinicId,
        role: 'owner',
        issuedAt: issuedAt,
      );
      final verifier = OfflineLeaseVerifier(
        deviceId: deviceId,
        publicKeyJwk: signingFixture.publicKeyJwk,
      );

      final claims = await verifier.verify(
        token,
        expectedUserId: userId,
        expectedClinicId: clinicId,
        expectedRole: 'owner',
        now: now,
      );
      expect(claims.canWritePatients, isTrue);
    expect(claims.canWriteVisits, isTrue);
      expect(claims.expiresAt.difference(claims.issuedAt).inHours, 12);

      await expectLater(
        verifier.verify(
          token,
          expectedUserId: userId,
          expectedClinicId: 'different-clinic',
          expectedRole: 'owner',
          now: now,
        ),
        throwsFormatException,
      );
      await expectLater(
        OfflineLeaseVerifier(
          deviceId: 'different-device',
          publicKeyJwk: signingFixture.publicKeyJwk,
        ).verify(
          token,
          expectedUserId: userId,
          expectedClinicId: clinicId,
          expectedRole: 'owner',
          now: now,
        ),
        throwsFormatException,
      );
      await expectLater(
        verifier.verify(
          token,
          expectedUserId: userId,
          expectedClinicId: clinicId,
          expectedRole: 'owner',
          now: now.add(const Duration(hours: 13)),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'rejects device-secret forged leases, tampering and unpinned signing keys',
    () async {
      const deviceId = 'synthetic-device';
      final now = DateTime.now().toUtc();
      final token = await createLeaseToken(
        deviceId: deviceId,
        userId: 'synthetic-user',
        clinicId: 'synthetic-clinic',
        role: 'owner',
        issuedAt: now.millisecondsSinceEpoch ~/ 1000,
      );
      final verifier = OfflineLeaseVerifier(
        deviceId: deviceId,
        publicKeyJwk: signingFixture.publicKeyJwk,
      );
      final parts = token.split('.');
      final payload =
          jsonDecode(
                utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
              )
              as Map<String, dynamic>;
      final forgedHeader = encode(
        utf8.encode(
          jsonEncode({'alg': 'HS256', 'kid': OfflineLeaseFixture.keyId}),
        ),
      );
      final input = '$forgedHeader.${parts[1]}';
      final mac = await Hmac.sha256().calculateMac(
        utf8.encode(input),
        secretKey: SecretKey(List<int>.filled(32, 7)),
      );
      final attacker = OfflineLeaseFixture();
      for (final invalid in [
        '$input.${encode(mac.bytes)}',
        '${parts[0]}.${encode(utf8.encode(jsonEncode({...payload, 'exp': (payload['exp'] as int) + 1})))}.${parts[2]}',
        attacker.sign(payload),
        signingFixture.sign(
          payload,
          header: {
            'alg': 'RS256',
            'kid': OfflineLeaseFixture.keyId,
            'jku': 'https://attacker.invalid/jwks',
          },
        ),
      ]) {
        await expectLater(
          verifier.verify(
            invalid,
            expectedUserId: 'synthetic-user',
            expectedClinicId: 'synthetic-clinic',
            expectedRole: 'owner',
            now: now,
          ),
          throwsFormatException,
        );
      }
      expect(
        () => OfflineLeaseVerifier(deviceId: deviceId, publicKeyJwk: ''),
        throwsStateError,
      );
    },
  );

  test(
    'assistant offline lease is read-only even with a valid signature',
    () async {
      const deviceId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2';
      const userId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3';
      const clinicId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4';
      final now = DateTime.now().toUtc();
      final token = await createLeaseToken(
        deviceId: deviceId,
        userId: userId,
        clinicId: clinicId,
        role: 'assistant',
        issuedAt: now.millisecondsSinceEpoch ~/ 1000,
      );
      final claims =
          await OfflineLeaseVerifier(
            deviceId: deviceId,
            publicKeyJwk: signingFixture.publicKeyJwk,
          ).verify(
            token,
            expectedUserId: userId,
            expectedClinicId: clinicId,
            expectedRole: 'assistant',
            now: now,
          );
      expect(claims.canWritePatients, isFalse);
    },
  );

  test(
    'consumed proof timestamp is retried without clearing the API session',
    () async {
      final store = MemoryClinicalSecretStore();
      final vault = ClinicalDeviceKeyVault(store);
      final keys = await vault.loadOrCreate(databaseFileExists: false);
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var leaseRequests = 0;
      var firstIssuedAt = 0;
      var secondIssuedAt = 0;

      final subscription = server.listen((request) async {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/v1/devices/register') {
          request.response.statusCode = HttpStatus.created;
          request.response.write(
            jsonEncode({'deviceId': keys.deviceId, 'active': true}),
          );
        } else if (request.uri.path == '/api/v1/devices/offline-lease') {
          leaseRequests++;
          final issuedAt = body['issuedAt'] as int;
          if (leaseRequests == 1) {
            firstIssuedAt = issuedAt;
            request.response.statusCode = HttpStatus.conflict;
            request.response.write(
              jsonEncode({'error': 'offline_lease_proof_already_consumed'}),
            );
          } else {
            secondIssuedAt = issuedAt;
            final token = await createLeaseToken(
              deviceId: keys.deviceId,
              userId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3',
              clinicId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4',
              role: 'owner',
              issuedAt: issuedAt,
            );
            request.response.write(
              jsonEncode({
                'leaseToken': token,
                'deviceId': keys.deviceId,
                'expiresInSeconds': OfflineLeaseVerifier.maximumLifetimeSeconds,
              }),
            );
          }
        }
        await request.response.close();
      });

      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN';
        final manager = OfflineLeaseManager(
          publicKeyJwk: signingFixture.publicKeyJwk,
          api: api,
          keyVault: vault,
          deviceId: keys.deviceId,
          userId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3',
          clinicId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4',
          role: 'owner',
        );

        await manager.registerDevice('Synthetic iPhone');
        final claims = await manager.issueOfflineLease();
        expect(leaseRequests, 2);
        expect(secondIssuedAt, greaterThan(firstIssuedAt));
        expect(claims.canWritePatients, isTrue);
        expect(api.accessToken, 'FAKE_API_ACCESS_TOKEN');
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    },
  );

  test(
    'revoked device registration clears its lease and never silently re-enrolls',
    () async {
      final store = MemoryClinicalSecretStore();
      final vault = ClinicalDeviceKeyVault(store);
      final keys = await vault.loadOrCreate(databaseFileExists: false);
      final secretBefore = await vault.loadOrCreateDeviceSecret();
      await vault.storeOfflineLease('FAKE_STORED_OFFLINE_LEASE');

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        await utf8.decoder.bind(request).join();
        request.response.statusCode = HttpStatus.conflict;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({'error': 'device_id_reserved_or_revoked'}),
        );
        await request.response.close();
      });
      try {
        final manager = OfflineLeaseManager(
          publicKeyJwk: signingFixture.publicKeyJwk,
          api: DentalApi('http://127.0.0.1:${server.port}')
            ..accessToken = 'FAKE_API_ACCESS_TOKEN',
          keyVault: vault,
          deviceId: keys.deviceId,
          userId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3',
          clinicId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4',
          role: 'owner',
        );

        await expectLater(
          manager.registerDevice('Synthetic revoked device'),
          throwsA(isA<DentalApiException>()),
        );
        expect(await vault.readOfflineLease(), isNull);
        expect(manager.deviceId, keys.deviceId);
        expect(await vault.loadOrCreateDeviceSecret(), secretBefore);
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    },
  );

  test(
    'manager registers device, proves possession and stores a verified lease securely',
    () async {
      final store = MemoryClinicalSecretStore();
      final vault = ClinicalDeviceKeyVault(store);
      final keys = await vault.loadOrCreate(databaseFileExists: false);
      final secretText = await vault.loadOrCreateDeviceSecret();
      final secret = base64Url.decode(base64Url.normalize(secretText));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var registered = false;
      var proofVerified = false;

      final subscription = server.listen((request) async {
        final body =
            jsonDecode(await utf8.decoder.bind(request).join())
                as Map<String, dynamic>;
        request.response.headers.contentType = ContentType.json;

        if (request.uri.path == '/api/v1/devices/register') {
          expect(body['deviceId'], keys.deviceId);
          expect(body['deviceSecret'], secretText);
          registered = true;
          request.response.statusCode = HttpStatus.created;
          request.response.write(
            jsonEncode({'deviceId': keys.deviceId, 'active': true}),
          );
        } else if (request.uri.path == '/api/v1/devices/offline-lease') {
          final issuedAt = body['issuedAt'] as int;
          final nonce = body['nonce'] as String;
          final proof = base64Url.decode(
            base64Url.normalize(body['proof'] as String),
          );
          final message = utf8.encode(
            'dental-offline-lease-request-v1\n'
            'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4\n'
            'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3\n'
            '${keys.deviceId}\n'
            '$issuedAt\n'
            '$nonce',
          );
          final expected = (await Hmac.sha256().calculateMac(
            message,
            secretKey: SecretKey(secret),
          )).bytes;
          proofVerified =
              proof.length == expected.length &&
              List<int>.generate(
                    proof.length,
                    (i) => proof[i] ^ expected[i],
                  ).fold<int>(0, (sum, value) => sum | value) ==
                  0;

          final token = await createLeaseToken(
            deviceId: keys.deviceId,
            userId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3',
            clinicId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4',
            role: 'owner',
            issuedAt: issuedAt,
          );
          request.response.write(
            jsonEncode({
              'leaseToken': token,
              'deviceId': keys.deviceId,
              'expiresInSeconds': OfflineLeaseVerifier.maximumLifetimeSeconds,
            }),
          );
        } else {
          request.response.statusCode = HttpStatus.notFound;
          request.response.write('{}');
        }
        await request.response.close();
      });

      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN';
        final manager = OfflineLeaseManager(
          publicKeyJwk: signingFixture.publicKeyJwk,
          api: api,
          keyVault: vault,
          deviceId: keys.deviceId,
          userId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f3',
          clinicId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f4',
          role: 'owner',
        );

        await manager.registerDevice('Synthetic iPhone');
        expect(registered, isTrue);
        final now = DateTime.now().toUtc();
        final lease = await manager.issueOfflineLease(now: now);
        expect(proofVerified, isTrue);
        expect(lease.canWritePatients, isTrue);
        expect(await vault.readOfflineLease(), isNotNull);
        expect(
          (await manager.verifyStoredLease(now: now)).deviceId,
          keys.deviceId,
        );

        await manager.clear();
        await expectLater(
          manager.verifyStoredLease(now: now),
          throwsStateError,
        );
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    },
  );
}
