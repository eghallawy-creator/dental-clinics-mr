import 'dart:async';

import 'package:powersync/powersync.dart' as ps;

import 'session_store.dart';

typedef DentalSyncApiCall = Future<dynamic> Function(
  String method,
  String path, [
  Map<String, dynamic>? input,
]);

/// Stores one random device UUID per signed-in staff account in OS secure storage.
/// The UUID is an enrollment identifier, not a hardware-backed device secret.
class DentalSyncDeviceIdStore {
  const DentalSyncDeviceIdStore(this.storage);

  final SecureKeyValueStore storage;
  static const _prefix = 'dental_clinic_mr.sync.device_id.v1.';

  static final _staffGuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}

  Future<String?> read(String staffId) async {
    final value = await storage.read(_key(staffId));
    if (value == null) return null;
    if (!_uuidPattern.hasMatch(value)) {
      throw StateError('Stored sync device identifier is invalid');
    }
    return value;
  }

  Future<String> getOrCreate(String staffId) async {
    final existing = await read(staffId);
    if (existing != null) return existing;

    final created = ps.uuid.v4();
    final key = _key(staffId);
    await storage.write(key, created);
    if (await storage.read(key) != created) {
      throw StateError('Sync device identifier storage verification failed');
    }
    return created;
  }

  Future<void> clear(String staffId) => storage.delete(_key(staffId));
}

/// Authenticates a read-only PowerSync connection through the Dental API.
/// The PowerSync SDK 2.6+ ConnectRequest.downloadOnly path deliberately has
/// no mutation uploader until a reviewed server-side write contract exists.
class DentalPowerSyncAuthenticator implements ps.Authenticator {
  DentalPowerSyncAuthenticator({
    required this.staffId,
    required this.deviceName,
    required this.deviceIds,
    required this.apiCall,
  }) {
    if (staffId.trim().isEmpty) {
      throw ArgumentError.value(staffId, 'staffId', 'Required');
    }
    if (deviceName.trim().isEmpty || deviceName.trim().length > 80) {
      throw ArgumentError.value(deviceName, 'deviceName', 'Must be 1–80 characters');
    }
  }

  final String staffId;
  final String deviceName;
  final DentalSyncDeviceIdStore deviceIds;
  final DentalSyncApiCall apiCall;

  ps.PowerSyncCredentials? _cached;
  Future<ps.PowerSyncCredentials>? _refreshing;
  bool _registered = false;

  /// Fetches and caches the initial credential bundle before ConnectRequest
  /// needs the PowerSync endpoint URL.
  Future<ps.PowerSyncCredentials> prepare() => _getCredentials();

  Future<ps.PowerSyncCredentials> _getCredentials() {
    final current = _cached;
    if (current != null &&
        current.expiresAt != null &&
        current.expiresAt!.isAfter(DateTime.now().add(const Duration(seconds: 30)))) {
      return Future.value(current);
    }

    _refreshing ??= _fetchCredentials()
        .then((credentials) {
          _cached = credentials;
          return credentials;
        })
        .whenComplete(() {
          _refreshing = null;
        });
    return _refreshing!;
  }

  Future<ps.PowerSyncCredentials> _fetchCredentials() async {
    final deviceId = await deviceIds.getOrCreate(staffId);
    if (!_registered) {
      await apiCall('POST', '/api/v1/sync/devices', {
        'deviceId': deviceId,
        'deviceName': deviceName.trim(),
      });
      _registered = true;
    }

    final response = await apiCall('POST', '/api/v1/sync/token', {
      'deviceId': deviceId,
    });
    if (response is! Map) {
      throw const FormatException('Invalid PowerSync credential response');
    }

    final token = response['token'];
    final endpoint = response['endpoint'];
    if (token is! String || token.isEmpty || endpoint is! String || endpoint.isEmpty) {
      throw const FormatException('PowerSync token or endpoint is missing');
    }

    final uri = Uri.tryParse(endpoint);
    final localDevelopment = uri != null &&
        uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '::1');
    if (uri == null || (uri.scheme != 'https' && !localDevelopment)) {
      throw const FormatException('PowerSync endpoint must use HTTPS');
    }

