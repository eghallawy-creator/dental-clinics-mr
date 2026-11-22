import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/session_store.dart';

class MemorySecureKeyValueStore implements SecureKeyValueStore {
  final Map<String, String> values = {};
  bool rejectWrites = false;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    if (rejectWrites) throw StateError('Secure storage unavailable');
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

void main() {
  test('saves and restores a short-lived session', () async {
    final storage = MemorySecureKeyValueStore();
    final sessions = DentalSessionStore(storage: storage);

    await sessions.save(
      apiBaseUrl: 'https://clinic-api.example.mr/',
      accessToken: 'short-lived-test-token',
    );
    final restored = await sessions.read();

    expect(restored?.apiBaseUrl, 'https://clinic-api.example.mr');
    expect(restored?.accessToken, 'short-lived-test-token');
  });

  test(
    'failed origin change never rebinds a token to another server',
    () async {
      final storage = MemorySecureKeyValueStore();
      final sessions = DentalSessionStore(storage: storage);
      await sessions.save(
        apiBaseUrl: 'https://first.example.invalid',
        accessToken: 'FIRST_FAKE_TOKEN',
      );
      storage.rejectWrites = true;
      await expectLater(
        sessions.save(
          apiBaseUrl: 'https://second.example.invalid',
          accessToken: 'SECOND_FAKE_TOKEN',
        ),
        throwsStateError,
      );
      final restored = await sessions.read();
      expect(restored?.apiBaseUrl, 'https://first.example.invalid');
      expect(restored?.accessToken, 'FIRST_FAKE_TOKEN');
      expect(storage.values.length, 1);
    },
  );

  test('allows HTTP only for loopback development endpoints', () async {
    final sessions = DentalSessionStore(storage: MemorySecureKeyValueStore());
    await sessions.save(
      apiBaseUrl: 'http://127.0.0.1:5000',
      accessToken: 'local-test-token',
    );
    await expectLater(
      sessions.save(
        apiBaseUrl: 'http://192.168.1.10:5000',
        accessToken: 'insecure-test-token',
      ),
      throwsArgumentError,
    );
  });

  test('clears incomplete session pairs', () async {
    final storage = MemorySecureKeyValueStore();
    storage.values['dental_clinic_mr.session.access_token.v1'] = 'orphan-token';
    final sessions = DentalSessionStore(storage: storage);

    expect(await sessions.read(), isNull);
    expect(storage.values, isEmpty);
  });

  test('logout removes both persisted values', () async {
    final storage = MemorySecureKeyValueStore();
    final sessions = DentalSessionStore(storage: storage);
    await sessions.save(
      apiBaseUrl: 'https://clinic-api.example.mr',
      accessToken: 'short-lived-test-token',
    );

    await sessions.clear();

    expect(storage.values, isEmpty);
  });
}
