import 'dart:async';
import 'dart:convert';

import 'package:dental_clinic_mr/powersync_device_auth.dart';
import 'package:dental_clinic_mr/session_store.dart';
import 'package:flutter_test/flutter_test.dart';

class MemorySecureStore implements SecureKeyValueStore {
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

String fakeJwt(DateTime expiry) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'none'})}.${part({'exp': expiry.millisecondsSinceEpoch ~/ 1000})}.signature';
}

void main() {
  const staffA = '4f4a0db1-7b77-4f2a-8c71-a20b6f2b0a11';
  const staffB = '8b2b3d4c-1f22-4a55-9e77-0f9d4c3a2b10';

  test('device UUID persists per staff account in secure storage', () async {
    final store = MemorySecureStore();
    final ids = DentalSyncDeviceIdStore(store);

    final first = await ids.getOrCreate(staffA);
    final repeated = await ids.getOrCreate(staffA);
    final secondStaff = await ids.getOrCreate(staffB);

    expect(first, repeated);
    expect(first, isNot(secondStaff));
    expect(store.values.length, 2);

    await ids.clear(staffA);
    expect(await ids.read(staffA), isNull);
    expect(await ids.read(staffB), secondStaff);
  });

  test('authenticator registers once, refreshes token and revokes device', () async {
    final store = MemorySecureStore();
    final ids = DentalSyncDeviceIdStore(store);
    final calls = <String>[];
    var tokenCalls = 0;
    final token = fakeJwt(DateTime.now().add(const Duration(minutes: 10)));

    Future<dynamic> apiCall(String method, String path, [Map<String, dynamic>? input]) async {
      calls.add('$method $path');
      if (method == 'POST' && path == '/api/v1/sync/devices') {
        expect(input?['deviceName'], 'FAKE test phone');
        return {'registered': true};
      }
      if (method == 'POST' && path == '/api/v1/sync/token') {
        tokenCalls++;
        return {
          'token': token,
          'endpoint': 'https://sync.example.invalid',
          'expiresInSeconds': 300,
        };
      }
      if (method == 'DELETE' && path.startsWith('/api/v1/sync/devices/')) {
        return {'revoked': true};
      }
      throw StateError('Unexpected API call: $method $path');
    }

    final auth = DentalPowerSyncAuthenticator(
      staffId: staffA,
      deviceName: 'FAKE test phone',
      deviceIds: ids,
      apiCall: apiCall,
    );

    final initial = await auth.prepare();
    expect(initial.endpoint, 'https://sync.example.invalid');
    expect(initial.token, token);
    expect(initial.userId, staffA);

    final cached = await auth.resolveCredentials(Completer<void>().future);
    expect(cached, token);
    expect(tokenCalls, 1);
    expect(calls.where((v) => v == 'POST /api/v1/sync/devices').length, 1);

    auth.invalidateCredentials();
    final refreshed = await auth.resolveCredentials(Completer<void>().future);
    expect(refreshed, token);
    expect(tokenCalls, 2);
    expect(calls.where((v) => v == 'POST /api/v1/sync/devices').length, 1);

    await auth.revokeCurrentDevice();
    expect(await ids.read(staffA), isNull);
    expect(calls.last, startsWith('DELETE /api/v1/sync/devices/'));
  });

  test('retries enrollment after a token request fails', () async {
    final store = MemorySecureStore();
    final ids = DentalSyncDeviceIdStore(store);
    var denyToken = true;
    var registrations = 0;
    var tokenCalls = 0;

    Future<dynamic> apiCall(String method, String path, [Map<String, dynamic>? input]) async {
      if (method == 'POST' && path == '/api/v1/sync/devices') {
        registrations++;
        return {'registered': true};
      }
      if (method == 'POST' && path == '/api/v1/sync/token') {
        tokenCalls++;
        if (denyToken) throw StateError('Device revoked');
        return {
          'token': fakeJwt(DateTime.now().add(const Duration(minutes: 5))),
          'endpoint': 'https://sync.example.invalid',
          'expiresInSeconds': 300,
        };
      }
      throw StateError('Unexpected API call: $method $path');
    }

    final auth = DentalPowerSyncAuthenticator(
      staffId: staffA,
      deviceName: 'FAKE test phone',
      deviceIds: ids,
      apiCall: apiCall,
    );

    await expectLater(auth.prepare(), throwsStateError);
    denyToken = false;
    await auth.prepare();

    expect(registrations, 2);
    expect(tokenCalls, 2);
  });

  test('rejects expired token and non-HTTPS non-loopback endpoint', () async {
    final store = MemorySecureStore();
    final ids = DentalSyncDeviceIdStore(store);
    final expired = fakeJwt(DateTime.now().subtract(const Duration(minutes: 1)));

    Future<dynamic> expiredApi(String method, String path, [Map<String, dynamic>? input]) async {
      if (path.endsWith('/devices')) return {'registered': true};
      return {
        'token': expired,
        'endpoint': 'https://sync.example.invalid',
        'expiresInSeconds': 300,
      };
    }

    final expiredAuth = DentalPowerSyncAuthenticator(
      staffId: staffA,
      deviceName: 'FAKE phone',
      deviceIds: ids,
      apiCall: expiredApi,
    );
    await expectLater(expiredAuth.prepare(), throwsFormatException);

    Future<dynamic> insecureApi(String method, String path, [Map<String, dynamic>? input]) async {
      if (path.endsWith('/devices')) return {'registered': true};
      return {
        'token': fakeJwt(DateTime.now().add(const Duration(minutes: 5))),
        'endpoint': 'http://sync.example.invalid',
        'expiresInSeconds': 300,
      };
    }

    final insecureAuth = DentalPowerSyncAuthenticator(
      staffId: staffB,
      deviceName: 'FAKE phone',
      deviceIds: ids,
      apiCall: insecureApi,
    );
    await expectLater(insecureAuth.prepare(), throwsFormatException);
  });

  test('failed server revocation keeps local device identifier for retry', () async {
    final store = MemorySecureStore();
    final ids = DentalSyncDeviceIdStore(store);
    final id = await ids.getOrCreate(staffA);

    Future<dynamic> failingApi(String method, String path, [Map<String, dynamic>? input]) async {
      throw StateError('Network unavailable');
    }

    final auth = DentalPowerSyncAuthenticator(
      staffId: staffA,
      deviceName: 'FAKE phone',
      deviceIds: ids,
      apiCall: failingApi,
    );
    await expectLater(auth.revokeCurrentDevice(), throwsStateError);
    expect(await ids.read(staffA), id);
  });
}
