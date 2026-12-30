import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import '../models/person.dart';

class FaceExtractionResult {
  final bool success;
  final List<double>? embedding;
  final String? thumbnailBase64;
  final String? errorMessage;

  const FaceExtractionResult({
    required this.success,
    this.embedding,
    this.thumbnailBase64,
    this.errorMessage,
  });
}

class FaceMatchResult {
  final Person? person;
  final double similarity;

  const FaceMatchResult({
    required this.person,
    required this.similarity,
  });

  bool get isMatch => person != null;
}

class FaceRecognitionService {
  FaceRecognitionService._();
  static final FaceRecognitionService instance = FaceRecognitionService._();

  /// Minimum cosine similarity required to consider two face embeddings a match.
  static const double matchThreshold = 0.65;

  /// Decodes [imageBytes], crops the centered face region, verifies lighting/contrast,
  /// and extracts an L2-normalized appearance embedding + compact JPEG thumbnail.
  Future<FaceExtractionResult> extractEmbeddingFromBytes(Uint8List imageBytes) async {
    try {
      final decoded = img.decodeImage(imageBytes);
      if (decoded == null) {
        return const FaceExtractionResult(
          success: false,
          errorMessage: 'Unable to decode image.',
        );
      }

      final oriented = img.bakeOrientation(decoded);
      if (oriented.width < 48 || oriented.height < 48) {
        return const FaceExtractionResult(
          success: false,
          errorMessage: 'Image resolution is too small. Please capture a clearer photo.',
        );
      }

      final faceCrop = _cropCenteredFaceRegion(oriented);
      final embedding = computeEmbeddingFromCrop(faceCrop);

      // Verify image isn't completely blank/dark
      final variance = _computeLuminanceVariance(faceCrop);
      if (variance < 0.001) {
        return const FaceExtractionResult(
          success: false,
          errorMessage: 'Image is too dark or uniform. Ensure your face is well-lit.',
        );
      }

      final thumb = img.copyResize(faceCrop, width: 160, height: 160);
      final thumbBytes = img.encodeJpg(thumb, quality: 78);

      return FaceExtractionResult(
        success: true,
        embedding: embedding,
        thumbnailBase64: base64Encode(thumbBytes),
      );
    } catch (e) {
      return FaceExtractionResult(
        success: false,
        errorMessage: 'Face analysis failed: $e',
      );
    }
  }

  img.Image _cropCenteredFaceRegion(img.Image image) {
    final minDim = math.min(image.width, image.height);
    final cropSize = (minDim * 0.68).round().clamp(48, minDim);
    final left = ((image.width - cropSize) / 2).round().clamp(0, image.width - cropSize);
    final top = ((image.height - cropSize) / 2.2).round().clamp(0, image.height - cropSize);

    return img.copyCrop(
      image,
      x: left,
      y: top,
      width: cropSize,
      height: cropSize,
    );
  }

  double _computeLuminanceVariance(img.Image crop) {
    final sample = img.copyResize(crop, width: 16, height: 16);
    final values = <double>[];
    for (var y = 0; y < 16; y++) {
      for (var x = 0; x < 16; x++) {
        final p = sample.getPixel(x, y);
        values.add((0.299 * p.r + 0.587 * p.g + 0.114 * p.b) / 255.0);
      }
    }
    final mean = values.reduce((a, b) => a + b) / values.length;
    var sumSq = 0.0;
    for (final v in values) {
      final d = v - mean;
      sumSq += d * d;
    }
    return sumSq / values.length;
  }

