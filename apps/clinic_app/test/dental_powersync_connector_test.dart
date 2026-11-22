import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/clinical_device_key_vault.dart';
import 'package:dental_clinic_mr/clinical_offline_database.dart';
import 'package:dental_clinic_mr/dental_powersync_connector.dart';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryClinicalSecretStore implements ClinicalDeviceSecretStore {
  final values = <String, String>{};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

Future<void> expectValidUploadProof(Map<String, dynamic> body) async {
  expect(body['issuedAt'], isA<int>());
  expect(body['nonce'], matches(RegExp(r'^[A-Za-z0-9_-]{32}
  await database.database.execute(
    'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
      '4c10b9d1-bbf5-4e08-92a2-75c4b8cb6d9a',
      'FAKE-CONNECTOR-PATIENT',
      '00000000',
      1,
      DateTime.now().toUtc().toIso8601String(),
    ],
  );
}

void main() {
  test('connector fetches a short-lived service token using the API session', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/v1/me') {
        request.response.write(jsonEncode({
          'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
          'name': 'Synthetic Owner',
          'role': 'owner',
        }));
      } else if (request.uri.path == '/api/v1/sync/token') {
        request.response.write(jsonEncode({
          'accessToken': 'FAKE_SHORT_LIVED_SYNC_JWT',
          'expiresInSeconds': 300,
          'audience': 'dental-powersync',
          'endpoint': 'http://127.0.0.1:${server.port}',
          'deviceId': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        }));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('{}');
      }
      await request.response.close();
    });

    try {
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      final credentials = await connector.fetchCredentials();

      expect(credentials, isNotNull);
      expect(credentials!.token, 'FAKE_SHORT_LIVED_SYNC_JWT');
      expect(credentials.userId, 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      expect(credentials.endpoint, 'http://127.0.0.1:${server.port}');
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('only an explicit inactive-device 403 clears offline authorization', () async {
    Future<bool> rejectedDeviceCallback(String errorCode) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/v1/me') {
          request.response.write(jsonEncode({
            'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
            'name': 'Synthetic Owner',
            'role': 'owner',
          }));
        } else {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write(jsonEncode({'error': errorCode}));
        }
        await request.response.close();
      });
      var rejected = false;
      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN';
        final connector = DentalPowerSyncConnector(
          api: api,
          powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
          deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          onDeviceRejected: () async { rejected = true; },
        );
        await expectLater(
          connector.fetchCredentials(),
          throwsA(isA<DentalApiException>()),
        );
        return rejected;
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    }

    expect(await rejectedDeviceCallback('clinic_inactive'), isFalse);
    expect(await rejectedDeviceCallback('device_not_active'), isTrue);
  });

  test('successful API upload completes the PowerSync CRUD transaction', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-ok-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = Completer<Map<String, dynamic>>();
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      if (!received.isCompleted) received.complete(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      final request = await received.future;
      expect(request['clientId'], isA<String>());
      expect(request['deviceId'], 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      final operations = request['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['table'], 'patients');
      expect(operations.single['op'], 'PUT');
      expect(operations.single['data']['name'], 'FAKE-CONNECTOR-PATIENT');
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('patient edits upload as versioned PATCH operations', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-patient-patch-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <Map<String, dynamic>>[];
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      received.add(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await connector.uploadData(database.database);
      await database.database.execute(
        'UPDATE patients SET name = ? WHERE id = ?',
        ['FAKE-UPDATED-PATIENT', '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      await connector.uploadData(database.database);

      expect(received, hasLength(2));
      final operations = received.last['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['op'], 'PATCH');
      expect(operations.single['table'], 'patients');
      expect(operations.single['data']['name'], 'FAKE-UPDATED-PATIENT');
      expect(operations.single['previousValues']['version'], 1);
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('409 conflict is preserved locally before the CRUD queue is completed', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-conflict-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'error': 'sync_conflict',
        'conflicts': [{
          'table': 'patients',
          'id': '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
          'reason': 'stale_version',
          'server': {
            'name': 'FAKE-SERVER-PATIENT',
            'version': 2,
          },
        }],
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      expect(await database.pendingUploadCount(), 0);
      final conflicts = await database.database.getAll(
        'SELECT reason, local_payload_json, server_payload_json '
        'FROM sync_conflicts WHERE record_id = ?',
        ['0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      expect(conflicts, hasLength(1));
      expect(conflicts.single['reason'], 'stale_version');
      expect(conflicts.single['local_payload_json'],
          contains('FAKE-CONNECTOR-PATIENT'));
      expect(conflicts.single['server_payload_json'],
          contains('FAKE-SERVER-PATIENT'));
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('stable operation UUID survives a failed response and database restart', () async {
    final folder = await Directory.systemTemp.createTemp('dental-powersync-retry-');
    final store = MemoryClinicalSecretStore();
    final databasePath = ClinicalOfflineDatabase.testFilePath(folder);
    final operationIds = <String>[];
    final uploadBodies = <Map<String, dynamic>>[];
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      final operation = (body['operations'] as List).single as Map;
      uploadBodies.add(Map<String, dynamic>.from(body));
      operationIds.add(operation['operationId'].toString());
      requests++;
      request.response.headers.contentType = ContentType.json;
      if (requests == 1) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        request.response.write(jsonEncode({'error': 'synthetic_lost_response'}));
      } else {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode({
          'acceptedCount': 1,
          'results': [{
            'operationId': operation['operationId'],
            'status': 'applied',
          }],
        }));
      }
      await request.response.close();
    });

    ClinicalOfflineDatabase? database;
    try {
      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      await database.close();

      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await connector.uploadData(database.database);

      expect(requests, 2);
      expect(operationIds, hasLength(2));
      expect(operationIds[0], operationIds[1]);
      expect(uploadBodies, hasLength(2));
      await expectValidUploadProof(uploadBodies[0]);
      await expectValidUploadProof(uploadBodies[1]);
      expect(await database.pendingUploadCount(), 0);
      final metadata = await database.database.getAll(
        'SELECT id FROM sync_operation_metadata',
      );
      expect(metadata, isEmpty);
    } finally {
      await database?.close();
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });


  test('concurrent update response remains queued for a safe retry', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-concurrent-retry-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'error': 'sync_concurrent_update'}));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      expect(await database.unresolvedConflicts(), isEmpty);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

}
)));
  expect(body['batchHash'], matches(RegExp(r'^[A-F0-9]{64}
  await database.database.execute(
    'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
      '4c10b9d1-bbf5-4e08-92a2-75c4b8cb6d9a',
      'FAKE-CONNECTOR-PATIENT',
      '00000000',
      1,
      DateTime.now().toUtc().toIso8601String(),
    ],
  );
}

void main() {
  test('connector fetches a short-lived service token using the API session', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/v1/me') {
        request.response.write(jsonEncode({
          'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
          'name': 'Synthetic Owner',
          'role': 'owner',
        }));
      } else if (request.uri.path == '/api/v1/sync/token') {
        request.response.write(jsonEncode({
          'accessToken': 'FAKE_SHORT_LIVED_SYNC_JWT',
          'expiresInSeconds': 300,
          'audience': 'dental-powersync',
          'endpoint': 'http://127.0.0.1:${server.port}',
          'deviceId': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        }));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('{}');
      }
      await request.response.close();
    });

    try {
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      final credentials = await connector.fetchCredentials();

      expect(credentials, isNotNull);
      expect(credentials!.token, 'FAKE_SHORT_LIVED_SYNC_JWT');
      expect(credentials.userId, 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      expect(credentials.endpoint, 'http://127.0.0.1:${server.port}');
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('only an explicit inactive-device 403 clears offline authorization', () async {
    Future<bool> rejectedDeviceCallback(String errorCode) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/v1/me') {
          request.response.write(jsonEncode({
            'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
            'name': 'Synthetic Owner',
            'role': 'owner',
          }));
        } else {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write(jsonEncode({'error': errorCode}));
        }
        await request.response.close();
      });
      var rejected = false;
      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN';
        final connector = DentalPowerSyncConnector(
          api: api,
          powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
          deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          onDeviceRejected: () async { rejected = true; },
        );
        await expectLater(
          connector.fetchCredentials(),
          throwsA(isA<DentalApiException>()),
        );
        return rejected;
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    }

    expect(await rejectedDeviceCallback('clinic_inactive'), isFalse);
    expect(await rejectedDeviceCallback('device_not_active'), isTrue);
  });

  test('successful API upload completes the PowerSync CRUD transaction', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-ok-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = Completer<Map<String, dynamic>>();
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      if (!received.isCompleted) received.complete(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      final request = await received.future;
      expect(request['clientId'], isA<String>());
      expect(request['deviceId'], 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      final operations = request['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['table'], 'patients');
      expect(operations.single['op'], 'PUT');
      expect(operations.single['data']['name'], 'FAKE-CONNECTOR-PATIENT');
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('patient edits upload as versioned PATCH operations', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-patient-patch-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <Map<String, dynamic>>[];
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      received.add(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await connector.uploadData(database.database);
      await database.database.execute(
        'UPDATE patients SET name = ? WHERE id = ?',
        ['FAKE-UPDATED-PATIENT', '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      await connector.uploadData(database.database);

      expect(received, hasLength(2));
      final operations = received.last['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['op'], 'PATCH');
      expect(operations.single['table'], 'patients');
      expect(operations.single['data']['name'], 'FAKE-UPDATED-PATIENT');
      expect(operations.single['previousValues']['version'], 1);
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('409 conflict is preserved locally before the CRUD queue is completed', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-conflict-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'error': 'sync_conflict',
        'conflicts': [{
          'table': 'patients',
          'id': '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
          'reason': 'stale_version',
          'server': {
            'name': 'FAKE-SERVER-PATIENT',
            'version': 2,
          },
        }],
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      expect(await database.pendingUploadCount(), 0);
      final conflicts = await database.database.getAll(
        'SELECT reason, local_payload_json, server_payload_json '
        'FROM sync_conflicts WHERE record_id = ?',
        ['0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      expect(conflicts, hasLength(1));
      expect(conflicts.single['reason'], 'stale_version');
      expect(conflicts.single['local_payload_json'],
          contains('FAKE-CONNECTOR-PATIENT'));
      expect(conflicts.single['server_payload_json'],
          contains('FAKE-SERVER-PATIENT'));
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('stable operation UUID survives a failed response and database restart', () async {
    final folder = await Directory.systemTemp.createTemp('dental-powersync-retry-');
    final store = MemoryClinicalSecretStore();
    final databasePath = ClinicalOfflineDatabase.testFilePath(folder);
    final operationIds = <String>[];
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      final operation = (body['operations'] as List).single as Map;
      operationIds.add(operation['operationId'].toString());
      requests++;
      request.response.headers.contentType = ContentType.json;
      if (requests == 1) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        request.response.write(jsonEncode({'error': 'synthetic_lost_response'}));
      } else {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode({
          'acceptedCount': 1,
          'results': [{
            'operationId': operation['operationId'],
            'status': 'applied',
          }],
        }));
      }
      await request.response.close();
    });

    ClinicalOfflineDatabase? database;
    try {
      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      await database.close();

      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await connector.uploadData(database.database);

      expect(requests, 2);
      expect(operationIds, hasLength(2));
      expect(operationIds[0], operationIds[1]);
      expect(await database.pendingUploadCount(), 0);
      final metadata = await database.database.getAll(
        'SELECT id FROM sync_operation_metadata',
      );
      expect(metadata, isEmpty);
    } finally {
      await database?.close();
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });


  test('concurrent update response remains queued for a safe retry', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-concurrent-retry-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'error': 'sync_concurrent_update'}));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      expect(await database.unresolvedConflicts(), isEmpty);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

}
)));
  expect(body['proof'], matches(RegExp(r'^[A-Za-z0-9_-]{43}
  await database.database.execute(
    'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
      '4c10b9d1-bbf5-4e08-92a2-75c4b8cb6d9a',
      'FAKE-CONNECTOR-PATIENT',
      '00000000',
      1,
      DateTime.now().toUtc().toIso8601String(),
    ],
  );
}

void main() {
  test('connector fetches a short-lived service token using the API session', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/v1/me') {
        request.response.write(jsonEncode({
          'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
          'name': 'Synthetic Owner',
          'role': 'owner',
        }));
      } else if (request.uri.path == '/api/v1/sync/token') {
        request.response.write(jsonEncode({
          'accessToken': 'FAKE_SHORT_LIVED_SYNC_JWT',
          'expiresInSeconds': 300,
          'audience': 'dental-powersync',
          'endpoint': 'http://127.0.0.1:${server.port}',
          'deviceId': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        }));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('{}');
      }
      await request.response.close();
    });

    try {
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      final credentials = await connector.fetchCredentials();

      expect(credentials, isNotNull);
      expect(credentials!.token, 'FAKE_SHORT_LIVED_SYNC_JWT');
      expect(credentials.userId, 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      expect(credentials.endpoint, 'http://127.0.0.1:${server.port}');
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('only an explicit inactive-device 403 clears offline authorization', () async {
    Future<bool> rejectedDeviceCallback(String errorCode) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/v1/me') {
          request.response.write(jsonEncode({
            'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
            'name': 'Synthetic Owner',
            'role': 'owner',
          }));
        } else {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write(jsonEncode({'error': errorCode}));
        }
        await request.response.close();
      });
      var rejected = false;
      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN';
        final connector = DentalPowerSyncConnector(
          api: api,
          powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
          deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          onDeviceRejected: () async { rejected = true; },
        );
        await expectLater(
          connector.fetchCredentials(),
          throwsA(isA<DentalApiException>()),
        );
        return rejected;
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    }

    expect(await rejectedDeviceCallback('clinic_inactive'), isFalse);
    expect(await rejectedDeviceCallback('device_not_active'), isTrue);
  });

  test('successful API upload completes the PowerSync CRUD transaction', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-ok-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = Completer<Map<String, dynamic>>();
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      if (!received.isCompleted) received.complete(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      final request = await received.future;
      expect(request['clientId'], isA<String>());
      expect(request['deviceId'], 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      final operations = request['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['table'], 'patients');
      expect(operations.single['op'], 'PUT');
      expect(operations.single['data']['name'], 'FAKE-CONNECTOR-PATIENT');
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('patient edits upload as versioned PATCH operations', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-patient-patch-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <Map<String, dynamic>>[];
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      received.add(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await connector.uploadData(database.database);
      await database.database.execute(
        'UPDATE patients SET name = ? WHERE id = ?',
        ['FAKE-UPDATED-PATIENT', '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      await connector.uploadData(database.database);

      expect(received, hasLength(2));
      final operations = received.last['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['op'], 'PATCH');
      expect(operations.single['table'], 'patients');
      expect(operations.single['data']['name'], 'FAKE-UPDATED-PATIENT');
      expect(operations.single['previousValues']['version'], 1);
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('409 conflict is preserved locally before the CRUD queue is completed', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-conflict-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'error': 'sync_conflict',
        'conflicts': [{
          'table': 'patients',
          'id': '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
          'reason': 'stale_version',
          'server': {
            'name': 'FAKE-SERVER-PATIENT',
            'version': 2,
          },
        }],
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      expect(await database.pendingUploadCount(), 0);
      final conflicts = await database.database.getAll(
        'SELECT reason, local_payload_json, server_payload_json '
        'FROM sync_conflicts WHERE record_id = ?',
        ['0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      expect(conflicts, hasLength(1));
      expect(conflicts.single['reason'], 'stale_version');
      expect(conflicts.single['local_payload_json'],
          contains('FAKE-CONNECTOR-PATIENT'));
      expect(conflicts.single['server_payload_json'],
          contains('FAKE-SERVER-PATIENT'));
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('stable operation UUID survives a failed response and database restart', () async {
    final folder = await Directory.systemTemp.createTemp('dental-powersync-retry-');
    final store = MemoryClinicalSecretStore();
    final databasePath = ClinicalOfflineDatabase.testFilePath(folder);
    final operationIds = <String>[];
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      final operation = (body['operations'] as List).single as Map;
      operationIds.add(operation['operationId'].toString());
      requests++;
      request.response.headers.contentType = ContentType.json;
      if (requests == 1) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        request.response.write(jsonEncode({'error': 'synthetic_lost_response'}));
      } else {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode({
          'acceptedCount': 1,
          'results': [{
            'operationId': operation['operationId'],
            'status': 'applied',
          }],
        }));
      }
      await request.response.close();
    });

    ClinicalOfflineDatabase? database;
    try {
      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      await database.close();

      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await connector.uploadData(database.database);

      expect(requests, 2);
      expect(operationIds, hasLength(2));
      expect(operationIds[0], operationIds[1]);
      expect(await database.pendingUploadCount(), 0);
      final metadata = await database.database.getAll(
        'SELECT id FROM sync_operation_metadata',
      );
      expect(metadata, isEmpty);
    } finally {
      await database?.close();
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });


  test('concurrent update response remains queued for a safe retry', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-concurrent-retry-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'error': 'sync_concurrent_update'}));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      expect(await database.unresolvedConflicts(), isEmpty);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

}
)));

  final message = [
    'dental-sync-upload-v1',
    '10000000-0000-4000-8000-000000000001',
    '20000000-0000-4000-8000-000000000002',
    'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
    (body['clientId'] as String).toLowerCase(),
    (body['issuedAt'] as int).toString(),
    body['nonce'] as String,
    body['batchHash'] as String,
  ].join('\\n');
  final mac = await Hmac.sha256().calculateMac(
    utf8.encode(message),
    secretKey: SecretKey(List<int>.filled(32, 0)),
  );
  expect(
    body['proof'],
    base64UrlEncode(mac.bytes).replaceAll('=', ''),
    reason: 'upload proof must be HMAC-bound to the device and batch',
  );
}

Future<void> insertFakePatient(ClinicalOfflineDatabase database) async {
  await database.database.execute(
    'INSERT INTO patients (id, operation_id, name, phone, version, updated_at) '
    'VALUES (?, ?, ?, ?, ?, ?)',
    [
      '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
      '4c10b9d1-bbf5-4e08-92a2-75c4b8cb6d9a',
      'FAKE-CONNECTOR-PATIENT',
      '00000000',
      1,
      DateTime.now().toUtc().toIso8601String(),
    ],
  );
}

void main() {
  test('connector fetches a short-lived service token using the API session', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.uri.path == '/api/v1/me') {
        request.response.write(jsonEncode({
          'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
          'name': 'Synthetic Owner',
          'role': 'owner',
        }));
      } else if (request.uri.path == '/api/v1/sync/token') {
        request.response.write(jsonEncode({
          'accessToken': 'FAKE_SHORT_LIVED_SYNC_JWT',
          'expiresInSeconds': 300,
          'audience': 'dental-powersync',
          'endpoint': 'http://127.0.0.1:${server.port}',
          'deviceId': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        }));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write('{}');
      }
      await request.response.close();
    });

    try {
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      final credentials = await connector.fetchCredentials();

      expect(credentials, isNotNull);
      expect(credentials!.token, 'FAKE_SHORT_LIVED_SYNC_JWT');
      expect(credentials.userId, 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      expect(credentials.endpoint, 'http://127.0.0.1:${server.port}');
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  });

  test('only an explicit inactive-device 403 clears offline authorization', () async {
    Future<bool> rejectedDeviceCallback(String errorCode) async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        request.response.headers.contentType = ContentType.json;
        if (request.uri.path == '/api/v1/me') {
          request.response.write(jsonEncode({
            'id': 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
            'name': 'Synthetic Owner',
            'role': 'owner',
          }));
        } else {
          request.response.statusCode = HttpStatus.forbidden;
          request.response.write(jsonEncode({'error': errorCode}));
        }
        await request.response.close();
      });
      var rejected = false;
      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN';
        final connector = DentalPowerSyncConnector(
          api: api,
          powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
          deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
          onDeviceRejected: () async { rejected = true; },
        );
        await expectLater(
          connector.fetchCredentials(),
          throwsA(isA<DentalApiException>()),
        );
        return rejected;
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    }

    expect(await rejectedDeviceCallback('clinic_inactive'), isFalse);
    expect(await rejectedDeviceCallback('device_not_active'), isTrue);
  });

  test('successful API upload completes the PowerSync CRUD transaction', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-ok-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = Completer<Map<String, dynamic>>();
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      if (!received.isCompleted) received.complete(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      final request = await received.future;
      expect(request['clientId'], isA<String>());
      expect(request['deviceId'], 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2');
      final operations = request['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['table'], 'patients');
      expect(operations.single['op'], 'PUT');
      expect(operations.single['data']['name'], 'FAKE-CONNECTOR-PATIENT');
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('patient edits upload as versioned PATCH operations', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-patient-patch-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = <Map<String, dynamic>>[];
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      received.add(body);
      request.response.statusCode = HttpStatus.ok;
      request.response.headers.contentType = ContentType.json;
      final operations = body['operations'] as List<dynamic>;
      request.response.write(jsonEncode({
        'acceptedCount': operations.length,
        'results': operations.map((operation) => {
          'operationId': operation['operationId'],
          'status': 'applied',
        }).toList(),
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'FAKE_API_ACCESS_TOKEN';
      final connector = DentalPowerSyncConnector(
        api: api,
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await connector.uploadData(database.database);
      await database.database.execute(
        'UPDATE patients SET name = ? WHERE id = ?',
        ['FAKE-UPDATED-PATIENT', '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      await connector.uploadData(database.database);

      expect(received, hasLength(2));
      final operations = received.last['operations'] as List<dynamic>;
      expect(operations, hasLength(1));
      expect(operations.single['op'], 'PATCH');
      expect(operations.single['table'], 'patients');
      expect(operations.single['data']['name'], 'FAKE-UPDATED-PATIENT');
      expect(operations.single['previousValues']['version'], 1);
      expect(await database.pendingUploadCount(), 0);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('409 conflict is preserved locally before the CRUD queue is completed', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-upload-conflict-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({
        'error': 'sync_conflict',
        'conflicts': [{
          'table': 'patients',
          'id': '0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71',
          'reason': 'stale_version',
          'server': {
            'name': 'FAKE-SERVER-PATIENT',
            'version': 2,
          },
        }],
      }));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );
      await connector.uploadData(database.database);

      expect(await database.pendingUploadCount(), 0);
      final conflicts = await database.database.getAll(
        'SELECT reason, local_payload_json, server_payload_json '
        'FROM sync_conflicts WHERE record_id = ?',
        ['0f50a8c0-01f2-4d67-99e8-3a9e3a9c2f71'],
      );
      expect(conflicts, hasLength(1));
      expect(conflicts.single['reason'], 'stale_version');
      expect(conflicts.single['local_payload_json'],
          contains('FAKE-CONNECTOR-PATIENT'));
      expect(conflicts.single['server_payload_json'],
          contains('FAKE-SERVER-PATIENT'));
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

  test('stable operation UUID survives a failed response and database restart', () async {
    final folder = await Directory.systemTemp.createTemp('dental-powersync-retry-');
    final store = MemoryClinicalSecretStore();
    final databasePath = ClinicalOfflineDatabase.testFilePath(folder);
    final operationIds = <String>[];
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      final body = jsonDecode(await utf8.decoder.bind(request).join())
          as Map<String, dynamic>;
      final operation = (body['operations'] as List).single as Map;
      operationIds.add(operation['operationId'].toString());
      requests++;
      request.response.headers.contentType = ContentType.json;
      if (requests == 1) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        request.response.write(jsonEncode({'error': 'synthetic_lost_response'}));
      } else {
        request.response.statusCode = HttpStatus.ok;
        request.response.write(jsonEncode({
          'acceptedCount': 1,
          'results': [{
            'operationId': operation['operationId'],
            'status': 'applied',
          }],
        }));
      }
      await request.response.close();
    });

    ClinicalOfflineDatabase? database;
    try {
      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);
      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      await database.close();

      database = ClinicalOfflineDatabase(
        path: databasePath,
        keyVault: ClinicalDeviceKeyVault(store),
        authorizeOpen: () async {},
      );
      await database.open();
      await connector.uploadData(database.database);

      expect(requests, 2);
      expect(operationIds, hasLength(2));
      expect(operationIds[0], operationIds[1]);
      expect(await database.pendingUploadCount(), 0);
      final metadata = await database.database.getAll(
        'SELECT id FROM sync_operation_metadata',
      );
      expect(metadata, isEmpty);
    } finally {
      await database?.close();
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });


  test('concurrent update response remains queued for a safe retry', () async {
    final folder = await Directory.systemTemp.createTemp('dental-sync-concurrent-retry-');
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      await utf8.decoder.bind(request).join();
      request.response.statusCode = HttpStatus.conflict;
      request.response.headers.contentType = ContentType.json;
      request.response.write(jsonEncode({'error': 'sync_concurrent_update'}));
      await request.response.close();
    });

    try {
      final database = ClinicalOfflineDatabase(
        path: ClinicalOfflineDatabase.testFilePath(folder),
        keyVault: ClinicalDeviceKeyVault(MemoryClinicalSecretStore()),
        authorizeOpen: () async {},
      );
      await database.open();
      await insertFakePatient(database);

      final connector = DentalPowerSyncConnector(
        api: DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN',
        powerSyncEndpoint: 'http://127.0.0.1:${server.port}',
        deviceId: 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2',
        clinicId: '10000000-0000-4000-8000-000000000001',
        userId: '20000000-0000-4000-8000-000000000002',
        loadDeviceSecret: () async =>
            'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA',
      );

      await expectLater(
        connector.uploadData(database.database),
        throwsA(isA<DentalApiException>()),
      );
      expect(await database.pendingUploadCount(), 1);
      expect(await database.unresolvedConflicts(), isEmpty);
      await database.close();
    } finally {
      await subscription.cancel();
      await server.close(force: true);
      await folder.delete(recursive: true);
    }
  });

}
