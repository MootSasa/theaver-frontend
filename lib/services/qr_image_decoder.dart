import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:zxing2/qrcode.dart';

/// Pure-Dart QR decoder from arbitrary PNG/JPEG/WebP image bytes.
///
/// Works on every Flutter target (Android, iOS, macOS, Windows, Linux, Web)
/// using Flutter's built-in image codec (`dart:ui`) and `package:zxing2`,
/// without requiring platform-native camera plugins.
class QrImageDecoder {
  static const int _maxDecodeDimension = 1400;

  /// Decodes the first QR code found inside compressed image [bytes].
  /// Returns `null` when the image cannot be decoded or contains no QR code.
  static Future<String?> decodeFromBytes(Uint8List bytes) async {
    if (bytes.isEmpty) return null;

    ui.Codec? probeCodec;
    ui.Image? image;
    try {
      // First pass to read intrinsic dimensions so giant photos can be downscaled.
      probeCodec = await ui.instantiateImageCodec(bytes);
      final probeFrame = await probeCodec.getNextFrame();
      final srcW = probeFrame.image.width;
      final srcH = probeFrame.image.height;

      if (srcW > _maxDecodeDimension || srcH > _maxDecodeDimension) {
        probeFrame.image.dispose();
        probeCodec.dispose();
        probeCodec = null;
        final scale = _maxDecodeDimension / (srcW > srcH ? srcW : srcH);
        final targetW = (srcW * scale).round().clamp(1, _maxDecodeDimension);
        final targetH = (srcH * scale).round().clamp(1, _maxDecodeDimension);
        final resizedCodec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: targetW,
          targetHeight: targetH,
        );
        try {
          image = (await resizedCodec.getNextFrame()).image;
        } finally {
          resizedCodec.dispose();
        }
      } else {
        image = probeFrame.image;
      }

      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) return null;

      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final width = image.width;
      final height = image.height;

      return await compute(
        _decodeRgbaIsolate,
        _RgbaDecodePayload(rgba: rgba, width: width, height: height),
      );
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      probeCodec?.dispose();
    }
  }

  /// Reads image bytes from [path] on IO platforms and decodes a QR code from it.
  static Future<String?> decodeFromFilePath(String path) async {
    if (kIsWeb || path.trim().isEmpty) return null;
    try {
      final file = File(path);
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      return decodeFromBytes(bytes);
    } catch (_) {
      return null;
    }
  }

  /// Synchronous pure-Dart decoder for raw RGBA pixel buffers (useful in tests).
  static String? decodeFromRgba(Uint8List rgba, int width, int height) {
    return _decodeRgbaIsolate(
      _RgbaDecodePayload(rgba: rgba, width: width, height: height),
    );
  }
}

class _RgbaDecodePayload {
  final Uint8List rgba;
  final int width;
  final int height;

  const _RgbaDecodePayload({
    required this.rgba,
    required this.width,
    required this.height,
  });
}

String? _decodeRgbaIsolate(_RgbaDecodePayload payload) {
  final width = payload.width;
  final height = payload.height;
  final rgba = payload.rgba;
  final pixelCount = width * height;
  if (width <= 0 || height <= 0 || rgba.length < pixelCount * 4) {
    return null;
  }

  // Convert RGBA to ARGB Int32List expected by zxing2's RGBLuminanceSource,
  // compositing semi-transparent pixels over white so transparent QR PNGs work.
  final argb = Int32List(pixelCount);
  for (int i = 0, byteIdx = 0; i < pixelCount; i++, byteIdx += 4) {
    final r = rgba[byteIdx];
    final g = rgba[byteIdx + 1];
    final b = rgba[byteIdx + 2];
    final a = rgba[byteIdx + 3];
    if (a == 255) {
      argb[i] = 0xFF000000 | (r << 16) | (g << 8) | b;
    } else if (a == 0) {
      argb[i] = 0xFFFFFFFF;
    } else {
      final invA = 255 - a;
      final cr = (r * a + 255 * invA) ~/ 255;
      final cg = (g * a + 255 * invA) ~/ 255;
      final cb = (b * a + 255 * invA) ~/ 255;
      argb[i] = 0xFF000000 | (cr << 16) | (cg << 8) | cb;
    }
  }

  final hints = DecodeHints()
    ..put(DecodeHintType.tryHarder)
    ..put(DecodeHintType.possibleFormats, [BarcodeFormat.qrCode]);

  final source = RGBLuminanceSource(width, height, argb);
  final reader = QRCodeReader();

  final candidates = <Binarizer>[
    HybridBinarizer(source),
    GlobalHistogramBinarizer(source),
    HybridBinarizer(InvertedLuminanceSource(source)),
    GlobalHistogramBinarizer(InvertedLuminanceSource(source)),
  ];

  for (final binarizer in candidates) {
    try {
      final result = reader.decode(BinaryBitmap(binarizer), hints: hints);
      final text = result.text.trim();
      if (text.isNotEmpty) return text;
    } catch (_) {
      // Try next binarizer strategy
    }
  }
  return null;
}
