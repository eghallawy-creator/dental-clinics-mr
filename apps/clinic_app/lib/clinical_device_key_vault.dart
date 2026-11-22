import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

abstract interface class ClinicalDeviceSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class FlutterClinicalDeviceSecretStore implements ClinicalDeviceSecretStore {
  const FlutterClinicalDeviceSecretStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  final FlutterSecureStorage _storage;

  void _ensureSupportedPlatform() {
    if (kIsWeb) {
      throw UnsupportedError('Clinical database keys require native secure storage.');
    }
  }

  @override
  Future<String?> read(String key) {
    _ensureSupportedPlatform();
    return _storage.read(key: key);
  }

  @override
  Future<void> write(String key, String value) {
    _ensureSupportedPlatform();
    return _storage.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) {
    _ensureSupportedPlatform();
    return _storage.delete(key: key);
  }
}

final class ClinicalDeviceKeys {
  const ClinicalDeviceKeys({
    required this.deviceId,
    required this.keyId,
    required this.databaseKey,
  });

  final String deviceId;
  final String keyId;
  final String databaseKey;
}

final class ClinicalKeyRecoveryMaterial {
  const ClinicalKeyRecoveryMaterial({
    required this.recoveryCode,
    required this.encryptedBundle,
  });

  final String recoveryCode;
  final String encryptedBundle;
}

/// Database keys are scoped by clinic, user and role. Installation identity,
/// device proof key and current offline lease are installation-wide.
class ClinicalDeviceKeyVault {
  ClinicalDeviceKeyVault(this.store, {String scope = 'default'})
      : scope = _validateScope(scope);

  final ClinicalDeviceSecretStore store;
  final String scope;

  static const databaseKeyName = 'dental-mr.clinical.v1.database-key';
  static const deviceIdName = 'dental-mr.clinical.v1.device-id';
  static const keyIdName = 'dental-mr.clinical.v1.key-id';
  static const deviceSecretName = 'dental-mr.clinical.v1.device-secret';
  static const offlineLeaseName = 'dental-mr.clinical.v1.offline-lease';

  static const keyLengthBytes = 32;
  static const recoveryFormat = 'dental-mr-clinical-key-recovery';
  static const recoveryVersion = 1;
  static final AesGcm _recoveryCipher = AesGcm.with256bits();

  String get _databaseKeyName => scope == 'default'
      ? databaseKeyName
      : 'dental-mr.clinical.v1.$scope.database-key';

  String get _keyIdName => scope == 'default'
      ? keyIdName
      : 'dental-mr.clinical.v1.$scope.key-id';

  String get _deviceIdKey => scope == 'default'
      ? deviceIdName
      : 'dental-mr.clinical.v1.$scope.device-id';

  String get _deviceSecretKey => scope == 'default'
      ? deviceSecretName
      : 'dental-mr.clinical.v1.$scope.device-secret';

  String get _offlineLeaseKey => scope == 'default'
      ? offlineLeaseName
      : 'dental-mr.clinical.v1.$scope.offline-lease';

  static String _validateScope(String value) {
    const allowed = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-';
    if (value.isEmpty || value.length > 80 ||
        value.split('').any((character) => !allowed.contains(character))) {
      throw ArgumentError.value(value, 'scope', 'Invalid clinical database scope.');
    }
    return value;
  }

