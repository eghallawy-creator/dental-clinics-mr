import 'dart:async';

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
  DateTime? _nextLeaseRenewalAttempt;

  bool get isOnlineSyncEnabled => connector != null;
  bool get isDatabaseOpen => database.isOpen;
  Future<bool> get isOfflineReady => database.isOfflineReady();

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
    final databaseFileExists = await ClinicalOfflineDatabase.hasDatabaseArtifacts(databasePath);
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
      clinicId: clinicId,
      userId: userId,
      loadDeviceSecret: keyVault.loadOrCreateDeviceSecret,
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
    final databaseFileExists = await ClinicalOfflineDatabase.hasDatabaseArtifacts(databasePath);
    if (!databaseFileExists) {
      throw StateError('No previously synchronized clinical database exists on this device.');
    }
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
    if (!await database.isOfflineReady()) {
      await database.close();
      throw StateError('The first clinical sync has not completed; offline access is not ready.');
    }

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
      const Duration(minutes: 1),
      (_) => unawaited(_checkLeaseAndRenew()),
    );
  }

  Future<void> _checkLeaseAndRenew() async {
    if (_closed || _leaseCheckInProgress || !database.isOpen) return;
    _leaseCheckInProgress = true;
    try {
      final now = DateTime.now().toUtc();
      OfflineLeaseClaims claims;
      try {
        claims = await leaseManager.verifyStoredLease(now: now);
      } catch (_) {
        if (connector != null) {
          try {
            await leaseManager.renewIfNeeded(now: now);
            return;
          } catch (_) {
            // If renewal is unavailable, the local expiry check below locks
            // an expired lease but preserves a still-valid one.
          }
        }
        await _lockIfLeaseInvalid();
        return;
      }

      final remaining = claims.expiresAt.difference(now);
      final renewalDue = _nextLeaseRenewalAttempt == null ||
          !now.isBefore(_nextLeaseRenewalAttempt!);
      if (connector != null &&
          remaining <= const Duration(hours: 6) &&
          renewalDue) {
        try {
          await leaseManager.issueOfflineLease(now: now);
          _nextLeaseRenewalAttempt = null;
        } catch (_) {
          _nextLeaseRenewalAttempt = now.add(const Duration(minutes: 30));
          await _lockIfLeaseInvalid();
        }
      }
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

  Future<void> _waitForFirstSyncAndMarkReady() async {
    final firstSync = database.database.waitForFirstSync();
    unawaited(firstSync.then((_) async {
      if (!_closed && database.isOpen) {
        await database.markOfflineReady();
      }
    }).catchError((Object _) {}));
    try {
      await firstSync.timeout(const Duration(seconds: 60));
      if (!_closed && database.isOpen) await database.markOfflineReady();
    } catch (_) {
      if (!await database.isOfflineReady()) rethrow;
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
    await _waitForFirstSyncAndMarkReady();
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
