import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';

import 'api.dart';
import 'clinical_device_key_vault.dart';

final class OfflineLeaseClaims {
  const OfflineLeaseClaims({
    required this.userId,
    required this.clinicId,
    required this.deviceId,
    required this.role,
    required this.issuedAt,
    required this.expiresAt,
    required this.offlineWriteScope,
  });

  final String userId;
  final String clinicId;
  final String deviceId;
  final String role;
  final DateTime issuedAt;
  final DateTime expiresAt;
  final String offlineWriteScope;

  bool get canWritePatients => offlineWriteScope == 'patients' || offlineWriteScope == 'patients_visits';
  bool get canWriteVisits => offlineWriteScope == 'patients_visits';
}

/// Verifies the device-specific HS256 offline lease without contacting the API.
/// The HMAC key is a separate random secret held in OS secure storage.
class OfflineLeaseVerifier {
  OfflineLeaseVerifier({
    required this.deviceId,
    required this.deviceSecret,
  }) {
    if (deviceSecret.length != 32 || deviceId.isEmpty) {
      throw ArgumentError('A 32-byte device secret and device ID are required.');
    }
  }

  final String deviceId;
  final List<int> deviceSecret;

  static const issuer = 'dental-mr-offline';
  static const audience = 'dental-offline';
  static const maximumLifetimeSeconds = 12 * 60 * 60;
  static const clockSkewSeconds = 120;
  static final Hmac _hmac = Hmac.sha256();

  static List<int> _decode(String value, String field) {
    try {
      return base64Url.decode(base64Url.normalize(value));
    } on FormatException {
      throw const FormatException('Offline lease contains invalid base64url data.');
    }
  }

  static Map<String, dynamic> _jsonPart(String value) {
    final decoded = jsonDecode(utf8.decode(_decode(value, 'JWT')));
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Offline lease JWT part is not an object.');
    }
    return decoded;
  }

  static bool _constantTimeEquals(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    var difference = 0;
    for (var i = 0; i < left.length; i++) {
      difference |= left[i] ^ right[i];
    }
    return difference == 0;
  }

  Future<OfflineLeaseClaims> verify(
    String token, {
    required String expectedUserId,
    required String expectedClinicId,
    required String expectedRole,
    DateTime? now,
  }) async {
    final parts = token.split('.');
    if (parts.length != 3) {
      throw const FormatException('Offline lease is not a compact JWT.');
    }

    final header = _jsonPart(parts[0]);
    final payload = _jsonPart(parts[1]);
    if (header['alg'] != 'HS256' || header['kid'] != deviceId) {
      throw const FormatException('Offline lease signature algorithm or device ID is invalid.');
    }

    final signingInput = utf8.encode('${parts[0]}.${parts[1]}');
    final supplied = _decode(parts[2], 'signature');
    final expected = (await _hmac.calculateMac(
      signingInput,
      secretKey: SecretKey(deviceSecret),
    )).bytes;
    final valid = _constantTimeEquals(supplied, expected);
    supplied.fillRange(0, supplied.length, 0);
    expected.fillRange(0, expected.length, 0);
    if (!valid) {
      throw const FormatException('Offline lease signature is invalid.');
    }

    final audienceClaim = payload['aud'];
    final audienceMatches = audienceClaim == audience ||
        (audienceClaim is List && audienceClaim.contains(audience));
    if (payload['iss'] != issuer || !audienceMatches ||
        payload['sub'] != expectedUserId ||
        payload['clinic_id'] != expectedClinicId ||
        payload['device_id'] != deviceId ||
        payload['role'] != expectedRole ||
        payload['scope'] != 'clinical_offline:read') {
      throw const FormatException('Offline lease identity or scope does not match this session.');
    }

    final issuedAtSeconds = payload['iat'];
    final expiresAtSeconds = payload['exp'];
    final offlineWriteScope = payload['offline_write'];
    if (issuedAtSeconds is! int || expiresAtSeconds is! int ||
        offlineWriteScope is! String ||
        !{'patients', 'patients_visits', 'none'}.contains(offlineWriteScope)) {
      throw const FormatException('Offline lease claims are incomplete.');
    }

    final current = (now ?? DateTime.now()).toUtc().millisecondsSinceEpoch ~/ 1000;
    if (issuedAtSeconds > current + clockSkewSeconds ||
        expiresAtSeconds <= current ||
        expiresAtSeconds <= issuedAtSeconds ||
        expiresAtSeconds - issuedAtSeconds > maximumLifetimeSeconds) {
      throw const FormatException('Offline lease is expired or has an invalid lifetime.');
    }

    final roleScopeValid = switch (expectedRole) {
      'owner' || 'dentist' =>
        offlineWriteScope == 'patients_visits' || offlineWriteScope == 'patients',
      'reception' => offlineWriteScope == 'patients',
      _ => offlineWriteScope == 'none',
    };
    if (!roleScopeValid) {
      throw const FormatException('Offline write scope is inconsistent with the user role.');
    }

    return OfflineLeaseClaims(
      userId: expectedUserId,
      clinicId: expectedClinicId,
      deviceId: deviceId,
      role: expectedRole,
      issuedAt: DateTime.fromMillisecondsSinceEpoch(
        issuedAtSeconds * 1000,
        isUtc: true,
      ),
      expiresAt: DateTime.fromMillisecondsSinceEpoch(
        expiresAtSeconds * 1000,
        isUtc: true,
      ),
      offlineWriteScope: offlineWriteScope,
    );
  }
}

