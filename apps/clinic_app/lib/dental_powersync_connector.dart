import 'dart:convert';

import 'package:powersync/powersync.dart' as ps;

import 'api.dart';

/// Production-style connector boundary for the Dental API and PowerSync Service.
///
/// Downloads use a five-minute PowerSync-only JWT. Uploads use the normal
/// authenticated Dental API access token and are applied by .NET domain rules.
/// The first server upload lane supports patient create/update only.
class DentalPowerSyncConnector extends ps.PowerSyncBackendConnector {
  DentalPowerSyncConnector({
    required this.api,
    required String powerSyncEndpoint,
    required this.deviceId,
    this.onDeviceRejected,
  }) : powerSyncEndpoint = _normalizeEndpoint(powerSyncEndpoint) {
    final uri = Uri.tryParse(this.powerSyncEndpoint);
    if (uri == null || !uri.hasAuthority || uri.host.isEmpty ||
        uri.userInfo.isNotEmpty || uri.query.isNotEmpty || uri.fragment.isNotEmpty ||
        (uri.scheme != 'https' &&
            !(uri.scheme == 'http' &&
                (uri.host == 'localhost' ||
                    uri.host == '127.0.0.1' ||
                    uri.host == '::1')))) {
      throw ArgumentError.value(
        powerSyncEndpoint,
        'powerSyncEndpoint',
        'HTTPS is required except for localhost loopback development URLs.',
      );
    }
  }

  final DentalApi api;
  final String powerSyncEndpoint;
  final String deviceId;
  final Future<void> Function()? onDeviceRejected;

  static String _normalizeEndpoint(String value) {
    var normalized = value.trim();
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  @override
  Future<ps.PowerSyncCredentials?> fetchCredentials() async {
    if (api.accessToken == null || api.accessToken!.isEmpty) {
      return null;
    }

    final me = await api.call('GET', '/api/v1/me') as Map<String, dynamic>;
    if (me['id'] is! String) {
      throw StateError('The authenticated API identity has no user ID.');
    }

    final Map<String, dynamic> response;
    try {
      response = await api.call(
        'POST',
        '/api/v1/sync/token',
        {'deviceId': deviceId},
      ) as Map<String, dynamic>;
    } on DentalApiException catch (exception) {
      final errorCode = exception.body is Map
          ? (exception.body as Map)['error']
          : null;
      if (exception.statusCode == 403 && errorCode == 'device_not_active') {
        await onDeviceRejected?.call();
      }
      rethrow;
    }
    if (response['deviceId'] != deviceId) {
      throw StateError('The API returned a sync token for a different device.');
    }
    if (response['endpoint'] != powerSyncEndpoint) {
      throw StateError('The API and app PowerSync endpoint configuration do not match.');
    }
    if (response['audience'] != 'dental-powersync') {
      throw StateError('The API returned a token for an unexpected audience.');
    }
    final token = response['accessToken'];
    final lifetime = response['expiresInSeconds'];
    if (token is! String || token.isEmpty || lifetime is! int ||
        lifetime < 1 || lifetime > 300) {
      throw StateError('The API returned invalid PowerSync credentials.');
    }

    return ps.PowerSyncCredentials(
      endpoint: powerSyncEndpoint,
      token: token,
      userId: me['id'] as String,
      expiresAt: DateTime.now().add(Duration(seconds: lifetime)),
    );
  }

  @override
  Future<void> uploadData(ps.PowerSyncDatabase database) async {
    while (true) {
      final transaction = await database.getNextCrudTransaction();
      if (transaction == null) return;

      final clientId = await database.getClientId();
      final operations = transaction.crud.map((entry) => <String, dynamic>{
        'opId': entry.clientId,
        'op': entry.op.toJson(),
        'table': entry.table,
        'id': entry.id,
        'data': entry.opData,
        'previousValues': entry.previousValues,
      }).toList(growable: false);

      try {
        final response = await api.call('POST', '/api/v1/sync/upload', {
          'clientId': clientId,
          'deviceId': deviceId,
          'operations': operations,
        }) as Map<String, dynamic>;

        if (response['acceptedCount'] != operations.length) {
          throw StateError('The server did not acknowledge the complete sync transaction.');
        }

        // Never clear the PowerSync CRUD queue before the server has committed it.
        await transaction.complete();
      } on DentalApiException catch (exception) {
        final body = exception.body is Map
            ? Map<String, dynamic>.from(exception.body as Map)
            : <String, dynamic>{};
        if (exception.statusCode == 403 && body['error'] == 'device_not_active') {
          await onDeviceRejected?.call();
          rethrow;
        }

        if (exception.statusCode == 409 &&
            body['error'] == 'sync_retry_same_transaction') {
          // Transient serialization/concurrency conflict: keep the CRUD queue.
          rethrow;
        }

        if (exception.statusCode == 409 || exception.statusCode == 422) {
          await _persistRejectedTransaction(
            database,
            transaction,
            body,
          );
          // The full local mutation is now durable in sync_conflicts. The
          // server has either rejected it or returned its current version.
          await transaction.complete();
          continue;
        }

        // Network, authentication, server and permission failures remain queued.
        rethrow;
      }
    }
  }

  Future<void> _persistRejectedTransaction(
    ps.PowerSyncDatabase database,
    ps.CrudTransaction transaction,
    Map<String, dynamic> response,
  ) async {
    final conflictList = response['conflicts'] is List
        ? (response['conflicts'] as List)
        : const <dynamic>[];

    for (final entry in transaction.crud) {
      Map<String, dynamic>? serverConflict;
      for (final candidate in conflictList) {
        if (candidate is Map &&
            candidate['table'] == entry.table &&
            candidate['id'] == entry.id) {
          serverConflict = Map<String, dynamic>.from(candidate);
          break;
        }
      }

      final reason = serverConflict?['reason']?.toString() ??
          response['error']?.toString() ??
          'sync_rejected';

      await database.execute(
        'INSERT INTO sync_conflicts '
        '(id, table_name, record_id, reason, local_payload_json, server_payload_json, created_at) '
        'VALUES (?, ?, ?, ?, ?, ?, ?)',
        [
          ps.uuid.v4(),
          entry.table,
          entry.id,
          reason,
          jsonEncode(entry.toJson()),
          jsonEncode(serverConflict ?? response),
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    }
  }
}
