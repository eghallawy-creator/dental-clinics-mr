import 'dart:io';

import 'api.dart';
import 'clinical_device_key_vault.dart';
import 'clinical_offline_database.dart';
import 'dental_powersync_connector.dart';
import 'offline_lease.dart';

/// Coordinates authenticated app lifecycle, encrypted local storage and sync.
///
/// The app should call startOnline after a successful API login and startOffline
/// when the device has no network. Both paths require a valid device-bound
/// offline lease before opening any clinical rows.
class ClinicalSyncSession {
  ClinicalSyncSession._({
    required this.database,
    required this.leaseManager,
    required this.connector,
  });

  final ClinicalOfflineDatabase database;
  final OfflineLeaseManager leaseManager;
  final DentalPowerSyncConnector? connector;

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
      database: database,
      leaseManager: leaseManager,
      connector: connector,
    );

    // The caller stores this session before starting background replication,
    // so a fast 401/403 callback can lock the correct workspace.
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

    return ClinicalSyncSession._(
      database: database,
      leaseManager: leaseManager,
      connector: null,
    );
  }

  Future<void> pauseSync() => database.disconnect();

  Future<void> resumeOnlineSync() async {
    final activeConnector = connector;
    if (activeConnector == null) {
      throw StateError('This session was opened in offline-only mode.');
    }
    await leaseManager.verifyStoredLease();
    await database.database.connect(connector: activeConnector);
  }

  /// Closes the database but keeps the lease in secure storage. Use this when
  /// the app is backgrounded or its process is being shut down.
  Future<void> close() async {
    await database.close();
  }

  /// Logout clears the lease. Optional cache clearing is refused while uploads
  /// or unresolved conflicts remain, preventing silent loss of offline edits.
  Future<void> logout({bool clearLocalCache = false}) async {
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
