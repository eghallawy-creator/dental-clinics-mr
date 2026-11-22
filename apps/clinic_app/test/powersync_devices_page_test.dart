import 'dart:convert';

import 'package:dental_clinic_mr/api.dart';
import 'package:dental_clinic_mr/powersync_devices_page.dart';
import 'package:dental_clinic_mr/session_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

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

class FakeDentalApi extends DentalApi {
  FakeDentalApi(this.staffId) : super('https://api.example.invalid');

  final String staffId;
  final devices = <Map<String, dynamic>>[];
  String? issuedToken;
  bool denyTokenRefresh = false;

  @override
  Future<dynamic> call(String method, String path, [Map<String, dynamic>? input]) async {
    if (method == 'POST' && path == '/api/v1/sync/devices') {
      final id = input!['deviceId'] as String;
      devices.add({
        'deviceId': id,
        'staffId': staffId,
        'deviceName': input['deviceName'],
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'lastSeenAt': DateTime.now().toUtc().toIso8601String(),
        'revokedAt': null,
      });
      return {'deviceId': id, 'registered': true};
    }
    if (method == 'POST' && path == '/api/v1/sync/token') {
      if (denyTokenRefresh) {
        for (final device in devices) {
          device['revokedAt'] = DateTime.now().toUtc().toIso8601String();
        }
        throw StateError('device revoked');
      }
      issuedToken = fakeJwt(DateTime.now().toUtc().add(const Duration(minutes: 5)));
      return {
        'token': issuedToken,
        'endpoint': 'https://sync.example.invalid',
        'expiresInSeconds': 300,
      };
    }
    if (method == 'DELETE' && path.startsWith('/api/v1/sync/devices/')) {
      final id = path.split('/').last;
      for (final device in devices.where((item) => item['deviceId'] == id)) {
        device['revokedAt'] = DateTime.now().toUtc().toIso8601String();
      }
      return {'deviceId': id, 'revoked': true};
    }
    throw StateError('Unexpected fake API request: $method $path');
  }

  @override
  Future<List<Map<String, dynamic>>> list(String path) async {
    if (path != '/api/v1/sync/devices') {
      throw StateError('Unexpected fake API list request: $path');
    }
    return devices.map((device) => Map<String, dynamic>.from(device)).toList();
  }
}

String fakeJwt(DateTime expiry) {
  String part(Map<String, Object> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final seconds = expiry.millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'none', 'typ': 'JWT'})}.${part({'exp': seconds})}.';
}

void main() {
  testWidgets('clinic device screen enrolls, validates and revokes this device', (tester) async {
    final staffId = '10000000-0000-4000-8000-000000000001';
    final api = FakeDentalApi(staffId);
    final secureStore = MemorySecureStore();
    await tester.pumpWidget(MaterialApp(
      home: PowerSyncDevicesPage(
        api: api,
        staffId: staffId,
        role: 'owner',
        deviceStore: secureStore,
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('لا توجد أجهزة مسجلة بعد.'), findsOneWidget);
    await tester.tap(find.text('تسجيل الجهاز والتحقق من الرمز'));
    await tester.pumpAndSettle();

    expect(api.devices, hasLength(1));
    expect(find.text('Dental Clinic App'), findsOneWidget);
    expect(find.textContaining('https://sync.example.invalid'), findsOneWidget);
    expect(find.textContaining(api.issuedToken!), findsNothing);

    // Force a second token request; a revoked device must not keep showing stale credentials.
    api.denyTokenRefresh = true;
    await tester.tap(find.text('تسجيل الجهاز والتحقق من الرمز'));
    await tester.pumpAndSettle();
    expect(find.textContaining('https://sync.example.invalid'), findsNothing);
    expect(find.textContaining('device revoked'), findsOneWidget);

    await tester.tap(find.byTooltip('إيقاف الجهاز'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إيقاف الجهاز'));
    await tester.pumpAndSettle();

    expect(api.devices.single['revokedAt'], isNotNull);
    expect(secureStore.values, isEmpty);
    expect(find.textContaining('موقوف منذ'), findsOneWidget);
  });
}
