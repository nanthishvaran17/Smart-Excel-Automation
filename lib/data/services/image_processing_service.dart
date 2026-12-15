import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/scanning.dart';
import 'auth_security_service.dart';
import 'ocr_service.dart';

class ImageQualityReport {
  final double sharpnessScore; // 0..1
  final double brightnessScore; // 0..1
  final double skewAngleDegrees;
  final bool wasAutoEnhanced;

  const ImageQualityReport({
    required this.sharpnessScore,
    required this.brightnessScore,
    required this.skewAngleDegrees,
    required this.wasAutoEnhanced,
  });

  bool get isLowLight => brightnessScore < 0.35;
  bool get isBlurry => sharpnessScore < 0.30;
}

class ProcessedScanImage {
  final Uint8List enhancedBytes;
  final Uint8List croppedRegionBytes;
  final Uint8List? ocrPaperBytes;
  final NormalizedRect detectedDocumentBounds;
  final ImageQualityReport quality;

  const ProcessedScanImage({
    required this.enhancedBytes,
    required this.croppedRegionBytes,
    this.ocrPaperBytes,
    required this.detectedDocumentBounds,
    required this.quality,
  });

  Uint8List get bestOcrBytes =>
      (ocrPaperBytes != null && ocrPaperBytes!.isNotEmpty)
          ? ocrPaperBytes!
          : croppedRegionBytes;
}

/// Isolate-backed computer vision & photo-quality pipeline:
/// auto-crop, deskew, low-light/shadow correction, blur sharpening, and encrypted proof storage.
class ImageProcessingService {
  final AuthSecurityService _securityService;

  ImageProcessingService(this._securityService);

  /// Runs heavy image enhancement & region cropping in a background isolate
  /// so the camera preview stays at 60fps.
  ///
  /// When [fastMode] is `true`, skips expensive per-pixel paper whitening,
  /// skew detection, and duplicate JPEG encodes for near-instant uploads/scans.
  Future<ProcessedScanImage> processForOcr({
    required Uint8List sourceBytes,
    required NormalizedRect selectedArea,
    bool autoFixLowLight = true,
    bool autoSharpen = true,
    bool autoDeskew = true,
    bool fastMode = false,
  }) async {
    final isFullFrame = selectedArea.left <= 0.03 &&
        selectedArea.top <= 0.03 &&
        selectedArea.width >= 0.94 &&
        selectedArea.height >= 0.94;
    if (fastMode && isFullFrame) {
      final hdr = OcrService.readImageHeaderFast(sourceBytes);
      if (hdr != null &&
          hdr.orientation <= 1 &&
          math.max(hdr.width, hdr.height) <= 1920) {
        return ProcessedScanImage(
          enhancedBytes: sourceBytes,
          croppedRegionBytes: sourceBytes,
          ocrPaperBytes: null,
          detectedDocumentBounds: const NormalizedRect(
            left: 0.04,
            top: 0.06,
            width: 0.92,
            height: 0.88,
          ),
          quality: const ImageQualityReport(
            sharpnessScore: 0.82,
            brightnessScore: 0.62,
            skewAngleDegrees: 0.0,
            wasAutoEnhanced: false,
          ),
        );
      }
    }
    if (Platform.environment['FLUTTER_TEST'] == 'true') {
      return _processInIsolate(
        sourceBytes: sourceBytes,
        selectedArea: selectedArea,
        autoFixLowLight: autoFixLowLight,
        autoSharpen: autoSharpen,
        autoDeskew: autoDeskew,
        fastMode: fastMode,
      );
    }
    return Isolate.run(() {
      return _processInIsolate(
        sourceBytes: sourceBytes,
        selectedArea: selectedArea,
        autoFixLowLight: autoFixLowLight,
        autoSharpen: autoSharpen,
        autoDeskew: autoDeskew,
        fastMode: fastMode,
      );
    });
  }