  static Future<String> scopeFor({
    required String clinicId,
    required String userId,
    required String role,
  }) async {
    if (clinicId.isEmpty || userId.isEmpty || role.isEmpty) {
      throw ArgumentError('Clinic, user and role are required for a DB scope.');
    }
    final digest = await Sha256().hash(
      utf8.encode('dental-clinical-db-scope-v1|$clinicId|$userId|$role'),
    );
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256),
        growable: false);
  }

  static String _newUuid() {
    final bytes = _randomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return hex.substring(0, 8) + '-' +
        hex.substring(8, 12) + '-' +
        hex.substring(12, 16) + '-' +
        hex.substring(16, 20) + '-' +
        hex.substring(20);
  }

  static bool _isUuid(String value) {
    final parts = value.split('-');
    const lengths = [8, 4, 4, 4, 12];
    const hex = '0123456789abcdef';
    if (parts.length != lengths.length) return false;
    for (var i = 0; i < parts.length; i++) {
      if (parts[i].length != lengths[i]) return false;
      if (parts[i].toLowerCase().split('').any((c) => !hex.contains(c))) {
        return false;
      }
    }
    return true;
  }

  static List<int> _decodeKey(String encoded) {
    try {
      final bytes = base64Url.decode(base64Url.normalize(encoded));
      if (bytes.length == keyLengthBytes) return bytes;
    } on FormatException {
      // Corrupt key material is a hard failure. Never silently replace a key.
    }
    throw StateError('The clinical key material is invalid or corrupted.');
  }

  Future<ClinicalDeviceKeys> loadOrCreate({
    required bool databaseFileExists,
  }) async {
    final storedKey = await store.read(_databaseKeyName);
    final storedKeyId = await store.read(_keyIdName);

    if (storedKey == null && databaseFileExists) {
      throw StateError(
        'The encrypted clinical database exists but its device key is missing. '
        'Restore the key before opening this database.',
      );
    }

    late final String databaseKey;
    late final String keyId;
    if (storedKey == null) {
      final bytes = _randomBytes(keyLengthBytes);
      final encoded = base64UrlEncode(bytes).replaceAll('=', '');
      bytes.fillRange(0, bytes.length, 0);
      final newKeyId = _newUuid();
      try {
        await store.write(_databaseKeyName, encoded);
        await store.write(_keyIdName, newKeyId);
        if (await store.read(_databaseKeyName) != encoded ||
            await store.read(_keyIdName) != newKeyId) {
          throw StateError('Clinical key persistence verification failed.');
        }
      } catch (_) {
        await store.delete(_databaseKeyName);
        await store.delete(_keyIdName);
        rethrow;
      }
      databaseKey = encoded;
      keyId = newKeyId;
    } else {
      final validatedKey = _decodeKey(storedKey);
      validatedKey.fillRange(0, validatedKey.length, 0);
      if (storedKeyId == null || storedKeyId.isEmpty) {
        throw StateError('Clinical database key metadata is missing.');
      }
      databaseKey = storedKey;
      keyId = storedKeyId;
    }

    var deviceId = await store.read(_deviceIdKey);
    var deviceSecret = await store.read(_deviceSecretKey);
    if (deviceId != null && !_isUuid(deviceId)) {
      throw StateError('Clinical device identity is invalid or corrupted.');
    }

    if (deviceId == null || deviceId.isEmpty ||
        deviceSecret == null || deviceSecret.isEmpty) {
      await store.delete(_deviceSecretKey);
      await store.delete(_offlineLeaseKey);
      final newDeviceId = _newUuid();
      final secretBytes = _randomBytes(keyLengthBytes);
      final newSecret = base64UrlEncode(secretBytes).replaceAll('=', '');
      secretBytes.fillRange(0, secretBytes.length, 0);
      try {
        await store.write(_deviceIdKey, newDeviceId);
        await store.write(_deviceSecretKey, newSecret);
        if (await store.read(_deviceIdKey) != newDeviceId ||
            await store.read(_deviceSecretKey) != newSecret) {
          throw StateError('Clinical device identity persistence failed.');
        }
      } catch (_) {
        await store.delete(_deviceIdKey);
        await store.delete(_deviceSecretKey);
        rethrow;
      }
      deviceId = newDeviceId;
      deviceSecret = newSecret;
    } else {
      final validatedSecret = _decodeKey(deviceSecret);
      validatedSecret.fillRange(0, validatedSecret.length, 0);
    }

    final resolvedDeviceId = deviceId;
    if (resolvedDeviceId == null || !_isUuid(resolvedDeviceId)) {
      throw StateError('Clinical device identity could not be initialized.');
    }
    return ClinicalDeviceKeys(
      deviceId: resolvedDeviceId,
      keyId: keyId,
      databaseKey: databaseKey,
    );
  }

  Future<String> loadOrCreateDeviceSecret() async {
    final databaseKey = await store.read(_databaseKeyName);
    final keyId = await store.read(_keyIdName);
    final deviceId = await store.read(_deviceIdKey);
    final secret = await store.read(_deviceSecretKey);
    if (databaseKey == null || keyId == null || keyId.isEmpty ||
        deviceId == null || !_isUuid(deviceId) ||
        secret == null || secret.isEmpty) {
      throw StateError('Initialize the clinical database and device identity first.');
    }

    final validatedDatabaseKey = _decodeKey(databaseKey);
    validatedDatabaseKey.fillRange(0, validatedDatabaseKey.length, 0);
    final validatedSecret = _decodeKey(secret);
    validatedSecret.fillRange(0, validatedSecret.length, 0);
    return secret;
  }

  /// Rotates only the installation identity after a server-side device
  /// reservation/revocation conflict. The scoped database key is preserved.
  Future<ClinicalDeviceKeys> rotateDeviceIdentity() async {
    await store.delete(_deviceIdKey);
    await store.delete(_deviceSecretKey);
    await store.delete(_offlineLeaseKey);
    return loadOrCreate(databaseFileExists: true);
  }

  Future<void> storeOfflineLease(String token) async {
    if (token.isEmpty || token.length > 8192) {
      throw ArgumentError.value(token.length, 'token.length', 'Invalid offline lease size.');
    }
    await store.write(_offlineLeaseKey, token);
    if (await store.read(_offlineLeaseKey) != token) {
      throw StateError('Offline lease could not be persisted in secure storage.');
    }
  }

  Future<String?> readOfflineLease() => store.read(_offlineLeaseKey);

  Future<void> clearOfflineLease() => store.delete(_offlineLeaseKey);

  Future<ClinicalKeyRecoveryMaterial> createRecoveryMaterial() async {
    final encodedKey = await store.read(_databaseKeyName);
    final keyId = await store.read(_keyIdName);
    if (encodedKey == null || keyId == null || keyId.isEmpty) {
      throw StateError('Initialize the clinical key before creating recovery.');
    }

    final recoveryBytes = _randomBytes(keyLengthBytes);
    final recoveryCode = base64UrlEncode(recoveryBytes).replaceAll('=', '');
    final databaseKeyBytes = _decodeKey(encodedKey);
    final aad = utf8.encode('$recoveryFormat:$recoveryVersion:$keyId');
    late final SecretBox box;
    try {
      box = await _recoveryCipher.encrypt(
        databaseKeyBytes,
        secretKey: SecretKey(recoveryBytes),
        aad: aad,
      );
    } finally {
      databaseKeyBytes.fillRange(0, databaseKeyBytes.length, 0);
      recoveryBytes.fillRange(0, recoveryBytes.length, 0);
    }

    final bundle = <String, Object>{
      'format': recoveryFormat,
      'version': recoveryVersion,
      'keyId': keyId,
      'cipher': 'AES-256-GCM',
      'nonce': base64UrlEncode(box.nonce).replaceAll('=', ''),
      'ciphertext': base64UrlEncode(box.cipherText).replaceAll('=', ''),
      'mac': base64UrlEncode(box.mac.bytes).replaceAll('=', ''),
    };

    return ClinicalKeyRecoveryMaterial(
      recoveryCode: recoveryCode,
      encryptedBundle: jsonEncode(bundle),
    );
  }

  Future<void> restoreFromRecoveryMaterial({
    required String encryptedBundle,
    required String recoveryCode,
    required bool databaseFileExists,
  }) async {
    if (databaseFileExists) {
      throw StateError(
        'Restore the key before placing the encrypted database file on this device.',
      );
    }
    if (await store.read(_databaseKeyName) != null) {
      throw StateError('A clinical database key already exists for this scope.');
    }

    final Map<String, dynamic> bundle;
    try {
      bundle = jsonDecode(encryptedBundle) as Map<String, dynamic>;
    } on Object {
      throw FormatException('The clinical recovery bundle is not valid JSON.');
    }

    if (bundle['format'] != recoveryFormat ||
        bundle['version'] != recoveryVersion ||
        bundle['cipher'] != 'AES-256-GCM') {
      throw FormatException('Unsupported clinical recovery bundle.');
    }

    final keyId = bundle['keyId'];
    if (keyId is! String || keyId.isEmpty) {
      throw FormatException('The clinical recovery bundle has no key ID.');
    }

    final recoveryBytes = _decodeKey(recoveryCode);
    final nonce = _decodeBytes(bundle['nonce'], 'nonce');
    final ciphertext = _decodeBytes(bundle['ciphertext'], 'ciphertext');
    final mac = _decodeBytes(bundle['mac'], 'mac');
    if (nonce.length != _recoveryCipher.nonceLength ||
        mac.length != _recoveryCipher.macAlgorithm.macLength ||
        ciphertext.length != keyLengthBytes) {
      recoveryBytes.fillRange(0, recoveryBytes.length, 0);
      throw FormatException('The clinical recovery bundle is incomplete.');
    }

    final List<int> clearKey;
    try {
      clearKey = await _recoveryCipher.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: SecretKey(recoveryBytes),
        aad: utf8.encode('$recoveryFormat:$recoveryVersion:$keyId'),
      );
    } finally {
      recoveryBytes.fillRange(0, recoveryBytes.length, 0);
    }
    if (clearKey.length != keyLengthBytes) {
      clearKey.fillRange(0, clearKey.length, 0);
      throw StateError('Recovered clinical database key has an invalid length.');
    }

    final encodedKey = base64UrlEncode(clearKey).replaceAll('=', '');
    clearKey.fillRange(0, clearKey.length, 0);
    final deviceId = _newUuid();
    final secretBytes = _randomBytes(keyLengthBytes);
    final deviceSecret = base64UrlEncode(secretBytes).replaceAll('=', '');
    secretBytes.fillRange(0, secretBytes.length, 0);

    await store.delete(_offlineLeaseKey);
    try {
      await store.write(_databaseKeyName, encodedKey);
      await store.write(_keyIdName, keyId);
      await store.write(_deviceIdKey, deviceId);
      await store.write(_deviceSecretKey, deviceSecret);

      if (await store.read(_databaseKeyName) != encodedKey ||
          await store.read(_keyIdName) != keyId ||
          await store.read(_deviceIdKey) != deviceId ||
          await store.read(_deviceSecretKey) != deviceSecret) {
        throw StateError('Recovered clinical key could not be persisted safely.');
      }
    } catch (_) {
      await store.delete(_databaseKeyName);
      await store.delete(_keyIdName);
      await store.delete(_deviceIdKey);
      await store.delete(_deviceSecretKey);
      await store.delete(_offlineLeaseKey);
      rethrow;
    }
  }

  static List<int> _decodeBytes(Object? value, String field) {
    if (value is! String) {
      throw FormatException('Clinical recovery field $field is missing.');
    }
    try {
      return base64Url.decode(base64Url.normalize(value));
    } on FormatException {
      throw FormatException('Clinical recovery field $field is invalid.');
    }
  }
}
