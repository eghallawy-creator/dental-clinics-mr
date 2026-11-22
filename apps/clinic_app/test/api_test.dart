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
