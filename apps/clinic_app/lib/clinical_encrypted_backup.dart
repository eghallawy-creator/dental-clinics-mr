import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'clinical_offline_database.dart';

/// Chunked authenticated backup envelope for an already-encrypted sqlite3mc
/// clinical database. The backup is encrypted again with a domain-separated
/// key derived from the database key; the key itself is never stored in the file.
class ClinicalEncryptedBackup {
  ClinicalEncryptedBackup._();

  static const formatVersion = 1;
  static const defaultChunkSize = 1024 * 1024;
  static const _minimumChunkSize = 4096;
  static const _maximumChunkSize = 4 * 1024 * 1024;
  static const _maximumBackupBytes = 20 * 1024 * 1024 * 1024;
  static const _magic = <int>[0x44, 0x45, 0x4e, 0x54, 0x44, 0x42, 0x4b, 0x31]; // DENTDBK1
  static const _headerLength = 8 + 1 + 4 + 8 + 32;
  static final AesGcm _cipher = AesGcm.with256bits();
  static final Hmac _kdf = Hmac.sha256();

  static List<int> _randomBytes(int length) {
    final random = Random.secure();
    return List<int>.generate(length, (_) => random.nextInt(256),
        growable: false);
  }

  static String _temporarySuffix() => _randomBytes(8)
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();

  static List<int> _uint32(int value) {
    final data = ByteData(4)..setUint32(0, value, Endian.big);
    return data.buffer.asUint8List();
  }

  static List<int> _uint64(int value) {
    final data = ByteData(8)..setUint64(0, value, Endian.big);
    return data.buffer.asUint8List();
  }

  static int _readUint32(List<int> bytes) =>
      ByteData.sublistView(Uint8List.fromList(bytes)).getUint32(0, Endian.big);

  static int _readUint64(List<int> bytes) =>
      ByteData.sublistView(Uint8List.fromList(bytes)).getUint64(0, Endian.big);

  static Future<List<int>> _clinicHash(String clinicId) async =>
      (await Sha256().hash(utf8.encode(clinicId))).bytes;

  static Future<List<int>> _backupKey(String encodedDatabaseKey) async {
    final keyBytes = base64Url.decode(base64Url.normalize(encodedDatabaseKey));
    if (keyBytes.length != 32) {
      keyBytes.fillRange(0, keyBytes.length, 0);
      throw StateError('Clinical database key must be 256 bits.');
    }
    try {
      return (await _kdf.calculateMac(
        utf8.encode('dental-clinical-backup-key-v1'),
        secretKey: SecretKey(keyBytes),
      )).bytes;
    } finally {
      keyBytes.fillRange(0, keyBytes.length, 0);
    }
  }

  static List<int> _associatedData(
    List<int> clinicHash,
    int chunkIndex,
    int plainLength,
  ) =>
      <int>[
        ...utf8.encode('dental-clinical-backup-v1'),
        ...clinicHash,
        ..._uint64(chunkIndex),
        ..._uint32(plainLength),
      ];

  static Future<List<int>> _readExact(
    RandomAccessFile file,
    int length,
    String field,
  ) async {
    final builder = BytesBuilder(copy: false);
    var remaining = length;
    while (remaining > 0) {
      final chunk = await file.read(remaining);
      if (chunk.isEmpty) {
        throw FormatException('Encrypted clinical backup is truncated at $field.');
      }
      builder.add(chunk);
      remaining -= chunk.length;
    }
    return builder.takeBytes();
  }

  static Future<void> create({
    required ClinicalOfflineDatabase database,
    required String backupPath,
    required String databaseKey,
    required String clinicId,
    int chunkSize = defaultChunkSize,
  }) async {
    if (clinicId.isEmpty ||
        chunkSize < _minimumChunkSize ||
        chunkSize > _maximumChunkSize) {
      throw ArgumentError('Invalid clinic ID or backup chunk size.');
    }
    if (database.isOpen) {
      throw StateError('Close the clinical database before creating a backup.');
    }

    final sourceFile = File(database.path);
    final databasePath = database.path;
    if (!await sourceFile.exists()) {
      throw StateError('Clinical database file does not exist.');
    }
    final walFile = File('$databasePath-wal');
    if (await walFile.exists() && await walFile.length() > 0) {
      throw StateError(
        'Close and checkpoint the clinical database before creating a backup.',
      );
    }

    final target = File(backupPath);
    if (await target.exists()) {
      throw StateError('Refusing to overwrite an existing clinical backup.');
    }
    await target.parent.create(recursive: true);

    final totalLength = await sourceFile.length();
    if (totalLength <= 0 || totalLength > _maximumBackupBytes) {
      throw StateError('Clinical database size is outside the supported backup limit.');
    }

    final clinicHash = await _clinicHash(clinicId);
    final key = await _backupKey(databaseKey);
    final temporary = File('$backupPath.tmp.${_temporarySuffix()}');
    RandomAccessFile? input;
    RandomAccessFile? output;

    try {
      input = await sourceFile.open(mode: FileMode.read);
      output = await temporary.open(mode: FileMode.write);

      final header = <int>[
        ..._magic,
        formatVersion,
        ..._uint32(chunkSize),
        ..._uint64(totalLength),
        ...clinicHash,
      ];
      await output.writeFrom(header);

      var remaining = totalLength;
      var chunkIndex = 0;
      while (remaining > 0) {
        final plainLength = min(chunkSize, remaining);
        final plaintext = await _readExact(input, plainLength, 'chunk $chunkIndex');
        final nonce = _randomBytes(_cipher.nonceLength);
        try {
          final box = await _cipher.encrypt(
            plaintext,
            secretKey: SecretKey(key),
            nonce: nonce,
            aad: _associatedData(clinicHash, chunkIndex, plainLength),
          );

          await output.writeFrom(_uint32(plainLength));
          await output.writeFrom(box.nonce);
          await output.writeFrom(box.mac.bytes);
          await output.writeFrom(box.cipherText);
        } finally {
          plaintext.fillRange(0, plaintext.length, 0);
        }
        remaining -= plainLength;
        chunkIndex++;
      }

      await output.flush();
      await output.close();
      output = null;
      await input.close();
      input = null;
      await temporary.rename(backupPath);
    } catch (_) {
      await output?.close();
      output = null;
      await input?.close();
      input = null;
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    } finally {
      await output?.close();
      await input?.close();
      key.fillRange(0, key.length, 0);
    }
  }

