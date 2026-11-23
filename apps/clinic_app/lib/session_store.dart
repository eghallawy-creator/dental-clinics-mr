import 'package:flutter_secure_storage/flutter_secure_storage.dart';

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
  const DentalSession({
    required this.apiBaseUrl,
    required this.accessToken,
    this.userId,
    this.clinicId,
    this.role,
    this.userName,
  });

  final String apiBaseUrl;
  final String accessToken;

  /// Non-secret identity metadata used to locate and authorize an offline
  /// database after process restart. The signed lease remains authoritative.
  final String? userId;
  final String? clinicId;
  final String? role;
  final String? userName;
}

/// Persists a short-lived access token, API origin and non-secret identity
/// metadata. Passwords and clinical records are never stored here.
class DentalSessionStore {
  const DentalSessionStore({
    SecureKeyValueStore storage = const FlutterSecureKeyValueStore(),
  }) : _storage = storage;

  static const _tokenKey = 'dental_clinic_mr.session.access_token.v1';
  static const _apiBaseUrlKey = 'dental_clinic_mr.session.api_base_url.v1';
  static const _userIdKey = 'dental_clinic_mr.session.user_id.v1';
  static const _clinicIdKey = 'dental_clinic_mr.session.clinic_id.v1';
  static const _roleKey = 'dental_clinic_mr.session.role.v1';
  static const _userNameKey = 'dental_clinic_mr.session.user_name.v1';

  final SecureKeyValueStore _storage;

  Future<void> save({
    required String apiBaseUrl,
    required String accessToken,
    String? userId,
    String? clinicId,
    String? role,
    String? userName,
  }) async {
    final normalizedUrl = apiBaseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (accessToken.trim().isEmpty) {
      throw ArgumentError.value(accessToken, 'accessToken', 'Must not be empty');
    }
    if (!_isAllowedApiBaseUrl(normalizedUrl)) {
      throw ArgumentError.value(
        apiBaseUrl,
        'apiBaseUrl',
        'HTTPS is required except for localhost loopback development URLs',
      );
    }

    await _storage.write(_tokenKey, accessToken);
    await _storage.write(_apiBaseUrlKey, normalizedUrl);
    await _writeOptional(_userIdKey, userId);
    await _writeOptional(_clinicIdKey, clinicId);
    await _writeOptional(_roleKey, role);
    await _writeOptional(_userNameKey, userName);
  }

  Future<void> _writeOptional(String key, String? value) async {
    if (value == null || value.trim().isEmpty) {
      await _storage.delete(key);
    } else {
      await _storage.write(key, value.trim());
    }
  }

  Future<DentalSession?> read() async {
    final token = await _storage.read(_tokenKey);
    final apiBaseUrl = await _storage.read(_apiBaseUrlKey);
    if (token == null || token.isEmpty || !_isAllowedApiBaseUrl(apiBaseUrl)) {
      await clear();
      return null;
    }
    return DentalSession(
      apiBaseUrl: apiBaseUrl!,
      accessToken: token,
      userId: await _storage.read(_userIdKey),
      clinicId: await _storage.read(_clinicIdKey),
      role: await _storage.read(_roleKey),
      userName: await _storage.read(_userNameKey),
    );
  }

  Future<void> clear() async {
    await _storage.delete(_tokenKey);
    await _storage.delete(_apiBaseUrlKey);
    await _storage.delete(_userIdKey);
    await _storage.delete(_clinicIdKey);
    await _storage.delete(_roleKey);
    await _storage.delete(_userNameKey);
  }

  static bool _isAllowedApiBaseUrl(String? value) {
    if (value == null || value.isEmpty) return false;
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.hasAuthority || uri.userInfo.isNotEmpty ||
        uri.query.isNotEmpty || uri.fragment.isNotEmpty) {
      return false;
    }
    if (uri.scheme == 'https') return true;
    final host = uri.host.toLowerCase();
    return uri.scheme == 'http' &&
        (host == 'localhost' || host == '127.0.0.1' || host == '::1');
  }
}
