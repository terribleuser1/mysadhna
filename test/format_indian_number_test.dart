import 'package:flutter_test/flutter_test.dart';
import 'package:my_sadhna/main.dart';

void main() {
  group('formatIndianNumber', () {
    test('formats thousands', () {
      expect(formatIndianNumber(1234), '1.2 K');
    });

    test('formats lakhs', () {
      expect(formatIndianNumber(100000), '1.0 L');
    });

    test('formats crores', () {
      expect(formatIndianNumber(10000000), '1.0 Cr');
    });

    test('keeps smaller values unchanged', () {
      expect(formatIndianNumber(999), '999');
    });
  });
}
