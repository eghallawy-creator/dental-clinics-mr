import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Narrow interface so the demo vault can be tested without a device/keychain.
abstract class DeviceSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// OS-backed implementation: Android/Apple/Windows/Linux use the plugin's
/// platform provider. The browser is intentionally unsupported for this demo.
class PlatformDeviceSecretStore implements DeviceSecretStore {
  const PlatformDeviceSecretStore();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();

  static void _checkPlatform() {
    if (kIsWeb) {
      throw UnsupportedError('Secure device-key lab is unavailable on web');
    }
  }

  @override
  Future<String?> read(String key) {
    _checkPlatform();
    return _storage.read(key: key);
  }

  @override
  Future<void> write(String key, String value) {
    _checkPlatform();
    return _storage.write(key: key, value: value);
  }

  @override
  Future<void> delete(String key) {
    _checkPlatform();
    return _storage.delete(key: key);
  }
}

/// Strictly synthetic-only demo key. This is NOT connected to login tokens,
/// PowerSync SQLite, PHI encryption or the real clinical data model.
///
/// The key is deliberately never exposed by public methods, saved to ordinary
/// app preferences, printed, or sent over HTTP.
class SyntheticDeviceKeyVault {
  SyntheticDeviceKeyVault(this.store);

  final DeviceSecretStore store;
  static const String keyName = 'dental-mr.synthetic.v1.device-key';
  static const int lengthBytes = 32;

  static void _validateStored(String value) {
    try {
      final decoded = base64Url.decode(value);
      if (decoded.length == lengthBytes) return;
    } on FormatException {
      // An invalid stored value is a hard error: do not silently rotate it.
    }
    throw StateError('The synthetic device key cannot be decoded');
  }

  Future<bool> hasValidKey() async {
    final saved = await store.read(keyName);
    if (saved == null) return false;
    _validateStored(saved);
    return true;
  }

  /// Creates a random 256-bit demo key exactly once.
  /// Missing/corrupted stored data is never interpreted as a real clinical key.
  Future<void> createIfMissing() async {
    final saved = await store.read(keyName);
    if (saved != null) {
      _validateStored(saved);
      return;
    }
    final random = Random.secure();
    final bytes = List<int>.generate(
      lengthBytes, (_) => random.nextInt(256), growable: false);
    final encoded = base64UrlEncode(bytes);
    await store.write(keyName, encoded);
    // Fail closed if the plugin did not actually persist this value.
    final verified = await store.read(keyName);
    if (verified != encoded) {
      throw StateError('Synthetic device key storage verification failed');
    }
  }

  Future<void> clearDemoKey() => store.delete(keyName);
}