    final expiry = ps.PowerSyncCredentials.getExpiryDate(token);
    if (expiry == null || !expiry.isAfter(DateTime.now())) {
      throw const FormatException('PowerSync token is expired or has no expiry');
    }

    return ps.PowerSyncCredentials(
      endpoint: endpoint,
      token: token,
      userId: staffId,
      expiresAt: expiry,
    );
  }

  @override
  Future<String> resolveCredentials(Future<void> abortSignal) async {
    final result = await Future.any<ps.PowerSyncCredentials>([
      _getCredentials(),
      abortSignal.then<ps.PowerSyncCredentials>(
        (_) => throw StateError('PowerSync credential request was aborted'),
      ),
    ]);
    return result.token;
  }

  @override
  void invalidateCredentials() {
    _cached = null;
  }

  /// Revoke this staff account's enrolled device. Call after disconnecting and
  /// clearing the local clinical database; a failed network call keeps the ID
  /// so the revocation can be retried.
  Future<void> revokeCurrentDevice() async {
    final deviceId = await deviceIds.read(staffId);
    if (deviceId == null) return;

    await apiCall('DELETE', '/api/v1/sync/devices/$deviceId');
    await deviceIds.clear(staffId);
    _cached = null;
    _registered = false;
  }

  /// Connects only the download side. No local clinical mutation can be
  /// uploaded through this connector.
  Future<void> connectReadOnly(ps.PowerSyncDatabase database) async {
    final credentials = await prepare();
    await database.connect(
      connector: ps.ConnectRequest.downloadOnly(
        endpoint: credentials.endpoint,
        authenticator: this,
      ),
    );
  }
}
,
  );
  static final _uuidPattern = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89aAbB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}

  Future<String?> read(String staffId) async {
    final value = await storage.read(_key(staffId));
    if (value == null) return null;
    if (!_uuidPattern.hasMatch(value)) {
      throw StateError('Stored sync device identifier is invalid');
    }
    return value;
  }

  Future<String> getOrCreate(String staffId) async {
    final existing = await read(staffId);
    if (existing != null) return existing;

    final created = ps.uuid.v4();
    final key = _key(staffId);
    await storage.write(key, created);
    if (await storage.read(key) != created) {
      throw StateError('Sync device identifier storage verification failed');
    }
    return created;
  }

  Future<void> clear(String staffId) => storage.delete(_key(staffId));
}

/// Authenticates a read-only PowerSync connection through the Dental API.
/// The PowerSync SDK 2.6+ ConnectRequest.downloadOnly path deliberately has
/// no mutation uploader until a reviewed server-side write contract exists.
class DentalPowerSyncAuthenticator implements ps.Authenticator {
  DentalPowerSyncAuthenticator({
    required this.staffId,
    required this.deviceName,
    required this.deviceIds,
    required this.apiCall,
  }) {
    if (staffId.trim().isEmpty) {
      throw ArgumentError.value(staffId, 'staffId', 'Required');
    }
    if (deviceName.trim().isEmpty || deviceName.trim().length > 80) {
      throw ArgumentError.value(deviceName, 'deviceName', 'Must be 1–80 characters');
    }
  }

  final String staffId;
  final String deviceName;
  final DentalSyncDeviceIdStore deviceIds;
  final DentalSyncApiCall apiCall;

  ps.PowerSyncCredentials? _cached;
  Future<ps.PowerSyncCredentials>? _refreshing;
  bool _registered = false;

  /// Fetches and caches the initial credential bundle before ConnectRequest
  /// needs the PowerSync endpoint URL.
  Future<ps.PowerSyncCredentials> prepare() => _getCredentials();

  Future<ps.PowerSyncCredentials> _getCredentials() {
    final current = _cached;
    if (current != null &&
        current.expiresAt != null &&
        current.expiresAt!.isAfter(DateTime.now().add(const Duration(seconds: 30)))) {
      return Future.value(current);
    }

    _refreshing ??= _fetchCredentials()
        .then((credentials) {
          _cached = credentials;
          return credentials;
        })
        .whenComplete(() {
          _refreshing = null;
        });
    return _refreshing!;
  }

