import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Centralized image optimization for My Sadhna.
///
/// Profile photos are resized proportionally, re-encoded as JPEG,
/// and compressed to the existing 150 KB storage limit.
class ImageOptimizationService {
  ImageOptimizationService._();

  static const int profileMaxDimension = 512;
  static const int profileMaxBytes = 150 * 1024;

  /// Optimizes a profile photo without permanently cropping it.
  ///
  /// Processing runs in a background isolate on native Flutter platforms.
  static Future<Uint8List> optimizeProfilePhoto(Uint8List originalBytes) async {
    if (originalBytes.isEmpty) {
      throw const FormatException('The selected image is empty.');
    }

    return compute(_optimizeProfilePhotoInIsolate, originalBytes);
  }
}

/// Top-level callback required by Flutter compute().
Uint8List _optimizeProfilePhotoInIsolate(Uint8List originalBytes) {
  final decoded = img.decodeImage(originalBytes);

  if (decoded == null) {
    throw const FormatException(
      'This image format could not be processed. Choose another photograph.',
    );
  }

  // Correct camera orientation before resizing.
  // Re-encoding also removes unnecessary original metadata.
  final oriented = img.bakeOrientation(decoded);

  if (oriented.width <= 0 || oriented.height <= 0) {
    throw const FormatException('The photograph has invalid dimensions.');
  }

  var longestSide = oriented.width > oriented.height
      ? oriented.width
      : oriented.height;

  if (longestSide > ImageOptimizationService.profileMaxDimension) {
    longestSide = ImageOptimizationService.profileMaxDimension;
  }

  const qualities = [82, 76, 70, 64, 58, 52, 46, 40];

  while (true) {
    // Supply only one dimension so the original aspect ratio is preserved.
    final resized = oriented.width >= oriented.height
        ? img.copyResize(oriented, width: longestSide)
        : img.copyResize(oriented, height: longestSide);

    for (final quality in qualities) {
      final bytes = Uint8List.fromList(
        img.encodeJpg(resized, quality: quality),
      );

      if (bytes.length <= ImageOptimizationService.profileMaxBytes) {
        return bytes;
      }
    }

    // If quality reduction is insufficient, reduce dimensions gradually.
    if (longestSide <= 256) {
      throw StateError(
        'The photograph cannot meet the 150 KB limit without further '
        'quality reduction. Please choose another photograph.',
      );
    }

    longestSide = (longestSide * 0.85).round();

    if (longestSide < 256) {
      longestSide = 256;
    }
  }
}