  static ProcessedScanImage _processInIsolate({
    required Uint8List sourceBytes,
    required NormalizedRect selectedArea,
    required bool autoFixLowLight,
    required bool autoSharpen,
    required bool autoDeskew,
    required bool fastMode,
  }) {
    final decodedRaw = img.decodeImage(sourceBytes);
    if (decodedRaw == null) {
      throw ArgumentError('Unable to decode captured image bytes.');
    }
    final needsBake = decodedRaw.exif.imageIfd.hasOrientation &&
        decodedRaw.exif.imageIfd.orientation != 1;
    final uprightRaw =
        needsBake ? img.bakeOrientation(decodedRaw) : decodedRaw;

    // Downscale oversized photos early to prevent 32-bit RAM spikes while keeping digits crisp
    const maxDim = 1600;
    final decoded = (uprightRaw.width > maxDim || uprightRaw.height > maxDim)
        ? (uprightRaw.width >= uprightRaw.height
            ? img.copyResize(uprightRaw, width: maxDim)
            : img.copyResize(uprightRaw, height: maxDim))
        : uprightRaw;

    if (fastMode) {
      final cropped = (decoded.width < 4 || decoded.height < 4)
          ? decoded
          : () {
              final cropX = (selectedArea.left * decoded.width)
                  .round()
                  .clamp(0, decoded.width - 2);
              final cropY = (selectedArea.top * decoded.height)
                  .round()
                  .clamp(0, decoded.height - 2);
              final cropW = (selectedArea.width * decoded.width)
                  .round()
                  .clamp(2, decoded.width - cropX);
              final cropH = (selectedArea.height * decoded.height)
                  .round()
                  .clamp(2, decoded.height - cropY);
              return img.copyCrop(
                decoded,
                x: cropX,
                y: cropY,
                width: cropW,
                height: cropH,
              );
            }();
      final isFull = selectedArea.left <= 0.03 &&
          selectedArea.top <= 0.03 &&
          selectedArea.width >= 0.94 &&
          selectedArea.height >= 0.94;
      final fastCropJpg =
          Uint8List.fromList(img.encodeJpg(cropped, quality: 84));
      final fastFullJpg = isFull
          ? fastCropJpg
          : Uint8List.fromList(img.encodeJpg(decoded, quality: 82));
      return ProcessedScanImage(
        enhancedBytes: fastFullJpg,
        croppedRegionBytes: fastCropJpg,
        ocrPaperBytes: null,
        detectedDocumentBounds: const NormalizedRect(
          left: 0.04,
          top: 0.06,
          width: 0.92,
          height: 0.88,
        ),
        quality: const ImageQualityReport(
          sharpnessScore: 0.8,
          brightnessScore: 0.6,
          skewAngleDegrees: 0.0,
          wasAutoEnhanced: true,
        ),
      );
    }

    // 1. Estimate brightness, sharpness, and whether canvas is dark-background (white text on blue/dark)
    final brightness = _estimateBrightness(decoded);
    final sharpness = _estimateSharpness(decoded);
    final skew = autoDeskew ? _estimateSkewDegrees(decoded) : 0.0;
    final isDarkCanvas = _isDarkBackgroundDocument(decoded);

    var working = decoded;

    // 2. Deskew clear tilt angles (1.5..10 deg); avoid micro-rotations on crisp frames
    if (autoDeskew && skew.abs() >= 1.5 && skew.abs() <= 10.0) {
      working = img.copyRotate(working, angle: -skew);
    }

    // 3. Auto-fix low light gently on light-paper photos; keep dark-canvas UI/tables unclipped
    var enhanced = false;
    if (!isDarkCanvas && autoFixLowLight && brightness < 0.40) {
      working = img.adjustColor(
        working,
        brightness: 1.20,
        contrast: 1.18,
        gamma: 0.85,
      );
      enhanced = true;
    } else if (!isDarkCanvas) {
      working = img.adjustColor(working, contrast: 1.06);
      enhanced = true;
    }

    // 4. Sharpen only genuinely blurry captures so sharp photos avoid ring artifacts
    if (autoSharpen && sharpness < 0.22) {
      working = img.convolution(
        working,
        filter: [
          0, -1, 0,
          -1, 5, -1,
          0, -1, 0,
        ],
      );
      enhanced = true;
    }

    // 5. Auto-detect booklet document boundary via edge energy projection
    final docBounds = _detectDocumentBounds(working);

    // 6. Crop exact selected area for OCR and proof archive
    final cropped = (working.width < 4 || working.height < 4)
        ? working
        : () {
            final cropX = (selectedArea.left * working.width)
                .round()
                .clamp(0, working.width - 2);
            final cropY = (selectedArea.top * working.height)
                .round()
                .clamp(0, working.height - 2);
            final cropW = (selectedArea.width * working.width)
                .round()
                .clamp(2, working.width - cropX);
            final cropH = (selectedArea.height * working.height)
                .round()
                .clamp(2, working.height - cropY);
            return img.copyCrop(
              working,
              x: cropX,
              y: cropY,
              width: cropW,
              height: cropH,
            );
          }();

    final ocrNormalized = _normalizePaperForOcr(cropped);

    final enhancedJpg = Uint8List.fromList(img.encodeJpg(working, quality: 86));
    final croppedJpg = Uint8List.fromList(img.encodeJpg(cropped, quality: 88));
    final ocrPaperJpg =
        Uint8List.fromList(img.encodeJpg(ocrNormalized, quality: 90));

    return ProcessedScanImage(
      enhancedBytes: enhancedJpg,
      croppedRegionBytes: croppedJpg,
      ocrPaperBytes: ocrPaperJpg,
      detectedDocumentBounds: docBounds,
      quality: ImageQualityReport(
        sharpnessScore: sharpness,
        brightnessScore: brightness,
        skewAngleDegrees: skew,
        wasAutoEnhanced: enhanced,
      ),
    );
  }