  Future<ps.PowerSyncCredentials> _fetchCredentials() async {
    final deviceId = await deviceIds.getOrCreate(staffId);
    if (!_registered) {
      await apiCall('POST', '/api/v1/sync/devices', {
        'deviceId': deviceId,
        'deviceName': deviceName.trim(),
      });
      _registered = true;
    }

    final response = await apiCall('POST', '/api/v1/sync/token', {
      'deviceId': deviceId,
    });
    if (response is! Map) {
      throw const FormatException('Invalid PowerSync credential response');
    }

    final token = response['token'];
    final endpoint = response['endpoint'];
    if (token is! String || token.isEmpty || endpoint is! String || endpoint.isEmpty) {
      throw const FormatException('PowerSync token or endpoint is missing');
    }

    final uri = Uri.tryParse(endpoint);
    final localDevelopment = uri != null &&
        uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '::1');
    if (uri == null || (uri.scheme != 'https' && !localDevelopment)) {
      throw const FormatException('PowerSync endpoint must use HTTPS');
    }

    final expiry = ps.PowerSyncCredentials.getExpiryDate(token);
    if (expiry == null || !expiry.isAfter(DateTime.now())) {
      throw const FormatException('PowerSync token is expired or has no expiry');
    }

    return ps.PowerSyncCredentials(
      endpoint: endpoint,
      token: token,
      userId: staffId,
      expiresAt: expiry,
    );
  }

  @override
  Future<String> resolveCredentials(Future<void> abortSignal) async {
    final result = await Future.any<ps.PowerSyncCredentials>([
      _getCredentials(),
      abortSignal.then<ps.PowerSyncCredentials>(
        (_) => throw StateError('PowerSync credential request was aborted'),
      ),
    ]);
    return result.token;
  }

  @override
  void invalidateCredentials() {
    _cached = null;
  }

  /// Revoke this staff account's enrolled device. Call after disconnecting and
  /// clearing the local clinical database; a failed network call keeps the ID
  /// so the revocation can be retried.
  Future<void> revokeCurrentDevice() async {
    final deviceId = await deviceIds.read(staffId);
    if (deviceId == null) return;

    await apiCall('DELETE', '/api/v1/sync/devices/$deviceId');
    await deviceIds.clear(staffId);
    _cached = null;
    _registered = false;
  }

  /// Connects only the download side. No local clinical mutation can be
  /// uploaded through this connector.
  Future<void> connectReadOnly(ps.PowerSyncDatabase database) async {
    final credentials = await prepare();
    await database.connect(
      connector: ps.ConnectRequest.downloadOnly(
        endpoint: credentials.endpoint,
        authenticator: this,
      ),
    );
  }
}
,
  );

  String _key(String staffId) {
    final normalized = staffId.trim().toLowerCase();
    if (!_staffGuidPattern.hasMatch(normalized)) {
      throw ArgumentError.value(staffId, 'staffId', 'A staff GUID is required');
    }
    return _prefix + normalized;
  }

  Future<String?> read(String staffId) async {
    final value = await storage.read(_key(staffId));
    if (value == null) return null;
    if (!_uuidPattern.hasMatch(value)) {
      throw StateError('Stored sync device identifier is invalid');
    }
    return value;
  }

  Future<String> getOrCreate(String staffId) async {
    final existing = await read(staffId);
    if (existing != null) return existing;

    final created = ps.uuid.v4();
    final key = _key(staffId);
    await storage.write(key, created);
    if (await storage.read(key) != created) {
      throw StateError('Sync device identifier storage verification failed');
    }
    return created;
  }

  Future<void> clear(String staffId) => storage.delete(_key(staffId));
}

/// Authenticates a read-only PowerSync connection through the Dental API.
/// The PowerSync SDK 2.6+ ConnectRequest.downloadOnly path deliberately has
/// no mutation uploader until a reviewed server-side write contract exists.
class DentalPowerSyncAuthenticator implements ps.Authenticator {
  DentalPowerSyncAuthenticator({
    required this.staffId,
    required this.deviceName,
    required this.deviceIds,
    required this.apiCall,
  }) {
    if (staffId.trim().isEmpty) {
      throw ArgumentError.value(staffId, 'staffId', 'Required');
    }
    if (deviceName.trim().isEmpty || deviceName.trim().length > 80) {
      throw ArgumentError.value(deviceName, 'deviceName', 'Must be 1–80 characters');
    }
  }

