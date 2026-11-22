import 'dart:io';

import 'encrypted_synthetic_lab.dart';
import 'synthetic_device_key_vault.dart';

/// Opens only a FAKE-data PowerSync SQLite file using an OS-backed device key.
/// No clinical table or remote synchronization is enabled.
class SyntheticDeviceEncryptedCache {
  const SyntheticDeviceEncryptedCache({
    required this.path,
    required this.vault,
  });

  final String path;
  final SyntheticDeviceKeyVault vault;

  Future<EncryptedSyntheticLab> open() async {
    // If the database survived but the OS key did not (e.g. reinstall or
    // stolen-device wipe), fail closed instead of generating an unrelated key.
    final exists = await File(path).exists();
    if (exists) {
      if (!await vault.hasValidKey()) {
        throw StateError('Existing fake database has no decryption key');
      }
    } else {
      await vault.createIfMissing();
    }

    return vault.withExistingDemoKey((key) async {
      final database = EncryptedSyntheticLab(path: path, key: key);
      await database.open();
      return database;
    });
  }
}
