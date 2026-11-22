import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// OS-backed secret storage used only for small cryptographic keys and IDs.
/// It is not a substitute for encrypting the SQLite database itself.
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

  /// Random installation identifier. A restored installation receives a new ID.
  final String deviceId;
  final String keyId;

  /// Base64URL-encoded 256-bit database encryption key.
  /// Never log, transmit, or put this value in ordinary preferences.
  final String databaseKey;
}

final class ClinicalKeyRecoveryMaterial {
  const ClinicalKeyRecoveryMaterial({
    required this.recoveryCode,
    required this.encryptedBundle,
  });

  /// High-entropy 256-bit code. Show it once and ask the user to store it offline.
  final String recoveryCode;

  /// Contains only an AES-GCM-wrapped database key, never the clear key.
  final String encryptedBundle;
}

/// Device-bound database key vault with an explicit encrypted recovery bundle.
///
/// The database key remains in OS secure storage. The recovery code is generated
/// independently and is never persisted by this class. Losing both the device
/// key store and the recovery code makes the encrypted database unrecoverable.
class ClinicalDeviceKeyVault {
  ClinicalDeviceKeyVault(
    this.store, {
    this.scope = 'default',
  }) {
    if (!RegExp(r'^[a-zA-Z0-9_-]{1,80}  static const deviceSecretName = 'dental-mr.clinical.v1.device-secret';
  static const offlineLeaseName = 'dental-mr.clinical.v1.offline-lease';
  static const keyLengthBytes = 32;
  static const recoveryFormat = 'dental-mr-clinical-key-recovery';
  static const recoveryVersion = 1;

  static final AesGcm _recoveryCipher = AesGcm.with256bits();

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
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  static List<int> _decodeKey(String encoded) {
    try {
      final bytes = base64Url.decode(base64Url.normalize(encoded));
      if (bytes.length == keyLengthBytes) return bytes;
    } on FormatException {
      // A corrupt value is a hard failure. Never silently replace a key.
    }
    throw StateError('The clinical database key is invalid or corrupted.');
  }

  /// Loads an existing key or creates a new one for a genuinely new database.
  /// If the database file exists but the OS key is missing, fail closed.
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

    String databaseKey;
    String keyId;
    if (storedKey == null) {
      final bytes = _randomBytes(keyLengthBytes);
      databaseKey = base64UrlEncode(bytes).replaceAll('=', '');
      bytes.fillRange(0, bytes.length, 0);
      keyId = _newUuid();
      try {
        await store.write(_databaseKeyName, databaseKey);
        await store.write(_keyIdName, keyId);
        if (await store.read(databaseKeyName) != databaseKey ||
            await store.read(keyIdName) != keyId) {
          throw StateError('Clinical key persistence verification failed.');
        }
      } catch (_) {
        await store.delete(_databaseKeyName);
        await store.delete(_keyIdName);
        rethrow;
      }
    } else {
      final validatedKey = _decodeKey(storedKey);
      validatedKey.fillRange(0, validatedKey.length, 0);
      if (storedKeyId == null || storedKeyId.isEmpty) {
        throw StateError('Clinical database key metadata is missing.');
      }
      databaseKey = storedKey;
      keyId = storedKeyId;
    }

    var deviceId = await store.read(deviceIdName);
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = _newUuid();
      await store.write(deviceIdName, deviceId);
      if (await store.read(deviceIdName) != deviceId) {
        throw StateError('Clinical device identity persistence failed.');
      }
    }

    return ClinicalDeviceKeys(
      deviceId: deviceId,
      keyId: keyId,
      databaseKey: databaseKey,
    );
  }

  /// Creates or loads a separate per-installation proof key. It is not
  /// the SQLite key and is never included in the database recovery bundle.
  Future<String> loadOrCreateDeviceSecret() async {
    final databaseKey = await store.read(databaseKeyName);
    final keyId = await store.read(keyIdName);
    if (databaseKey == null || keyId == null || keyId.isEmpty) {
      throw StateError('Initialize the encrypted clinical database before device registration.');
    }
    final validatedDatabaseKey = _decodeKey(databaseKey);
    validatedDatabaseKey.fillRange(0, validatedDatabaseKey.length, 0);

    var deviceId = await store.read(deviceIdName);
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = _newUuid();
      await store.write(deviceIdName, deviceId);
      if (await store.read(deviceIdName) != deviceId) {
        throw StateError('Clinical device identity persistence failed.');
      }
    }

    var secret = await store.read(deviceSecretName);
    if (secret == null) {
      secret = base64UrlEncode(_randomBytes(keyLengthBytes)).replaceAll('=', '');
      await store.write(deviceSecretName, secret);
      if (await store.read(deviceSecretName) != secret) {
        await store.delete(deviceSecretName);
        throw StateError('Clinical device proof key persistence failed.');
      }
    }
    final validatedSecret = _decodeKey(secret);
    validatedSecret.fillRange(0, validatedSecret.length, 0);
    return secret;
  }

