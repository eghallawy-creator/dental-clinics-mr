import 'dart:io';

import 'package:dental_clinic_mr/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('rejects insecure remote credentials before making a request', () {
    for (final origin in [
      'http://clinic.example.invalid',
      'ftp://clinic.example.invalid',
      'https://user:password@clinic.example.invalid',
      'https://clinic.example.invalid?token=secret',
      'https://clinic.example.invalid/api',
    ]) {
      expect(() => DentalApi(origin), throwsArgumentError);
    }
  });

  test(
    'refuses redirects and does not expose response bodies in errors',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var received = 0;
      final subscription = server.listen((request) async {
        received++;
        request.response.statusCode = HttpStatus.temporaryRedirect;
        request.response.headers.set(
          HttpHeaders.locationHeader,
          '/credential-sink',
        );
        request.response.write('{"sensitive":"FAKE-PRIVATE-RESPONSE"}');
        await request.response.close();
      });
      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_TOKEN';
        await expectLater(
          api.call('GET', '/api/v1/me'),
          throwsA(
            isA<DentalApiException>()
                .having((error) => error.statusCode, 'status', 307)
                .having(
                  (error) => error.toString().contains('FAKE-PRIVATE'),
                  'private body logged',
                  false,
                ),
          ),
        );
        expect(received, 1);
        await expectLater(
          api.call('GET', '//attacker.invalid'),
          throwsArgumentError,
        );
        expect(received, 1);
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    },
  );
}
