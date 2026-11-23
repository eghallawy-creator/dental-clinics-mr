import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/session_store.dart';

class MemorySecureStore implements SecureKeyValueStore {
  final Map<String, String> values = {};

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

void main() {
  group('DentalSessionStore', () {
    test('validates API URLs before authentication requests', () {
      expect(DentalSessionStore.isAllowedApiBaseUrl('https://api.example.test'), isTrue);
      expect(DentalSessionStore.isAllowedApiBaseUrl('http://127.0.0.1:5000'), isTrue);
      expect(DentalSessionStore.isAllowedApiBaseUrl('http://api.example.test'), isFalse);
      expect(DentalSessionStore.isAllowedApiBaseUrl('https://'), isFalse);
    });
    test('normalizes and persists an HTTPS API origin with the access token',
        () async {
      final storage = MemorySecureStore();
      final sessions = DentalSessionStore(storage: storage);

      await sessions.save(
        apiBaseUrl: ' https://api.example.test/ ',
        accessToken: 'synthetic-token',
      );

      final session = await sessions.read();
      expect(session, isNotNull);
      expect(session!.apiBaseUrl, 'https://api.example.test');
      expect(session.accessToken, 'synthetic-token');
    });

    test('allows HTTP only for loopback development endpoints', () async {
      final storage = MemorySecureStore();
      final sessions = DentalSessionStore(storage: storage);

      await sessions.save(
        apiBaseUrl: 'http://127.0.0.1:5000',
        accessToken: 'synthetic-token',
      );

      expect((await sessions.read())!.apiBaseUrl, 'http://127.0.0.1:5000');
    });

    test('rejects public HTTP and URLs containing user info or query data',
        () async {
      final storage = MemorySecureStore();
      final sessions = DentalSessionStore(storage: storage);

      for (final url in [
        'http://api.example.test',
        'https://user:password@api.example.test',
        'https://api.example.test?token=secret',
        'https://api.example.test#fragment',
      ]) {
        await expectLater(
          sessions.save(apiBaseUrl: url, accessToken: 'synthetic-token'),
          throwsArgumentError,
        );
      }

      expect(storage.values, isEmpty);
    });

    test('clears a persisted token when its API origin is no longer allowed',
        () async {
      final storage = MemorySecureStore()
        ..values['dental_clinic_mr.session.access_token.v1'] = 'synthetic-token'
        ..values['dental_clinic_mr.session.api_base_url.v1'] =
            'http://api.example.test';
      final sessions = DentalSessionStore(storage: storage);

      expect(await sessions.read(), isNull);
      expect(storage.values, isEmpty);
    });

    test('clear removes both persisted session fields', () async {
      final storage = MemorySecureStore();
      final sessions = DentalSessionStore(storage: storage);
      await sessions.save(
        apiBaseUrl: 'https://api.example.test',
        accessToken: 'synthetic-token',
      );

      await sessions.clear();

      expect(storage.values, isEmpty);
    });
  });
}
