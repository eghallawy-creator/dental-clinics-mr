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

    test('keeps the server contract maximum at 64 MiB', () {
      expect(MedicalTusClient.maxFileBytes, 64 * 1024 * 1024);
      expect(MedicalTusClient.chunkBytes, 1024 * 1024);
    });

    test('does not require a network connection to construct the client', () {
      final client = MedicalTusClient(DentalApi('https://clinic.example.invalid'));
      expect(client, isA<MedicalTusClient>());
    });
  });
}