  static bool _isDarkBackgroundDocument(img.Image src) {
    final w = src.width;
    final h = src.height;
    if (w < 8 || h < 8) return false;
    final stepX = math.max(1, w ~/ 48);
    final stepY = math.max(1, h ~/ 48);
    final samples = <double>[];
    for (var y = 0; y < h; y += stepY) {
      for (var x = 0; x < w; x += stepX) {
        final px = src.getPixel(x, y);
        samples.add(0.299 * px.r + 0.587 * px.g + 0.114 * px.b);
      }
    }
    if (samples.isEmpty) return false;
    samples.sort();
    final medianBg = samples[samples.length ~/ 2];
    final p97 = samples[((samples.length - 1) * 0.97).round()];
    return medianBg < 120.0 && p97 > medianBg + 40.0;
  }

  /// Normalizes uneven shadows and faint pen ink into crisp white-paper
  /// grayscale without breaking thin digit loops (`8`, `9`, `4`, `1`), and
  /// cleanly inverts dark-background / white-text screenshots or reports.
  static img.Image _normalizePaperForOcr(img.Image rawSrc) {
    var src = rawSrc;
    final rawMin = math.min(src.width, src.height);
    final rawMax = math.max(src.width, src.height);
    // Upscale low-resolution screenshots before inverting/normalizing so thin glyphs (`80`, `A`, `O`) stay sharp.
    if (rawMin >= 16 && rawMin < 900 && rawMax < 1500) {
      final scale = (2000 / rawMax).clamp(1.4, 2.5);
      src = img.copyResize(
        src,
        width: (src.width * scale).round(),
        height: (src.height * scale).round(),
        interpolation: img.Interpolation.cubic,
      );
    }
    final w = src.width;
    final h = src.height;
    if (w < 16 || h < 16) return src;

    const targetGrid = 18;
    final gxCount = math.min(targetGrid, math.max(2, w ~/ 16));
    final gyCount = math.min(targetGrid, math.max(2, h ~/ 16));
    final bgGrid = List<double>.filled(gxCount * gyCount, 255.0);
    final allSamples = <double>[];

    for (var gy = 0; gy < gyCount; gy++) {
      final y0 = (gy * h) ~/ gyCount;
      final y1 = ((gy + 1) * h) ~/ gyCount;
      final stepY = math.max(1, (y1 - y0) ~/ 6);
      for (var gx = 0; gx < gxCount; gx++) {
        final x0 = (gx * w) ~/ gxCount;
        final x1 = ((gx + 1) * w) ~/ gxCount;
        final stepX = math.max(1, (x1 - x0) ~/ 6);
        final samples = <double>[];
        for (var y = y0; y < y1; y += stepY) {
          for (var x = x0; x < x1; x += stepX) {
            final p = src.getPixel(x, y);
            final l = 0.299 * p.r + 0.587 * p.g + 0.114 * p.b;
            samples.add(l);
            allSamples.add(l);
          }
        }
        if (samples.isEmpty) continue;
        samples.sort();
        // 88th percentile represents clean local paper brightness even with dense writing.
        final pIdx = ((samples.length - 1) * 0.88).round();
        bgGrid[gy * gxCount + gx] = math.max(52.0, samples[pIdx]);
      }
    }

    // Dark-mode / colored-background UI & reports (light text on dark canvas):
    // invert onto pure white background with dark crisp text.
    if (allSamples.isNotEmpty) {
      allSamples.sort();
      final medianBg = allSamples[allSamples.length ~/ 2];
      final p97 = allSamples[((allSamples.length - 1) * 0.97).round()];
      if (medianBg < 120.0 && p97 > medianBg + 40.0) {
        final darkOut = img.Image(width: w, height: h);
        final bgFloor = medianBg + (p97 - medianBg) * 0.20;
        final span = math.max(28.0, p97 - bgFloor);
        for (var y = 0; y < h; y++) {
          for (var x = 0; x < w; x++) {
            final px = src.getPixel(x, y);
            final luma = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
            if (luma <= bgFloor) {
              darkOut.setPixelRgb(x, y, 255, 255, 255);
            } else {
              final norm = ((luma - bgFloor) / span).clamp(0.0, 1.0);
              final boosted = math.pow(norm, 0.82).toDouble();
              final val = (255.0 * (1.0 - boosted)).round().clamp(0, 255);
              darkOut.setPixelRgb(x, y, val, val, val);
            }
          }
        }
        return darkOut;
      }
    }

    final out = img.Image(width: w, height: h);
    for (var y = 0; y < h; y++) {
      final fy = ((y + 0.5) * gyCount / h - 0.5).clamp(0.0, gyCount - 1.0);
      final gy0 = fy.floor();
      final gy1 = math.min(gyCount - 1, gy0 + 1);
      final ty = fy - gy0;
      for (var x = 0; x < w; x++) {
        final fx = ((x + 0.5) * gxCount / w - 0.5).clamp(0.0, gxCount - 1.0);
        final gx0 = fx.floor();
        final gx1 = math.min(gxCount - 1, gx0 + 1);
        final tx = fx - gx0;

        final b00 = bgGrid[gy0 * gxCount + gx0];
        final b10 = bgGrid[gy0 * gxCount + gx1];
        final b01 = bgGrid[gy1 * gxCount + gx0];
        final b11 = bgGrid[gy1 * gxCount + gx1];
        final top = b00 + (b10 - b00) * tx;
        final bot = b01 + (b11 - b01) * tx;
        final bg = top + (bot - top) * ty;

        final px = src.getPixel(x, y);
        final luma = 0.299 * px.r + 0.587 * px.g + 0.114 * px.b;
        final ratio = (luma / bg).clamp(0.0, 1.0);
        final val = ratio >= 0.87
            ? 255
            : (((ratio - 0.24) / 0.63) * 255.0).round().clamp(0, 255);
        out.setPixelRgb(x, y, val, val, val);
      }
    }
    return out;
  }

