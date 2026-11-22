import 'dart:io';

import 'package:dental_clinic_mr/api.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DentalApi transport validation', () {
    test('allows HTTPS remote API origins', () {
      final api = DentalApi('https://clinic-api.example.mr/');
      expect(api.baseUrl, 'https://clinic-api.example.mr');
    });

    test('allows HTTP only for loopback development origins', () {
      expect(DentalApi('http://127.0.0.1:5000').baseUrl, 'http://127.0.0.1:5000');
      expect(DentalApi('http://localhost:5000').baseUrl, 'http://localhost:5000');
      expect(DentalApi('http://[::1]:5000').baseUrl, 'http://[::1]:5000');
    });

    test('rejects cleartext remote API origins before any request is sent', () {
      expect(() => DentalApi('http://clinic-api.example.mr'), throwsArgumentError);
    });

    test('clears the bearer session on explicit staff or clinic revocation', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final subscription = server.listen((request) async {
        request.response.statusCode = HttpStatus.forbidden;
        request.response.headers.contentType = ContentType.json;
        request.response.write('{"error":"staff_access_revoked"}');
        await request.response.close();
      });
      var revokedCallbackCalled = false;
      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN'
          ..onAccessRevoked = () { revokedCallbackCalled = true; };
        await expectLater(
          api.call('GET', '/api/v1/me'),
          throwsA(isA<DentalApiException>()),
        );
        expect(api.accessToken, isNull);
        expect(revokedCallbackCalled, isTrue);
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    });

    test('does not follow API redirects while carrying an authorization header', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var redirectTargetHit = false;
      final subscription = server.listen((request) async {
        if (request.uri.path == '/redirect') {
          request.response.statusCode = HttpStatus.movedPermanently;
          request.response.headers.set('Location', '/redirect-target');
        } else {
          redirectTargetHit = true;
          request.response.statusCode = HttpStatus.ok;
          request.response.write('unexpected');
        }
        await request.response.close();
      });
      try {
        final api = DentalApi('http://127.0.0.1:${server.port}')
          ..accessToken = 'FAKE_API_ACCESS_TOKEN';
        await expectLater(
          api.call('GET', '/redirect'),
          throwsA(isA<DentalApiException>()),
        );
        expect(redirectTargetHit, isFalse);
      } finally {
        await subscription.cancel();
        await server.close(force: true);
      }
    });

    test('rejects embedded credentials, query strings and fragments', () {
      expect(
        () => DentalApi('https://user:password@clinic-api.example.mr'),
        throwsArgumentError,
      );
      expect(
        () => DentalApi('https://clinic-api.example.mr?token=secret'),
        throwsArgumentError,
      );
      expect(
        () => DentalApi('https://clinic-api.example.mr#fragment'),
        throwsArgumentError,
      );
    });
  });
}
