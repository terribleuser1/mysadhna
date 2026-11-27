import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:my_sadhna/services/image_optimization_service.dart';

void main() {
  group('ImageOptimizationService', () {
    test('compresses photographs below 150 KB', () async {
      final original = img.Image(width: 1200, height: 600);
      img.fill(original, color: img.ColorRgb8(180, 120, 90));

      final input = Uint8List.fromList(img.encodePng(original));

      final result = await ImageOptimizationService.optimizeProfilePhoto(input);

      expect(result.length, lessThanOrEqualTo(150 * 1024));
      expect(result.length, greaterThan(0));

      // Confirm JPEG output.
      expect(result[0], 0xFF);
      expect(result[1], 0xD8);
      expect(result[2], 0xFF);
    });

    test('preserves aspect ratio without square cropping', () async {
      final original = img.Image(width: 1200, height: 600);
      img.fill(original, color: img.ColorRgb8(100, 140, 180));

      final input = Uint8List.fromList(img.encodePng(original));

      final result = await ImageOptimizationService.optimizeProfilePhoto(input);

      final decoded = img.decodeImage(result);

      expect(decoded, isNotNull);
      expect(decoded!.width, lessThanOrEqualTo(512));
      expect(decoded.height, lessThanOrEqualTo(512));
      expect(decoded.width / decoded.height, closeTo(2.0, 0.02));
    });

    test('rejects invalid image data', () async {
      expect(
        ImageOptimizationService.optimizeProfilePhoto(
          Uint8List.fromList([1, 2, 3, 4, 5]),
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('rejects empty image data', () async {
      expect(
        ImageOptimizationService.optimizeProfilePhoto(Uint8List(0)),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