  /// Generates a clean synthetic document sample PNG in memory for offline/emulator testing.
  static Uint8List generateSampleDocumentImage({
    String recordKey = 'INV-101',
    String title = 'Office Supplies',
    String valueText = '1250',
  }) {
    final canvas = img.Image(width: 800, height: 1000);
    img.fill(canvas, color: img.ColorRgb8(248, 249, 252));
    img.drawRect(
      canvas,
      x1: 40,
      y1: 40,
      x2: 760,
      y2: 960,
      color: img.ColorRgb8(30, 58, 138),
      thickness: 4,
    );
    img.drawRect(
      canvas,
      x1: 80,
      y1: 240,
      x2: 720,
      y2: 680,
      color: img.ColorRgb8(15, 23, 42),
      thickness: 3,
    );
    img.drawString(
      canvas,
      'ID: $recordKey',
      font: img.arial24,
      x: 110,
      y: 280,
      color: img.ColorRgb8(15, 23, 42),
    );
    img.drawString(
      canvas,
      'Item: $title',
      font: img.arial24,
      x: 110,
      y: 350,
      color: img.ColorRgb8(15, 23, 42),
    );
    img.drawString(
      canvas,
      'Amount: $valueText',
      font: img.arial48,
      x: 110,
      y: 440,
      color: img.ColorRgb8(15, 23, 42),
    );
    return Uint8List.fromList(img.encodePng(canvas));
  }

  /// Saves cropped proof image on-device (AES-256 encrypted `.enc` + optional preview).
  Future<String> saveProofImage({
    required Uint8List croppedBytes,
    required String sessionId,
    required String recordKey,
    bool encryptProof = true,
  }) async {
    final dir = await getApplicationDocumentsDirectory();
    final proofDir = Directory(p.join(dir.path, 'proofs', sessionId));
    if (!await proofDir.exists()) {
      await proofDir.create(recursive: true);
    }
    final safeKey = recordKey.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    final stamp = DateTime.now().millisecondsSinceEpoch;

    if (encryptProof) {
      final cipherBytes = await _securityService.encryptBytes(croppedBytes);
      final file = File(p.join(proofDir.path, '${safeKey}_$stamp.jpg.enc'));
      await file.writeAsBytes(cipherBytes, flush: true);
      return file.path;
    } else {
      final file = File(p.join(proofDir.path, '${safeKey}_$stamp.jpg'));
      await file.writeAsBytes(croppedBytes, flush: true);
      return file.path;
    }
  }

