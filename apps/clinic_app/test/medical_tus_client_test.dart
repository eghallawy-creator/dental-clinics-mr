import 'package:flutter_test/flutter_test.dart';

import '../lib/api.dart';
import '../lib/medical_tus_client.dart';

void main() {
  group('MedicalTusClient', () {
    test('maps only supported medical file extensions', () {
      expect(MedicalTusClient.contentTypeForFileName('scan.PNG'), 'image/png');
      expect(MedicalTusClient.contentTypeForFileName('photo.jpeg'), 'image/jpeg');
      expect(MedicalTusClient.contentTypeForFileName('report.pdf'), 'application/pdf');
      expect(MedicalTusClient.contentTypeForFileName('image.dcm'), 'application/dicom');
      expect(MedicalTusClient.contentTypeForFileName('image.dicom'), 'application/dicom');
      expect(MedicalTusClient.contentTypeForFileName('archive.zip'), isNull);
      expect(MedicalTusClient.contentTypeForFileName('without-extension'), isNull);
    });

    test('requires the exact authoritative Upload-Offset after PATCH', () {
      expect(
        MedicalTusClient.requirePatchOffset({'upload-offset': '1024'}, 1024),
        1024,
      );
      expect(
        () => MedicalTusClient.requirePatchOffset({}, 1024),
        throwsA(isA<StateError>()),
      );
      expect(
        () => MedicalTusClient.requirePatchOffset({'upload-offset': 'invalid'}, 1024),
        throwsA(isA<StateError>()),
      );
      expect(
        () => MedicalTusClient.requirePatchOffset({'upload-offset': '1023'}, 1024),
        throwsA(isA<StateError>()),
      );
    });

    test('keeps the server contract maximum at 64 MiB', () {
      expect(MedicalTusClient.maxFileBytes, 64 * 1024 * 1024);
      expect(MedicalTusClient.chunkBytes, 1024 * 1024);
    });

    test('reports SHA-256 mismatch separately from antivirus rejection', () {
      expect(
        MedicalTusClient.rejectionMessageForErrorCode('medical_upload_sha256_mismatch'),
        contains('SHA-256'),
      );
      expect(
        MedicalTusClient.rejectionMessageForErrorCode('medical_file_rejected_by_antivirus'),
        contains('الفيروسات'),
      );
      expect(
        MedicalTusClient.rejectionMessageForErrorCode('unknown'),
        contains('الخادم'),
      );
    });

    test('does not require a network connection to construct the client', () {
      final client = MedicalTusClient(DentalApi('https://clinic.example.invalid'));
      expect(client, isA<MedicalTusClient>());
    });
  });
}