  Future<void> storeOfflineLease(String token) async {
    if (token.isEmpty || token.length > 8192) {
      throw ArgumentError.value(token.length, 'token.length', 'Invalid offline lease size.');
    }
    await store.write(offlineLeaseName, token);
    if (await store.read(offlineLeaseName) != token) {
      throw StateError('Offline lease could not be persisted in secure storage.');
    }
  }

  Future<String?> readOfflineLease() => store.read(offlineLeaseName);

  Future<void> clearOfflineLease() => store.delete(offlineLeaseName);

  /// Creates an encrypted key-recovery bundle. The returned recovery code is
  /// never saved. It must be displayed once and stored separately from the bundle.
  Future<ClinicalKeyRecoveryMaterial> createRecoveryMaterial() async {
    final encodedKey = await store.read(databaseKeyName);
    final keyId = await store.read(keyIdName);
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

  /// Restores a database key on a new device. Restore the encrypted database
  /// file only after this succeeds. Existing keys are never overwritten silently.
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
    if (await store.read(databaseKeyName) != null) {
      throw StateError('A clinical database key already exists on this device.');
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
    // A recovered database key belongs to a new installation identity.
    // Never carry over the old device proof key or its offline lease.
    await store.delete(deviceSecretName);
    await store.delete(offlineLeaseName);
    try {
      await store.write(databaseKeyName, encodedKey);
      await store.write(keyIdName, keyId);
      await store.write(deviceIdName, deviceId);

      if (await store.read(databaseKeyName) != encodedKey ||
          await store.read(keyIdName) != keyId ||
          await store.read(deviceIdName) != deviceId) {
        throw StateError('Recovered clinical key could not be persisted safely.');
      }
    } catch (_) {
      await store.delete(databaseKeyName);
      await store.delete(keyIdName);
      await store.delete(deviceIdName);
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
).hasMatch(scope)) {
      throw ArgumentError.value(scope, 'scope', 'Invalid clinical database scope.');
    }
  }

  final ClinicalDeviceSecretStore store;

  /// The DB key is isolated by clinic, user and role. Device identity/proof
  /// credentials remain installation-wide and are deliberately not scoped.
  final String scope;

  static const databaseKeyName = 'dental-mr.clinical.v1.database-key';
  static const deviceIdName = 'dental-mr.clinical.v1.device-id';
  static const keyIdName = 'dental-mr.clinical.v1.key-id';

  String get _databaseKeyName => scope == 'default'
      ? databaseKeyName
      : 'dental-mr.clinical.v1.$scope.database-key';
  String get _keyIdName => scope == 'default'
      ? keyIdName
      : 'dental-mr.clinical.v1.$scope.key-id';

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
  static const deviceSecretName = 'dental-mr.clinical.v1.device-secret';
  static const offlineLeaseName = 'dental-mr.clinical.v1.offline-lease';
  static const keyLengthBytes = 32;
  static const recoveryFormat = 'dental-mr-clinical-key-recovery';
  static const recoveryVersion = 1;

