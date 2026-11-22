import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../lib/api.dart';
import '../lib/trusted_devices_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('owner device page lists devices and revokes a non-current device', (tester) async {
    const currentId = 'd9c7bfb1-77c1-4b55-95c5-c3a4a4f0a3f2';
    const otherId = '2f1f1a44-77f5-4b14-8a5a-3c2f0e9a1234';
    var otherActive = true;
    var revokeCalls = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response.headers.contentType = ContentType.json;
      if (request.method == 'GET' && request.uri.path == '/api/v1/devices') {
        request.response.write(jsonEncode([
          {
            'deviceId': currentId,
            'userId': '11111111-1111-4111-8111-111111111111',
            'deviceName': 'This iPhone',
            'active': true,
            'createdAt': '2026-11-22T10:00:00Z',
            'lastSeenAt': '2026-11-22T13:00:00Z',
            'revokedAt': null,
          },
          {
            'deviceId': otherId,
            'userId': '22222222-2222-4222-8222-222222222222',
            'deviceName': 'Old tablet',
            'active': otherActive,
            'createdAt': '2026-11-20T10:00:00Z',
            'lastSeenAt': '2026-11-21T13:00:00Z',
            'revokedAt': otherActive ? null : '2026-11-22T13:30:00Z',
          },
        ]));
      } else if (request.method == 'POST' &&
          request.uri.path == '/api/v1/devices/$otherId/revoke') {
        revokeCalls++;
        otherActive = false;
        request.response.write(jsonEncode({'deviceId': otherId, 'active': false}));
      } else {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write(jsonEncode({'error': 'not_found'}));
      }
      await request.response.close();
    });

    try {
      final api = DentalApi('http://127.0.0.1:${server.port}')
        ..accessToken = 'test-api-token';
      await tester.pumpWidget(MaterialApp(
        home: TrustedDevicesPage(api: api, currentDeviceId: currentId),
      ));
      await tester.pumpAndSettle();

      expect(find.text('الأجهزة المصرّح بها'), findsOneWidget);
      expect(find.text('This iPhone'), findsOneWidget);
      expect(find.text('Old tablet'), findsOneWidget);
      expect(find.text('هذا الجهاز'), findsOneWidget);

      await tester.tap(find.byTooltip('إلغاء التفويض').first);
      await tester.pumpAndSettle();
      expect(find.text('إيقاف الجهاز'), findsOneWidget);
      await tester.tap(find.text('إيقاف الجهاز'));
      await tester.pumpAndSettle();

      expect(revokeCalls, 1);
      expect(find.text('موقوف'), findsOneWidget);
    } finally {
      await subscription.cancel();
      await server.close(force: true);
    }
  });
}
