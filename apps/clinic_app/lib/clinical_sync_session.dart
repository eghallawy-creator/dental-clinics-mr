import 'dart:async';
import 'dart:io';

import 'api.dart';
import 'clinical_device_key_vault.dart';
import 'clinical_offline_database.dart';
import 'dental_powersync_connector.dart';
import 'offline_lease.dart';

/// Coordinates authenticated app lifecycle, encrypted local storage and sync.
/// All local clinical reads remain gated by the signed device-bound lease.
class ClinicalSyncSession {
  ClinicalSyncSession._({
    required this.api,
    required this.database,
    required this.leaseManager,
    required this.connector,
  });

  final DentalApi api;
  final ClinicalOfflineDatabase database;
  final OfflineLeaseManager leaseManager;
  final DentalPowerSyncConnector? connector;

  Timer? _leaseMonitor;
  bool _leaseCheckInProgress = false;
  bool _closed = false;

  bool get isOnlineSyncEnabled => connector != null;
  bool get isDatabaseOpen => database.isOpen;

  static Future<ClinicalSyncSession> startOnline({
    required String databasePath,
    required DentalApi api,
    required ClinicalDeviceKeyVault keyVault,
    required String userId,
    required String clinicId,
    required String role,
    required String deviceName,
    required String powerSyncEndpoint,
  }) async {
    final databaseFileExists = await File(databasePath).exists();
    final keys = await keyVault.loadOrCreate(
      databaseFileExists: databaseFileExists,
    );
    final leaseManager = OfflineLeaseManager(
      api: api,
      keyVault: keyVault,
      deviceId: keys.deviceId,
      userId: userId,
      clinicId: clinicId,
      role: role,
    );

    await leaseManager.registerDevice(deviceName);
    await leaseManager.issueOfflineLease();

    final guard = ClinicalOfflineAccessGuard(leaseManager);
    final database = ClinicalOfflineDatabase(
      path: databasePath,
      keyVault: keyVault,
      authorizeOpen: guard.authorizeOpen,
    );
    await database.open();

    final connector = DentalPowerSyncConnector(
      api: api,
      powerSyncEndpoint: powerSyncEndpoint,
      deviceId: leaseManager.deviceId,
      onDeviceRejected: () async {
        await leaseManager.clear();
        api.onUnauthorized?.call();
      },
    );
    final session = ClinicalSyncSession._(
      api: api,
      database: database,
      leaseManager: leaseManager,
      connector: connector,
    );
    session._startLeaseMonitor();
    return session;
  }

  static Future<ClinicalSyncSession> startOffline({
    required String databasePath,
    required DentalApi api,
    required ClinicalDeviceKeyVault keyVault,
    required String userId,
    required String clinicId,
    required String role,
  }) async {
    final databaseFileExists = await File(databasePath).exists();
    final keys = await keyVault.loadOrCreate(
      databaseFileExists: databaseFileExists,
    );
    final leaseManager = OfflineLeaseManager(
      api: api,
      keyVault: keyVault,
      deviceId: keys.deviceId,
      userId: userId,
      clinicId: clinicId,
      role: role,
    );
    final guard = ClinicalOfflineAccessGuard(leaseManager);
    final database = ClinicalOfflineDatabase(
      path: databasePath,
      keyVault: keyVault,
      authorizeOpen: guard.authorizeOpen,
    );
    await database.open();

    final session = ClinicalSyncSession._(
      api: api,
      database: database,
      leaseManager: leaseManager,
      connector: null,
    );
    session._startLeaseMonitor();
    return session;
  }

  void _startLeaseMonitor() {
    _leaseMonitor?.cancel();
    _leaseMonitor = Timer.periodic(
      const Duration(minutes: 5),
      (_) => unawaited(_checkLeaseAndRenew()),
    );
  }

  Future<void> _checkLeaseAndRenew() async {
    if (_closed || _leaseCheckInProgress || !database.isOpen) return;
    _leaseCheckInProgress = true;
    try {
      final claims = await leaseManager.verifyStoredLease();
      final remaining = claims.expiresAt.difference(DateTime.now().toUtc());
      if (connector != null && remaining <= const Duration(hours: 6)) {
        await leaseManager.issueOfflineLease();
      }
    } catch (_) {
      // If online, try to replace an expired/corrupt lease through the
      // authenticated device-proof endpoint. A network failure does not
      // revoke a still-valid lease.
      if (connector != null) {
        try {
          await leaseManager.renewIfNeeded();
          return;
        } catch (_) {
          // The final local verification below decides whether access expired.
        }
      }
      await _lockIfLeaseInvalid();
    } finally {
      _leaseCheckInProgress = false;
    }
  }

  Future<void> _lockIfLeaseInvalid() async {
    try {
      await leaseManager.verifyStoredLease();
      return;
    } catch (_) {
      await leaseManager.clear();
      try {
        await database.disconnect();
      } catch (_) {}
      try {
        await database.close();
      } catch (_) {}
      api.onUnauthorized?.call();
    }
  }

  Future<void> pauseSync() => database.disconnect();

  Future<void> resumeOnlineSync() async {
    if (_closed) throw StateError('The clinical session is closed.');
    final activeConnector = connector;
    if (activeConnector == null) {
      throw StateError('This session was opened in offline-only mode.');
    }
    await leaseManager.renewIfNeeded();
    await database.database.connect(connector: activeConnector);
    _startLeaseMonitor();
  }

  /// Closes the database but keeps the lease in secure storage. Use this when
  /// the app is backgrounded or its process is being shut down.
  Future<void> close() async {
    _closed = true;
    _leaseMonitor?.cancel();
    _leaseMonitor = null;
    await database.close();
  }

  /// Logout clears the lease. Optional cache clearing is refused while uploads
  /// or unresolved conflicts remain, preventing silent loss of offline edits.
  Future<void> logout({bool clearLocalCache = false}) async {
    _closed = true;
    _leaseMonitor?.cancel();
    _leaseMonitor = null;
    try {
      await database.disconnect();
      if (clearLocalCache) {
        await database.disconnectAndClear();
      }
    } finally {
      try {
        await database.close();
      } finally {
        await leaseManager.clear();
      }
    }
  }
}
