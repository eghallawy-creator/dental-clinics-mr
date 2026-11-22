import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'api_origin.dart';

/// Narrow interface keeps the session vault testable without a platform channel.
abstract interface class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// OS-backed implementation: Android Keystore, Apple Keychain, and supported
/// platform secure-storage providers from flutter_secure_storage.
class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  const FlutterSecureKeyValueStore({
    FlutterSecureStorage storage = const FlutterSecureStorage(),
  }) : _storage = storage;

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

class DentalSession {
  const DentalSession({required this.apiBaseUrl, required this.accessToken});

  final String apiBaseUrl;
  final String accessToken;
}

/// Persists only the short-lived access token and its API origin.
/// Passwords and clinical records are deliberately never stored here.
class DentalSessionStore {
  const DentalSessionStore({
    SecureKeyValueStore storage = const FlutterSecureKeyValueStore(),
  }) : _storage = storage;

  static const _sessionKey = 'dental_clinic_mr.session.bound.v2';
  static const _tokenKey = 'dental_clinic_mr.session.access_token.v1';
  static const _apiBaseUrlKey = 'dental_clinic_mr.session.api_base_url.v1';

  final SecureKeyValueStore _storage;

  Future<void> save({
    required String apiBaseUrl,
    required String accessToken,
  }) async {
    final normalizedUrl = normalizeApiBaseUrl(apiBaseUrl);
    if (accessToken.trim().isEmpty)
      throw ArgumentError('An access token is required.');
    // One secure-storage entry prevents a partial update from pairing a token
    // with a different server origin. Legacy split entries are never restored.
    await _storage.write(
      _sessionKey,
      jsonEncode({'apiBaseUrl': normalizedUrl, 'accessToken': accessToken}),
    );
  }

  Future<DentalSession?> read() async {
    final encoded = await _storage.read(_sessionKey);
    if (encoded != null) {
      try {
        final entry = jsonDecode(encoded);
        if (entry is Map &&
            entry['apiBaseUrl'] is String &&
            entry['accessToken'] is String &&
            (entry['accessToken'] as String).trim().isNotEmpty) {
          return DentalSession(
            apiBaseUrl: normalizeApiBaseUrl(entry['apiBaseUrl'] as String),
            accessToken: entry['accessToken'] as String,
          );
        }
      } on FormatException {
        // Corrupt state is discarded, never interpreted as credentials.
      } on ArgumentError {
        // A saved insecure origin is not an authenticated session.
      }
    }
    await clear();
    return null;
  }

  Future<void> clear() async {
    // Attempt every deletion even if one provider operation fails.
    await Future.wait([
      _storage.delete(_sessionKey),
      _storage.delete(_tokenKey),
      _storage.delete(_apiBaseUrlKey),
    ]);
  }
}
