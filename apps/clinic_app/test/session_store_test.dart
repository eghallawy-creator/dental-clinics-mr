import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/session_store.dart';

class MemorySecureKeyValueStore implements SecureKeyValueStore {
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

  test('persists only non-secret identity metadata for offline restart', () async {
    final storage = MemorySecureKeyValueStore();
    final sessions = DentalSessionStore(storage: storage);
    await sessions.save(
      apiBaseUrl: 'https://clinic-api.example.mr',
      accessToken: 'short-lived-test-token',
      userId: 'synthetic-user-id',
      clinicId: 'synthetic-clinic-id',
      role: 'dentist',
      userName: 'Synthetic Dentist',
    );

    final restored = await sessions.read();
    expect(restored?.userId, 'synthetic-user-id');
    expect(restored?.clinicId, 'synthetic-clinic-id');
    expect(restored?.role, 'dentist');
    expect(restored?.userName, 'Synthetic Dentist');
    expect(storage.values.keys, isNot(contains('password')));
  });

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