  static Future<void> restore({
    required String backupPath,
    required String databasePath,
    required String databaseKey,
    required String clinicId,
  }) async {
    if (clinicId.isEmpty) throw ArgumentError.value(clinicId, 'clinicId');
    final backupFile = File(backupPath);
    if (!await backupFile.exists()) {
      throw StateError('Encrypted clinical backup does not exist.');
    }
    final target = File(databasePath);
    if (await target.exists()) {
      throw StateError('Refusing to overwrite an existing clinical database.');
    }
    await target.parent.create(recursive: true);

    final key = await _backupKey(databaseKey);
    final temporary = File('$databasePath.tmp.${_temporarySuffix()}');
    RandomAccessFile? input;
    RandomAccessFile? output;

    try {
      input = await backupFile.open(mode: FileMode.read);
      if (await input.length() < _headerLength) {
        throw const FormatException('Encrypted clinical backup header is truncated.');
      }
      final header = await _readExact(input, _headerLength, 'header');
      for (var i = 0; i < _magic.length; i++) {
        if (header[i] != _magic[i]) {
          throw const FormatException('Encrypted clinical backup format is invalid.');
        }
      }
      if (header[8] != formatVersion) {
        throw const FormatException('Unsupported encrypted clinical backup version.');
      }

      final chunkSize = _readUint32(header.sublist(9, 13));
      final totalLength = _readUint64(header.sublist(13, 21));
      final clinicHash = header.sublist(21, 53);
      final expectedClinicHash = await _clinicHash(clinicId);
      if (chunkSize < _minimumChunkSize || chunkSize > _maximumChunkSize ||
          totalLength <= 0 || totalLength > _maximumBackupBytes ||
          clinicHash.length != expectedClinicHash.length) {
        throw const FormatException('Encrypted clinical backup header values are invalid.');
      }
      var hashDifference = 0;
      for (var i = 0; i < clinicHash.length; i++) {
        hashDifference |= clinicHash[i] ^ expectedClinicHash[i];
      }
      if (hashDifference != 0) {
        throw const FormatException('Encrypted backup belongs to a different clinic.');
      }

      output = await temporary.open(mode: FileMode.write);
      var remaining = totalLength;
      var chunkIndex = 0;
      while (remaining > 0) {
        final expectedLength = min(chunkSize, remaining);
        final recordLength = _readUint32(
          await _readExact(input, 4, 'chunk length'),
        );
        if (recordLength != expectedLength) {
          throw const FormatException('Encrypted backup chunk length is invalid.');
        }
        final nonce = await _readExact(input, _cipher.nonceLength, 'chunk nonce');
        final tag = await _readExact(input, 16, 'chunk tag');
        final ciphertext = await _readExact(input, recordLength, 'chunk ciphertext');
        final plaintext = await _cipher.decrypt(
          SecretBox(ciphertext, nonce: nonce, mac: Mac(tag)),
          secretKey: SecretKey(key),
          aad: _associatedData(clinicHash, chunkIndex, recordLength),
        );
        if (plaintext.length != recordLength) {
          throw const FormatException('Decrypted clinical backup chunk has an invalid length.');
        }
        try {
          await output.writeFrom(plaintext);
        } finally {
          plaintext.fillRange(0, plaintext.length, 0);
        }
        remaining -= recordLength;
        chunkIndex++;
      }

      if (await input.position != await input.length()) {
        throw const FormatException('Encrypted clinical backup has trailing data.');
      }
      await output.flush();
      await output.close();
      output = null;
      await input.close();
      input = null;
      await temporary.rename(databasePath);
    } catch (_) {
      await output?.close();
      output = null;
      await input?.close();
      input = null;
      if (await temporary.exists()) await temporary.delete();
      rethrow;
    } finally {
      await output?.close();
      await input?.close();
      key.fillRange(0, key.length, 0);
    }
  }
}