  /// Computes a deterministic L2-normalized embedding vector from a cropped face image.
  ///
  /// Combines:
  /// 1. 4x4 cell Histogram of Oriented Gradients (HOG, 8 bins/cell = 128 dims)
  ///    for lighting-invariant facial structure.
  /// 2. 8x8 zero-mean unit-variance grayscale appearance grid (64 dims).
  List<double> computeEmbeddingFromCrop(img.Image cropped) {
    final resized = img.copyResize(
      cropped,
      width: 64,
      height: 64,
      interpolation: img.Interpolation.linear,
    );

    final gray = List<List<double>>.generate(
      64,
      (y) => List<double>.generate(64, (x) {
        final pixel = resized.getPixel(x, y);
        return (0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b) / 255.0;
      }),
    );

    // 1. HOG features: 4x4 cells (each 16x16 px), 8 orientation bins = 128 dims
    final hog = <double>[];
    const cells = 4;
    const cellSize = 16;
    const bins = 8;

    for (var cy = 0; cy < cells; cy++) {
      for (var cx = 0; cx < cells; cx++) {
        final hist = List<double>.filled(bins, 0.0);
        for (var y = cy * cellSize + 1; y < (cy + 1) * cellSize - 1; y++) {
          for (var x = cx * cellSize + 1; x < (cx + 1) * cellSize - 1; x++) {
            final gx = gray[y][x + 1] - gray[y][x - 1];
            final gy = gray[y + 1][x] - gray[y - 1][x];
            final mag = math.sqrt(gx * gx + gy * gy);
            var angle = math.atan2(gy, gx);
            if (angle < 0) angle += math.pi;
            final bin = ((angle / math.pi) * bins).floor().clamp(0, bins - 1);
            hist[bin] += mag;
          }
        }
        hog.addAll(_l2Normalize(hist));
      }
    }

    // 2. 8x8 normalized intensity patch grid = 64 dims
    final grid = <double>[];
    for (var gy = 0; gy < 8; gy++) {
      for (var gx = 0; gx < 8; gx++) {
        var sum = 0.0;
        for (var y = gy * 8; y < (gy + 1) * 8; y++) {
          for (var x = gx * 8; x < (gx + 1) * 8; x++) {
            sum += gray[y][x];
          }
        }
        grid.add(sum / 64.0);
      }
    }
    final normGrid = _zScoreNormalize(grid);

    final combined = <double>[
      ...hog.map((v) => v * 1.0),
      ...normGrid.map((v) => v * 0.45),
    ];

    return _l2Normalize(combined);
  }

  /// Finds the best matching person in [enrolledPeople] for [probeEmbedding].
  FaceMatchResult findBestMatch(
    List<double> probeEmbedding,
    List<Person> enrolledPeople, {
    double threshold = matchThreshold,
  }) {
    Person? bestPerson;
    var bestSimilarity = -1.0;

    for (final person in enrolledPeople) {
      for (final stored in person.embeddings) {
        final sim = cosineSimilarity(probeEmbedding, stored);
        if (sim > bestSimilarity) {
          bestSimilarity = sim;
          bestPerson = person;
        }
      }
    }

    if (bestPerson != null && bestSimilarity >= threshold) {
      return FaceMatchResult(person: bestPerson, similarity: bestSimilarity);
    }

    return FaceMatchResult(
      person: null,
      similarity: bestSimilarity < 0 ? 0.0 : bestSimilarity,
    );
  }

  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.length != b.length || a.isEmpty) return 0.0;
    var dot = 0.0;
    var normA = 0.0;
    var normB = 0.0;
    for (var i = 0; i < a.length; i++) {
      dot += a[i] * b[i];
      normA += a[i] * a[i];
      normB += b[i] * b[i];
    }
    final denom = math.sqrt(normA) * math.sqrt(normB);
    if (denom == 0.0) return 0.0;
    return (dot / denom).clamp(-1.0, 1.0);
  }

  static List<double> _l2Normalize(List<double> values) {
    var sumSq = 0.0;
    for (final v in values) {
      sumSq += v * v;
    }
    final norm = math.sqrt(sumSq);
    if (norm == 0.0) return List<double>.filled(values.length, 0.0);
    return values.map((v) => v / norm).toList();
  }

  static List<double> _zScoreNormalize(List<double> values) {
    if (values.isEmpty) return values;
    final mean = values.reduce((a, b) => a + b) / values.length;
    var variance = 0.0;
    for (final v in values) {
      final d = v - mean;
      variance += d * d;
    }
    final std = math.sqrt(variance / values.length);
    if (std < 1e-6) return List<double>.filled(values.length, 0.0);
    return values.map((v) => (v - mean) / std).toList();
  }
}