  static final AesGcm _recoveryCipher = AesGcm.with256bits();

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
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
        '${hex.substring(20)}';
  }

  static List<int> _decodeKey(String encoded) {
    try {
      final bytes = base64Url.decode(base64Url.normalize(encoded));
      if (bytes.length == keyLengthBytes) return bytes;
    } on FormatException {
      // A corrupt value is a hard failure. Never silently replace a key.
    }
    throw StateError('The clinical database key is invalid or corrupted.');
  }

  /// Loads an existing key or creates a new one for a genuinely new database.
  /// If the database file exists but the OS key is missing, fail closed.
  Future<ClinicalDeviceKeys> loadOrCreate({
    required bool databaseFileExists,
  }) async {
    final storedKey = await store.read(databaseKeyName);
    final storedKeyId = await store.read(keyIdName);

    if (storedKey == null && databaseFileExists) {
      throw StateError(
        'The encrypted clinical database exists but its device key is missing. '
        'Restore the key before opening this database.',
      );
    }

    String databaseKey;
    String keyId;
    if (storedKey == null) {
      final bytes = _randomBytes(keyLengthBytes);
      databaseKey = base64UrlEncode(bytes).replaceAll('=', '');
      bytes.fillRange(0, bytes.length, 0);
      keyId = _newUuid();
      try {
        await store.write(databaseKeyName, databaseKey);
        await store.write(keyIdName, keyId);
        if (await store.read(databaseKeyName) != databaseKey ||
            await store.read(keyIdName) != keyId) {
          throw StateError('Clinical key persistence verification failed.');
        }
      } catch (_) {
        await store.delete(databaseKeyName);
        await store.delete(keyIdName);
        rethrow;
      }
    } else {
      final validatedKey = _decodeKey(storedKey);
      validatedKey.fillRange(0, validatedKey.length, 0);
      if (storedKeyId == null || storedKeyId.isEmpty) {
        throw StateError('Clinical database key metadata is missing.');
      }
      databaseKey = storedKey;
      keyId = storedKeyId;
    }

    var deviceId = await store.read(deviceIdName);
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = _newUuid();
      await store.write(deviceIdName, deviceId);
      if (await store.read(deviceIdName) != deviceId) {
        throw StateError('Clinical device identity persistence failed.');
      }
    }

    return ClinicalDeviceKeys(
      deviceId: deviceId,
      keyId: keyId,
      databaseKey: databaseKey,
    );
  }

  /// Creates or loads a separate per-installation proof key. It is not
  /// the SQLite key and is never included in the database recovery bundle.
  Future<String> loadOrCreateDeviceSecret() async {
    final databaseKey = await store.read(databaseKeyName);
    final keyId = await store.read(keyIdName);
    if (databaseKey == null || keyId == null || keyId.isEmpty) {
      throw StateError('Initialize the encrypted clinical database before device registration.');
    }
    final validatedDatabaseKey = _decodeKey(databaseKey);
    validatedDatabaseKey.fillRange(0, validatedDatabaseKey.length, 0);

    var deviceId = await store.read(deviceIdName);
    if (deviceId == null || deviceId.isEmpty) {
      deviceId = _newUuid();
      await store.write(deviceIdName, deviceId);
      if (await store.read(deviceIdName) != deviceId) {
        throw StateError('Clinical device identity persistence failed.');
      }
    }

    var secret = await store.read(deviceSecretName);
    if (secret == null) {
      secret = base64UrlEncode(_randomBytes(keyLengthBytes)).replaceAll('=', '');
      await store.write(deviceSecretName, secret);
      if (await store.read(deviceSecretName) != secret) {
        await store.delete(deviceSecretName);
        throw StateError('Clinical device proof key persistence failed.');
      }
    }
    final validatedSecret = _decodeKey(secret);
    validatedSecret.fillRange(0, validatedSecret.length, 0);
    return secret;
  }

  Future<void> storeOfflineLease(String token) async {
    if (token.isEmpty || token.length > 8192) {
      throw ArgumentError.value(token.length, 'token.length', 'Invalid offline lease size.');
    }
    await store.write(offlineLeaseName, token);
    if (await store.read(offlineLeaseName) != token) {
      throw StateError('Offline lease could not be persisted in secure storage.');
    }
  }

  Future<String?> readOfflineLease() => store.read(offlineLeaseName);

  Future<void> clearOfflineLease() => store.delete(offlineLeaseName);

  /// Creates an encrypted key-recovery bundle. The returned recovery code is
  /// never saved. It must be displayed once and stored separately from the bundle.
  Future<ClinicalKeyRecoveryMaterial> createRecoveryMaterial() async {
    final encodedKey = await store.read(databaseKeyName);
    final keyId = await store.read(keyIdName);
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

  /// Restores a database key on a new device. Restore the encrypted database
  /// file only after this succeeds. Existing keys are never overwritten silently.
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
    if (await store.read(databaseKeyName) != null) {
      throw StateError('A clinical database key already exists on this device.');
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
    // A recovered database key belongs to a new installation identity.
    // Never carry over the old device proof key or its offline lease.
    await store.delete(deviceSecretName);
    await store.delete(offlineLeaseName);
    try {
      await store.write(databaseKeyName, encodedKey);
      await store.write(keyIdName, keyId);
      await store.write(deviceIdName, deviceId);

      if (await store.read(databaseKeyName) != encodedKey ||
          await store.read(keyIdName) != keyId ||
          await store.read(deviceIdName) != deviceId) {
        throw StateError('Recovered clinical key could not be persisted safely.');
      }
    } catch (_) {
      await store.delete(databaseKeyName);
      await store.delete(keyIdName);
      await store.delete(deviceIdName);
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