/// Registers the current installation, obtains a bounded lease, and stores it
/// only in OS secure storage. Device proof key and SQLite encryption key differ.
class OfflineLeaseManager {
  OfflineLeaseManager({
    required this.api,
    required this.keyVault,
    required this.deviceId,
    required this.userId,
    required this.clinicId,
    required this.role,
  });

  final DentalApi api;
  final ClinicalDeviceKeyVault keyVault;
  String deviceId;
  final String userId;
  final String clinicId;
  final String role;

  static final Hmac _hmac = Hmac.sha256();

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256),
        growable: false);
  }

  static String _encode(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');

  List<int> _deviceSecretBytes(String encoded) {
    final bytes = base64Url.decode(base64Url.normalize(encoded));
    if (bytes.length != 32) {
      throw StateError('The secure device proof key is invalid.');
    }
    return bytes;
  }

  void _requireSecureTransport() {
    final uri = Uri.parse(api.baseUrl);
    if (uri.scheme != 'https' &&
        !(uri.scheme == 'http' &&
            (uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '::1'))) {
      throw StateError('Device registration and lease renewal require HTTPS.');
    }
  }

  Future<void> registerDevice(String deviceName) async {
    _requireSecureTransport();
    final secret = await keyVault.loadOrCreateDeviceSecret();
    try {
      await api.call('POST', '/api/v1/devices/register', {
        'deviceId': deviceId,
        'deviceName': deviceName.trim(),
        'deviceSecret': secret,
      });
    } on DentalApiException catch (exception) {
      final body = exception.body is Map
          ? Map<String, dynamic>.from(exception.body as Map)
          : <String, dynamic>{};
      if (exception.statusCode == 409 &&
          {'device_id_reserved_or_revoked', 'device_secret_mismatch'}
              .contains(body['error'])) {
        // Do not silently re-enroll a device that an owner has revoked.
        await clear();
      }
      rethrow;
    }
  }

  Future<OfflineLeaseClaims> issueOfflineLease({
    DateTime? now,
    int _retry = 0,
  }) async {
    _requireSecureTransport();
    final secretText = await keyVault.loadOrCreateDeviceSecret();
    final secret = _deviceSecretBytes(secretText);
    try {
      final current = (now ?? DateTime.now()).toUtc();
      final issuedAt = current.millisecondsSinceEpoch ~/ 1000;
      final nonce = _encode(_randomBytes(24));
      final message = utf8.encode(
        'dental-offline-lease-request-v1\n'
        '$clinicId\n'
        '$userId\n'
        '$deviceId\n'
        '$issuedAt\n'
        '$nonce',
      );
      final proof = (await _hmac.calculateMac(
        message,
        secretKey: SecretKey(secret),
      )).bytes;

      try {
        final Map<String, dynamic> response;
        try {
          response = await api.call('POST', '/api/v1/devices/offline-lease', {
            'deviceId': deviceId,
            'issuedAt': issuedAt,
            'nonce': nonce,
            'proof': _encode(proof),
          }) as Map<String, dynamic>;
        } on DentalApiException catch (exception) {
          final body = exception.body is Map
              ? Map<String, dynamic>.from(exception.body as Map)
              : <String, dynamic>{};
          if (exception.statusCode == 403 && body['error'] == 'device_not_active') {
            await clear();
          }
          if (exception.statusCode == 409 &&
              body['error'] == 'offline_lease_proof_already_consumed' &&
              _retry < 1) {
            proof.fillRange(0, proof.length, 0);
            secret.fillRange(0, secret.length, 0);
            await Future.delayed(const Duration(seconds: 1));
            return await issueOfflineLease(
              now: DateTime.now().toUtc(),
              _retry: _retry + 1,
            );
          }
          rethrow;
        }

        final token = response['leaseToken'];
        if (token is! String || token.isEmpty ||
            response['deviceId'] != deviceId ||
            response['expiresInSeconds'] != OfflineLeaseVerifier.maximumLifetimeSeconds) {
          throw StateError('The API returned an invalid offline lease.');
        }

        final claims = await OfflineLeaseVerifier(
          deviceId: deviceId,
          deviceSecret: secret,
        ).verify(
          token,
          expectedUserId: userId,
          expectedClinicId: clinicId,
          expectedRole: role,
          now: current,
        );
        await keyVault.storeOfflineLease(token);
        return claims;
      } finally {
        proof.fillRange(0, proof.length, 0);
      }
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  Future<OfflineLeaseClaims> verifyStoredLease({DateTime? now}) async {
    final token = await keyVault.readOfflineLease();
    if (token == null || token.isEmpty) {
      throw StateError('No offline authorization lease is stored on this device.');
    }
    final secretText = await keyVault.loadOrCreateDeviceSecret();
    final secret = _deviceSecretBytes(secretText);
    try {
      return await OfflineLeaseVerifier(
        deviceId: deviceId,
        deviceSecret: secret,
      ).verify(
        token,
        expectedUserId: userId,
        expectedClinicId: clinicId,
        expectedRole: role,
        now: now,
      );
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  /// Renews a lease before it approaches expiry. A network failure leaves
  /// the existing lease untouched; local access remains bounded by its exp.
  Future<OfflineLeaseClaims> renewIfNeeded({
    DateTime? now,
    Duration renewalWindow = const Duration(hours: 6),
  }) async {
    final current = (now ?? DateTime.now()).toUtc();
    OfflineLeaseClaims? existing;
    try {
      existing = await verifyStoredLease(now: current);
    } on FormatException {
      existing = null;
    } on StateError {
      existing = null;
    }
    if (existing != null &&
        existing.expiresAt.difference(current) > renewalWindow) {
      return existing;
    }
    return issueOfflineLease(now: current);
  }

  Future<void> clear() => keyVault.clearOfflineLease();
}

/// Mandatory gate for opening the clinical database in the app.
/// Tests may inject a no-op gate only with synthetic data.
class ClinicalOfflineAccessGuard {
  ClinicalOfflineAccessGuard(this.leaseManager);

  final OfflineLeaseManager leaseManager;

  Future<void> authorizeOpen() async {
    await leaseManager.verifyStoredLease();
  }
}
