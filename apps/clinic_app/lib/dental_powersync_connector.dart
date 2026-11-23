import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:powersync/powersync.dart' as ps;

import 'api.dart';

/// Production connector: RS256 credentials are download-only; authenticated
/// Dental API requests perform the validated, tenant-scoped mutation upload.
class DentalPowerSyncConnector extends ps.PowerSyncBackendConnector {
  DentalPowerSyncConnector({
    required this.api,
    required String powerSyncEndpoint,
    required this.deviceId,
    required this.clinicId,
    required this.userId,
    required this.loadDeviceSecret,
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
  final String clinicId;
  final String userId;
  final Future<String> Function() loadDeviceSecret;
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
    if (api.accessToken == null || api.accessToken!.isEmpty) return null;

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

  int _transactionId(ps.CrudTransaction transaction, ps.CrudEntry entry) =>
      entry.transactionId ?? transaction.transactionId ?? -entry.clientId;

  Future<String> _operationId(
    ps.PowerSyncDatabase database,
    String clientId,
    int transactionId,
    ps.CrudEntry entry,
  ) async {
    final rows = await database.getAll(
      'SELECT operation_id FROM sync_operation_metadata '
      'WHERE client_id = ? AND transaction_id = ? AND client_operation_id = ? LIMIT 1',
      [clientId, transactionId, entry.clientId],
    );
    if (rows.isNotEmpty) {
      final value = rows.single['operation_id']?.toString();
      if (value == null || !_isUuid(value)) {
        throw StateError('Stored PowerSync operation identity is invalid.');
      }
      return value;
    }

    final operationId = ps.uuid.v4();
    await database.execute(
      'INSERT INTO sync_operation_metadata '
      '(id, client_id, transaction_id, client_operation_id, operation_id, created_at) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      [
        ps.uuid.v4(),
        clientId,
        transactionId,
        entry.clientId,
        operationId,
        DateTime.now().toUtc().toIso8601String(),
      ],
    );
    return operationId;
  }

  bool _isUuid(String value) =>
      RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[1-8][0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$')
          .hasMatch(value);

  Future<void> _deleteOperationIds(
    ps.PowerSyncDatabase database,
    String clientId,
    ps.CrudTransaction transaction,
  ) async {
    for (final entry in transaction.crud) {
      await database.execute(
        'DELETE FROM sync_operation_metadata '
        'WHERE client_id = ? AND transaction_id = ? AND client_operation_id = ?',
        [clientId, _transactionId(transaction, entry), entry.clientId],
      );
    }
  }

  String _canonicalJson(Object? value) {
    if (value is Map) {
      final entries = value.entries
          .map((entry) => MapEntry(entry.key.toString(), entry.value))
          .toList()
        ..sort((a, b) => a.key.compareTo(b.key));
      return '{${entries.map((entry) =>
          '${jsonEncode(entry.key)}:${_canonicalJson(entry.value)}').join(',')}}';
    }
    if (value is List) {
      return '[${value.map(_canonicalJson).join(',')}]';
    }
    return jsonEncode(value);
  }

  String _payloadHash(Map<String, dynamic> operation) {
    final canonical = '{'
        '"OpId":${_canonicalJson(operation['opId'])},'
        '"OperationId":${jsonEncode(operation['operationId'])},'
        '"Op":${_canonicalJson(operation['op'])},'
        '"Table":${_canonicalJson(operation['table'])},'
        '"Id":${_canonicalJson(operation['id'])},'
        '"Data":${_canonicalJson(operation['data'])},'
        '"PreviousValues":${_canonicalJson(operation['previousValues'])}'
        '}';
    return sha256.convert(utf8.encode(canonical)).toString().toUpperCase();
  }

  Future<Map<String, Object>> _createUploadProof(
    String clientId,
    List<Map<String, dynamic>> operations,
  ) async {
    final operationHashes = operations.map(_payloadHash).join('\n');
    final batchHash = sha256
        .convert(utf8.encode(operationHashes))
        .toString()
        .toUpperCase();
    final issuedAt = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final random = Random.secure();
    final nonceBytes = List<int>.generate(24, (_) => random.nextInt(256));
    final nonce = base64UrlEncode(nonceBytes).replaceAll('=', '');
    final secretEncoded = await loadDeviceSecret();
    final secretBytes = base64Url.decode(base64Url.normalize(secretEncoded));
    if (secretBytes.length != 32) {
      secretBytes.fillRange(0, secretBytes.length, 0);
      nonceBytes.fillRange(0, nonceBytes.length, 0);
      throw StateError('The enrolled device proof key is invalid.');
    }

    final message = [
      'dental-sync-upload-v1',
      clinicId.toLowerCase(),
      userId.toLowerCase(),
      deviceId.toLowerCase(),
      clientId.toLowerCase(),
      issuedAt.toString(),
      nonce,
      batchHash,
    ].join('\n');

    try {
      final mac = await Hmac.sha256().calculateMac(
        utf8.encode(message),
        secretKey: SecretKey(secretBytes),
      );
      return {
        'issuedAt': issuedAt,
        'nonce': nonce,
        'batchHash': batchHash,
        'proof': base64UrlEncode(mac.bytes).replaceAll('=', ''),
      };
    } finally {
      secretBytes.fillRange(0, secretBytes.length, 0);
      nonceBytes.fillRange(0, nonceBytes.length, 0);
    }
  }

  bool _validAcknowledgement(
    Map<String, dynamic> response,
    List<Map<String, dynamic>> operations,
  ) {
    if (response['acceptedCount'] != operations.length) return false;
    final raw = response['results'];
    if (raw is! List || raw.length != operations.length) return false;
    final expected = operations.map((op) => op['operationId'] as String).toSet();
    final acknowledged = <String>{};
    for (final item in raw) {
      if (item is! Map) return false;
      final id = item['operationId']?.toString();
      final status = item['status']?.toString();
      if (id == null || !expected.contains(id) ||
          !{'applied', 'replayed'}.contains(status)) return false;
      acknowledged.add(id);
    }
    return acknowledged.length == expected.length;
  }

  @override
  Future<void> uploadData(ps.PowerSyncDatabase database) async {
    while (true) {
      final transaction = await database.getNextCrudTransaction();
      if (transaction == null) return;

      final clientId = await database.getClientId();
      final operationIds = <int, String>{};
      final operations = <Map<String, dynamic>>[];

      for (final entry in transaction.crud) {
        final transactionId = _transactionId(transaction, entry);
        final operationId = await _operationId(
          database, clientId, transactionId, entry,
        );
        operationIds[entry.clientId] = operationId;
        operations.add({
          'opId': entry.clientId,
          'operationId': operationId,
          'op': entry.op.toJson(),
          'table': entry.table,
          'id': entry.id,
          'data': entry.opData,
          'previousValues': entry.previousValues,
        });
      }

      try {
        final proof = await _createUploadProof(clientId, operations);
        final response = await api.call('POST', '/api/v1/sync/upload', {
          'clientId': clientId,
          'deviceId': deviceId,
          ...proof,
          'operations': operations,
        }) as Map<String, dynamic>;

        if (!_validAcknowledgement(response, operations)) {
          throw StateError(
            'The server did not acknowledge every operation ID in the committed transaction.',
          );
        }

        // Server commit first; local queue acknowledgement second; metadata
        // cleanup last. A lost response therefore reuses the same UUID.
        await transaction.complete();
        await _deleteOperationIds(database, clientId, transaction);
      } on DentalApiException catch (exception) {
        final body = exception.body is Map
            ? Map<String, dynamic>.from(exception.body as Map)
            : <String, dynamic>{};
        if (exception.statusCode == 403 &&
            {'device_not_active', 'device_proof_invalid'}.contains(body['error'])) {
          await onDeviceRejected?.call();
          rethrow;
        }
        if (exception.statusCode == 409 &&
            {'sync_retry_same_transaction', 'sync_concurrent_update'}
                .contains(body['error'])) {
          // A serialization race is retryable. Keep the FIFO transaction
          // intact; the next attempt will return an explicit stale-version
          // conflict if another writer committed first.
          rethrow;
        }
        if ({400, 409, 413, 422}.contains(exception.statusCode)) {
          await _persistRejectedTransaction(
            database, transaction, body, operationIds,
          );
          await transaction.complete();
          await _deleteOperationIds(database, clientId, transaction);
          continue;
        }
        rethrow;
      }
    }
  }

  Future<void> _persistRejectedTransaction(
    ps.PowerSyncDatabase database,
    ps.CrudTransaction transaction,
    Map<String, dynamic> response,
    Map<int, String> operationIds,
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
          (conflictList.isNotEmpty
              ? 'transaction_aborted_by_conflict'
              : response['error']?.toString()) ??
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
          jsonEncode({
            // Persist a stable, explicit conflict DTO. The review UI needs
            // the exact changed columns to offer a safe, domain-specific reapply.
            'entry': {
              ...entry.toJson(),
              'op': entry.op.toJson(),
              'table': entry.table,
              'id': entry.id,
              'opData': entry.opData,
              'previousValues': entry.previousValues,
              'clientId': entry.clientId,
              'transactionId': entry.transactionId,
            },
            'operationId': operationIds[entry.clientId],
          }),
          jsonEncode(serverConflict ?? response),
          DateTime.now().toUtc().toIso8601String(),
        ],
      );
    }
  }
}