  /// Loads and decrypts an encrypted proof image for preview in Files/Search.
  Future<Uint8List?> loadProofImage(String path) async {
    if (path.isEmpty) return null;
    final file = File(path);
    if (!await file.exists()) return null;
    final raw = await file.readAsBytes();
    if (path.endsWith('.enc')) {
      return _securityService.decryptBytes(raw);
    }
    return raw;
  }

  static double _estimateBrightness(img.Image image) {
    final stepX = math.max(1, image.width ~/ 32);
    final stepY = math.max(1, image.height ~/ 32);
    var totalLuma = 0.0;
    var count = 0;
    for (var y = 0; y < image.height; y += stepY) {
      for (var x = 0; x < image.width; x += stepX) {
        final pixel = image.getPixel(x, y);
        totalLuma += (0.299 * pixel.r + 0.587 * pixel.g + 0.114 * pixel.b) / 255.0;
        count++;
      }
    }
    return count == 0 ? 0.5 : (totalLuma / count).clamp(0.0, 1.0);
  }

  static double _estimateSharpness(img.Image image) {
    final stepX = math.max(2, image.width ~/ 48);
    final stepY = math.max(2, image.height ~/ 48);
    var gradSum = 0.0;
    var count = 0;
    for (var y = stepY; y < image.height - stepY; y += stepY) {
      for (var x = stepX; x < image.width - stepX; x += stepX) {
        final c = image.getPixel(x, y).luminanceNormalized;
        final rx = image.getPixel(x + 1, y).luminanceNormalized;
        final dy = image.getPixel(x, y + 1).luminanceNormalized;
        gradSum += (c - rx).abs() + (c - dy).abs();
        count++;
      }
    }
    if (count == 0) return 0.5;
    return ((gradSum / count) * 6.0).clamp(0.0, 1.0);
  }

  static double _estimateSkewDegrees(img.Image image) {
    // Lightweight gradient orientation histogram across sampled edge pixels
    final stepX = math.max(2, image.width ~/ 40);
    final stepY = math.max(2, image.height ~/ 40);
    var angleAccum = 0.0;
    var weightSum = 0.0;
    for (var y = 2; y < image.height - 2; y += stepY) {
      for (var x = 2; x < image.width - 2; x += stepX) {
        final gx = image.getPixel(x + 1, y).luminanceNormalized -
            image.getPixel(x - 1, y).luminanceNormalized;
        final gy = image.getPixel(x, y + 1).luminanceNormalized -
            image.getPixel(x, y - 1).luminanceNormalized;
        final mag = math.sqrt(gx * gx + gy * gy);
        if (mag > 0.18) {
          var deg = math.atan2(gy, gx) * 180 / math.pi;
          // Normalize near horizontal/vertical lines (-15..+15 deg)
          deg = ((deg + 45) % 90) - 45;
          if (deg.abs() <= 15) {
            angleAccum += deg * mag;
            weightSum += mag;
          }
        }
      }
    }
    return weightSum == 0 ? 0.0 : (angleAccum / weightSum).clamp(-15.0, 15.0);
  }

  static NormalizedRect _detectDocumentBounds(img.Image image) {
    // Project edge density to estimate inner paper boundary
    final w = image.width;
    final h = image.height;
    var minX = w;
    var maxX = 0;
    var minY = h;
    var maxY = 0;
    final stepX = math.max(2, w ~/ 64);
    final stepY = math.max(2, h ~/ 64);
    for (var y = stepY; y < h - stepY; y += stepY) {
      for (var x = stepX; x < w - stepX; x += stepX) {
        final diff = (image.getPixel(x, y).luminanceNormalized -
                image.getPixel(x - stepX, y).luminanceNormalized)
            .abs();
        if (diff > 0.14) {
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    if (maxX <= minX || maxY <= minY) {
      return const NormalizedRect(left: 0.05, top: 0.08, width: 0.90, height: 0.84);
    }
    return NormalizedRect(
      left: (minX / w).clamp(0.02, 0.4),
      top: (minY / h).clamp(0.02, 0.4),
      width: ((maxX - minX) / w).clamp(0.3, 0.96),
      height: ((maxY - minY) / h).clamp(0.3, 0.96),
    );
  }
}
