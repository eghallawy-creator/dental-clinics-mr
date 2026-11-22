import 'dart:convert';
import 'dart:io';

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

String fakeJwt(DateTime expiry) {
  String part(Map<String, Object> value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final seconds = expiry.millisecondsSinceEpoch ~/ 1000;
  return '${part({'alg': 'none', 'typ': 'JWT'})}.${part({'exp': seconds})}.';
}

void main() {
  testWidgets('clinic device screen enrolls, validates and revokes this device', (tester) async {
    final staffId = '10000000-0000-4000-8000-000000000001';
    final devices = <Map<String, dynamic>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      final method = request.method;
      if (method == 'GET' && path == '/api/v1/sync/devices') {
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(devices));
      } else if (method == 'POST' && path == '/api/v1/sync/devices') {
        final input = jsonDecode(await utf8.decoder.bind(request).join()) as Map<String, dynamic>;
        devices.add({
          'deviceId': input['deviceId'],
          'staffId': staffId,
          'deviceName': input['deviceName'],
          'createdAt': DateTime.now().toUtc().toIso8601String(),
          'lastSeenAt': DateTime.now().toUtc().toIso8601String(),
          'revokedAt': null,
        });
        request.response.statusCode = 201;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'deviceId': input['deviceId'], 'registered': true}));
      } else if (method == 'POST' && path == '/api/v1/sync/token') {
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({
          'token': fakeJwt(DateTime.now().toUtc().add(const Duration(minutes: 5))),
          'endpoint': 'https://sync.example.invalid',
          'expiresInSeconds': 300,
        }));
      } else if (method == 'DELETE' && path.startsWith('/api/v1/sync/devices/')) {
        final id = path.split('/').last;
        for (final device in devices.where((item) => item['deviceId'] == id)) {
          device['revokedAt'] = DateTime.now().toUtc().toIso8601String();
        }
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'deviceId': id, 'revoked': true}));
      } else {
        request.response.statusCode = 404;
      }
      await request.response.close();
    });
    addTearDown(() async => server.close(force: true));

    final api = DentalApi('http://127.0.0.1:${server.port}');
    api.accessToken = 'FAKE-SESSION-TOKEN';
    await tester.pumpWidget(MaterialApp(
      home: PowerSyncDevicesPage(
        api: api,
        staffId: staffId,
        role: 'owner',
        deviceStore: MemorySecureStore(),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('لا توجد أجهزة مسجلة بعد.'), findsOneWidget);
    await tester.tap(find.text('تسجيل الجهاز والتحقق من الرمز'));
    await tester.pumpAndSettle();

    expect(devices, hasLength(1));
    expect(find.text('Dental Clinic App'), findsOneWidget);
    expect(find.textContaining('https://sync.example.invalid'), findsOneWidget);
    expect(find.textContaining('FAKE-SESSION-TOKEN'), findsNothing);

    await tester.tap(find.byTooltip('إيقاف الجهاز'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('إيقاف الجهاز'));
    await tester.pumpAndSettle();

    expect(devices.single['revokedAt'], isNotNull);
    expect(find.textContaining('موقوف منذ'), findsOneWidget);
  });
}
