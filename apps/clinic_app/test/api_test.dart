import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/api.dart';

void main() {
  group('Clinical operation IDs', () {
    test('generates unique RFC 4122 version 4 IDs', () {
      final ids = List<String>.generate(256, (_) => newOperationId());
      final uuidV4 = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );

      expect(ids.toSet(), hasLength(256));
      for (final id in ids) {
        expect(uuidV4.hasMatch(id), isTrue, reason: 'Invalid operation ID: $id');
      }
    });
  });

  group('FDI tooth validation', () {
    test('accepts permanent and primary dentition numbers', () {
      for (final number in <int>[
        11, 18, 21, 28, 31, 38, 41, 48,
        51, 55, 61, 65, 71, 75, 81, 85,
      ]) {
        expect(validFdiTooth(number), isTrue, reason: 'Expected $number to be valid');
      }
    });

    test('rejects invalid quadrants and tooth positions', () {
      for (final number in <int>[0, 10, 19, 49, 50, 56, 60, 66, 80, 86, 99]) {
        expect(validFdiTooth(number), isFalse, reason: 'Expected $number to be invalid');
      }
    });
  });
}
