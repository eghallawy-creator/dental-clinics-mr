import 'package:flutter_test/flutter_test.dart';
import 'package:dental_clinic_mr/clinic_workflows.dart';

void main() {
  test('MRU amounts reject invalid precision and negative numbers', () {
    expect(parseMru('1500'), 1500);
    expect(parseMru('125.50'), 125.5);
    expect(parseMru('125,50'), 125.5);
    expect(parseMru('0'), isNull);
    expect(parseMru('-3'), isNull);
    expect(parseMru('14.999'), isNull);
    expect(parseMru('not-a-number'), isNull);
    expect(parseMru('100000001'), isNull);
  });
}