  final String staffId;
  final String deviceName;
  final DentalSyncDeviceIdStore deviceIds;
  final DentalSyncApiCall apiCall;

  ps.PowerSyncCredentials? _cached;
  Future<ps.PowerSyncCredentials>? _refreshing;
  bool _registered = false;

  /// Fetches and caches the initial credential bundle before ConnectRequest
  /// needs the PowerSync endpoint URL.
  Future<ps.PowerSyncCredentials> prepare() => _getCredentials();

  Future<ps.PowerSyncCredentials> _getCredentials() {
    final current = _cached;
    if (current != null &&
        current.expiresAt != null &&
        current.expiresAt!.isAfter(DateTime.now().add(const Duration(seconds: 30)))) {
      return Future.value(current);
    }

    _refreshing ??= _fetchCredentials()
        .then((credentials) {
          _cached = credentials;
          return credentials;
        })
        .whenComplete(() {
          _refreshing = null;
        });
    return _refreshing!;
  }

  Future<ps.PowerSyncCredentials> _fetchCredentials() async {
    final deviceId = await deviceIds.getOrCreate(staffId);
    if (!_registered) {
      await apiCall('POST', '/api/v1/sync/devices', {
        'deviceId': deviceId,
        'deviceName': deviceName.trim(),
      });
      _registered = true;
    }

    final response = await apiCall('POST', '/api/v1/sync/token', {
      'deviceId': deviceId,
    });
    if (response is! Map) {
      throw const FormatException('Invalid PowerSync credential response');
    }

    final token = response['token'];
    final endpoint = response['endpoint'];
    if (token is! String || token.isEmpty || endpoint is! String || endpoint.isEmpty) {
      throw const FormatException('PowerSync token or endpoint is missing');
    }

    final uri = Uri.tryParse(endpoint);
    final localDevelopment = uri != null &&
        uri.scheme == 'http' &&
        (uri.host == 'localhost' || uri.host == '127.0.0.1' || uri.host == '::1');
    if (uri == null || (uri.scheme != 'https' && !localDevelopment)) {
      throw const FormatException('PowerSync endpoint must use HTTPS');
    }

    final expiry = ps.PowerSyncCredentials.getExpiryDate(token);
    if (expiry == null || !expiry.isAfter(DateTime.now())) {
      throw const FormatException('PowerSync token is expired or has no expiry');
    }

    return ps.PowerSyncCredentials(
      endpoint: endpoint,
      token: token,
      userId: staffId,
      expiresAt: expiry,
    );
  }

  @override
  Future<String> resolveCredentials(Future<void> abortSignal) async {
    final result = await Future.any<ps.PowerSyncCredentials>([
      _getCredentials(),
      abortSignal.then<ps.PowerSyncCredentials>(
        (_) => throw StateError('PowerSync credential request was aborted'),
      ),
    ]);
    return result.token;
  }

  @override
  void invalidateCredentials() {
    _cached = null;
  }

  /// Revoke this staff account's enrolled device. Call after disconnecting and
  /// clearing the local clinical database; a failed network call keeps the ID
  /// so the revocation can be retried.
  Future<void> revokeCurrentDevice() async {
    final deviceId = await deviceIds.read(staffId);
    if (deviceId == null) return;

    await apiCall('DELETE', '/api/v1/sync/devices/$deviceId');
    await deviceIds.clear(staffId);
    _cached = null;
    _registered = false;
  }

  /// Connects only the download side. No local clinical mutation can be
  /// uploaded through this connector.
  Future<void> connectReadOnly(ps.PowerSyncDatabase database) async {
    final credentials = await prepare();
    await database.connect(
      connector: ps.ConnectRequest.downloadOnly(
        endpoint: credentials.endpoint,
        authenticator: this,
      ),
    );
  }
}
