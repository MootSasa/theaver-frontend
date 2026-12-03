import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../utils/image_utils.dart';
import 'profile_instant_cache.dart';
import 'profile_theme_provider.dart';

/// Cached visual metrics extracted in a single lightweight pass over a 32x32
/// thumbnail of a profile avatar photo.
@immutable
class AvatarVisualMetrics {
  /// Average Rec.709 luminance of the top 20% strip (0.0..1.0), used for
  /// status bar icon and header button brightness when the avatar is expanded.
  final double topLuminance;

  /// Average Rec.709 luminance of the bottom 35% strip (0.0..1.0), used to
  /// calibrate the protective dark contrast scrim behind the profile name.
  final double bottomLuminance;

  /// Rich, deep dominant color derived from the photo for Dark theme (`L ≈ 0.16..0.23`).
  final Color solidDark;

  /// Two-stop harmonious vertical gradient derived from the photo for Dark theme.
  final List<Color> gradientDark;

  /// Rich, slightly brighter dominant color derived from the photo for Light theme (`L ≈ 0.25..0.34`).
  /// Always stays deep enough for crisp white text/icons (no washed-out bleaching).
  final Color solidLight;

  /// Two-stop harmonious vertical gradient derived from the photo for Light theme.
  final List<Color> gradientLight;

  const AvatarVisualMetrics({
    required this.topLuminance,
    required this.bottomLuminance,
    required this.solidDark,
    required this.gradientDark,
    required this.solidLight,
    required this.gradientLight,
  });

  /// Builds a concrete [ProfileColorPreset] matching the current [isDark] theme
  /// and [isGradient] style (`auto_photo` vs `auto_photo_grad`).
  ///
  /// Both Dark and Light variants produce a rich colored backdrop with white
  /// foreground text/icons (matching the 16 designer [ProfileColorPresets]),
  /// with only a subtle depth shift between themes.
  ProfileColorPreset toResolvedPreset({
    required bool isGradient,
    required bool isDark,
  }) {
    final Color base = isDark ? solidDark : solidLight;
    final List<Color> grad = isDark ? gradientDark : gradientLight;
    final HSLColor hsl = HSLColor.fromColor(base);

    final Color ringColor = hsl
        .withLightness(isDark ? 0.62 : 0.68)
        .withSaturation((hsl.saturation + 0.14).clamp(0.0, 0.72))
        .toColor();

    final Color statusColor =
        Color.alphaBlend(Colors.white.withValues(alpha: 0.78), base);

    return ProfileColorPreset(
      id: isGradient
          ? ProfileColorPresets.autoPhotoGradId
          : ProfileColorPresets.autoPhotoId,
      nameKey: isGradient
          ? 'profile_color_auto_photo_grad'
          : 'profile_color_auto_photo',
      backgroundColor: isGradient ? grad.first : base,
      gradientColors: isGradient ? grad : null,
      ringColor: ringColor,
      statusColor: statusColor,
      isPhotoAdaptive: true,
    );
  }

  /// Extracts [AvatarVisualMetrics] deterministically from raw RGBA8888 pixels
  /// using 24-bin hue clustering (~65% weight to the lower half, ~35% to the
  /// upper/center region) so opposing hues never average out into grey mud.
  factory AvatarVisualMetrics.fromRgbaBytes(
    Uint8List rgba,
    int width,
    int height,
  ) {
    if (width <= 0 || height <= 0 || rgba.length < 4) {
      return const AvatarVisualMetrics(
        topLuminance: 0.5,
        bottomLuminance: 0.5,
        solidDark: Color(0xFF1F2D3A),
        gradientDark: <Color>[Color(0xFF2B3F52), Color(0xFF16212B)],
        solidLight: Color(0xFF2F4459),
        gradientLight: <Color>[Color(0xFF3D5973), Color(0xFF233547)],
      );
    }

    const int kBins = 24;
    final Float64List primaryScore = Float64List(kBins);
    final Float64List primaryR = Float64List(kBins);
    final Float64List primaryG = Float64List(kBins);
    final Float64List primaryB = Float64List(kBins);

    final Float64List upperScore = Float64List(kBins);
    final Float64List upperR = Float64List(kBins);
    final Float64List upperG = Float64List(kBins);
    final Float64List upperB = Float64List(kBins);

    final int topEnd = (height * 0.20).clamp(1, height).toInt();
    final int lowerHalfStart = (height * 0.45).clamp(0, height - 1).toInt();
    final int bottomStart = (height * 0.65).clamp(0, height - 1).toInt();
    final int upperAccentStart = (height * 0.10).clamp(0, height - 1).toInt();
    final int upperAccentEnd = (height * 0.60).clamp(1, height).toInt();

    double topLumSum = 0.0;
    int topCount = 0;

    double bottomLumSum = 0.0;
    int bottomCount = 0;

    int opaquePixels = 0;
    int chromaticPixels = 0;
    double neutralR = 0.0, neutralG = 0.0, neutralB = 0.0, neutralW = 0.0;

    for (int y = 0; y < height; y++) {
      final bool isTop = y < topEnd;
      final bool isBottom = y >= bottomStart;
      final bool isLowerHalf = y >= lowerHalfStart;
      final bool isUpperAccent = y >= upperAccentStart && y < upperAccentEnd;
      // ~65% weight for lower half (seamless hero transition), ~35% for upper half.
      final double zoneWeight = isLowerHalf ? 1.85 : 1.0;

      for (int x = 0; x < width; x++) {
        final int offset = (y * width + x) * 4;
        if (offset + 3 >= rgba.length) continue;

        final int r = rgba[offset];
        final int g = rgba[offset + 1];
        final int b = rgba[offset + 2];
        final int a = rgba[offset + 3];

        final double lum = (0.2126 * r + 0.7152 * g + 0.0722 * b) / 255.0;

        if (isTop && (x % 2 == 0)) {
          topLumSum += lum;
          topCount++;
        }

        if (a < 24) continue;
        opaquePixels++;

        if (isBottom) {
          bottomLumSum += lum;
          bottomCount++;
        }

        neutralR += r * zoneWeight;
        neutralG += g * zoneWeight;
        neutralB += b * zoneWeight;
        neutralW += zoneWeight;

        // Fast inline RGB -> HSL (zero object allocation per pixel).
        final double rf = r / 255.0;
        final double gf = g / 255.0;
        final double bf = b / 255.0;
        final double maxC = math.max(rf, math.max(gf, bf));
        final double minC = math.min(rf, math.min(gf, bf));
        final double delta = maxC - minC;
        final double l = (maxC + minC) * 0.5;

        // Ignore clipped pure black/white and near-achromatic noise.
        if (delta < 0.04 || l < 0.05 || l > 0.94) continue;

        final double s =
            delta / (1.0 - (2.0 * l - 1.0).abs()).clamp(0.0001, 1.0);
        if (s < 0.12) continue;

        chromaticPixels++;

        double h;
        if (maxC == rf) {
          h = ((gf - bf) / delta) % 6.0;
        } else if (maxC == gf) {
          h = ((bf - rf) / delta) + 2.0;
        } else {
          h = ((rf - gf) / delta) + 4.0;
        }
        h *= 60.0;
        if (h < 0.0) h += 360.0;

        final int bin = ((h / 15.0).floor()) % kBins;
        // Favor clean, moderately-to-strongly chromatic midtones over muddy lows.
        final double lFactor = (1.0 - (l - 0.48).abs() * 0.95).clamp(0.20, 1.0);
        final double w = zoneWeight * (0.20 + s * s * 2.4) * lFactor;

        primaryScore[bin] += w;
        primaryR[bin] += r * w;
        primaryG[bin] += g * w;
        primaryB[bin] += b * w;

        if (isUpperAccent) {
          final double uw = (0.20 + s * s * 2.4) * lFactor;
          upperScore[bin] += uw;
          upperR[bin] += r * uw;
          upperG[bin] += g * uw;
          upperB[bin] += b * uw;
        }
      }
    }

    final double topLum = topCount > 0 ? (topLumSum / topCount) : 0.5;
    final double bottomLum =
        bottomCount > 0 ? (bottomLumSum / bottomCount) : topLum;

    final Color neutralFallback = neutralW > 0.001
        ? Color.fromARGB(
            255,
            (neutralR / neutralW).round().clamp(0, 255),
            (neutralG / neutralW).round().clamp(0, 255),
            (neutralB / neutralW).round().clamp(0, 255),
          )
        : const Color(0xFF283440);

    final bool isChromaticPhoto =
        opaquePixels > 0 && (chromaticPixels / opaquePixels) >= 0.06;

    final Color primaryRaw = isChromaticPhoto
        ? (_pickClusterColor(primaryScore, primaryR, primaryG, primaryB) ??
            neutralFallback)
        : neutralFallback;

    final Color upperCandidate = isChromaticPhoto
        ? (_pickClusterColor(upperScore, upperR, upperG, upperB) ?? primaryRaw)
        : neutralFallback;

    // Keep 2-stop gradient stops harmonious (avoid jarring opposite-hue clashes).
    final Color harmoniousUpper = _harmonizeGradientTop(primaryRaw, upperCandidate);

    return AvatarVisualMetrics(
      topLuminance: topLum.clamp(0.0, 1.0),
      bottomLuminance: bottomLum.clamp(0.0, 1.0),
      solidDark: _normalizeDarkSolid(primaryRaw, isChromatic: isChromaticPhoto),
      gradientDark: <Color>[
        _normalizeDarkGradientTop(harmoniousUpper, isChromatic: isChromaticPhoto),
        _normalizeDarkGradientBottom(primaryRaw, isChromatic: isChromaticPhoto),
      ],
      solidLight: _normalizeLightSolid(primaryRaw, isChromatic: isChromaticPhoto),
      gradientLight: <Color>[
        _normalizeLightGradientTop(harmoniousUpper, isChromatic: isChromaticPhoto),
        _normalizeLightGradientBottom(primaryRaw, isChromatic: isChromaticPhoto),
      ],
    );
  }

  /// Picks the highest-scoring hue cluster (with 3-bin circular smoothing so
  /// hues straddling a 15° boundary never split votes) and returns the weighted
  /// RGB mean strictly within that cluster.
  static Color? _pickClusterColor(
    Float64List scores,
    Float64List sumR,
    Float64List sumG,
    Float64List sumB,
  ) {
    final int n = scores.length;
    int bestBin = -1;
    double bestSmoothed = 0.0;

    for (int i = 0; i < n; i++) {
      final int prev = (i - 1 + n) % n;
      final int next = (i + 1) % n;
      final double smoothed =
          scores[prev] * 0.25 + scores[i] * 0.50 + scores[next] * 0.25;
      if (smoothed > bestSmoothed) {
        bestSmoothed = smoothed;
        bestBin = i;
      }
    }

    if (bestBin < 0 || bestSmoothed <= 0.0001) return null;

    final int prev = (bestBin - 1 + n) % n;
    final int next = (bestBin + 1) % n;
    final double totalW =
        scores[prev] * 0.5 + scores[bestBin] + scores[next] * 0.5;
    if (totalW <= 0.0001) return null;

    final double r = (sumR[prev] * 0.5 + sumR[bestBin] + sumR[next] * 0.5) / totalW;
    final double g = (sumG[prev] * 0.5 + sumG[bestBin] + sumG[next] * 0.5) / totalW;
    final double b = (sumB[prev] * 0.5 + sumB[bestBin] + sumB[next] * 0.5) / totalW;

    return Color.fromARGB(
      255,
      r.round().clamp(0, 255),
      g.round().clamp(0, 255),
      b.round().clamp(0, 255),
    );
  }

  /// Harmonizes the top gradient accent with the bottom primary hue so the
  /// vertical gradient stays rich and analogous rather than clashing.
  static Color _harmonizeGradientTop(Color primary, Color upper) {
    final HSLColor pHsl = HSLColor.fromColor(primary);
    final HSLColor uHsl = HSLColor.fromColor(upper);
    double hueDiff = uHsl.hue - pHsl.hue;
    while (hueDiff > 180.0) {
      hueDiff -= 360.0;
    }
    while (hueDiff < -180.0) {
      hueDiff += 360.0;
    }
    // Cap hue swing at ±42° for an analogous, designer-grade gradient.
    final double clampedShift = hueDiff.clamp(-42.0, 42.0) * 0.72;
    final double targetHue = (pHsl.hue + clampedShift + 360.0) % 360.0;
    final double targetSat = (pHsl.saturation * 0.5 + uHsl.saturation * 0.5)
        .clamp(0.0, 1.0);
    final double targetLight = (pHsl.lightness * 0.5 + uHsl.lightness * 0.5)
        .clamp(0.0, 1.0);
    return HSLColor.fromAHSL(1.0, targetHue, targetSat, targetLight).toColor();
  }

  static Color _normalizeDarkSolid(Color raw, {required bool isChromatic}) {
    final HSLColor hsl = HSLColor.fromColor(raw);
    if (!isChromatic || hsl.saturation < 0.08) {
      return hsl
          .withSaturation((hsl.saturation * 0.50).clamp(0.0, 0.06))
          .withLightness((0.15 + hsl.lightness * 0.05).clamp(0.15, 0.20))
          .toColor();
    }
    return hsl
        .withSaturation((hsl.saturation * 0.76).clamp(0.24, 0.54))
        .withLightness((0.16 + hsl.lightness * 0.07).clamp(0.16, 0.23))
        .toColor();
  }

  static Color _normalizeDarkGradientTop(Color raw, {required bool isChromatic}) {
    final HSLColor hsl = HSLColor.fromColor(raw);
    if (!isChromatic || hsl.saturation < 0.08) {
      return hsl
          .withSaturation((hsl.saturation * 0.55).clamp(0.0, 0.07))
          .withLightness((0.22 + hsl.lightness * 0.06).clamp(0.22, 0.28))
          .toColor();
    }
    return hsl
        .withSaturation((hsl.saturation * 0.80).clamp(0.26, 0.58))
        .withLightness((0.22 + hsl.lightness * 0.08).clamp(0.22, 0.30))
        .toColor();
  }

  static Color _normalizeDarkGradientBottom(
    Color raw, {
    required bool isChromatic,
  }) {
    final HSLColor hsl = HSLColor.fromColor(raw);
    if (!isChromatic || hsl.saturation < 0.08) {
      return hsl
          .withSaturation((hsl.saturation * 0.45).clamp(0.0, 0.05))
          .withLightness((0.11 + hsl.lightness * 0.05).clamp(0.11, 0.16))
          .toColor();
    }
    return hsl
        .withSaturation((hsl.saturation * 0.72).clamp(0.22, 0.50))
        .withLightness((0.12 + hsl.lightness * 0.06).clamp(0.12, 0.18))
        .toColor();
  }

  static Color _normalizeLightSolid(Color raw, {required bool isChromatic}) {
    final HSLColor hsl = HSLColor.fromColor(raw);
    if (!isChromatic || hsl.saturation < 0.08) {
      return hsl
          .withSaturation((hsl.saturation * 0.50).clamp(0.0, 0.06))
          .withLightness((0.26 + hsl.lightness * 0.07).clamp(0.26, 0.33))
          .toColor();
    }
    return hsl
        .withSaturation((hsl.saturation * 0.82).clamp(0.28, 0.58))
        .withLightness((0.25 + hsl.lightness * 0.09).clamp(0.25, 0.34))
        .toColor();
  }

  static Color _normalizeLightGradientTop(
    Color raw, {
    required bool isChromatic,
  }) {
    final HSLColor hsl = HSLColor.fromColor(raw);
    if (!isChromatic || hsl.saturation < 0.08) {
      return hsl
          .withSaturation((hsl.saturation * 0.55).clamp(0.0, 0.07))
          .withLightness((0.32 + hsl.lightness * 0.07).clamp(0.32, 0.39))
          .toColor();
    }
    return hsl
        .withSaturation((hsl.saturation * 0.85).clamp(0.30, 0.60))
        .withLightness((0.31 + hsl.lightness * 0.09).clamp(0.31, 0.40))
        .toColor();
  }

  static Color _normalizeLightGradientBottom(
    Color raw, {
    required bool isChromatic,
  }) {
    final HSLColor hsl = HSLColor.fromColor(raw);
    if (!isChromatic || hsl.saturation < 0.08) {
      return hsl
          .withSaturation((hsl.saturation * 0.45).clamp(0.0, 0.05))
          .withLightness((0.20 + hsl.lightness * 0.06).clamp(0.20, 0.26))
          .toColor();
    }
    return hsl
        .withSaturation((hsl.saturation * 0.78).clamp(0.26, 0.54))
        .withLightness((0.20 + hsl.lightness * 0.08).clamp(0.20, 0.28))
        .toColor();
  }
}

/// Fast, cached 32x32 image analyzer for profile avatars.
class AvatarColorExtractor {
  AvatarColorExtractor._();

  static final Map<String, Future<AvatarVisualMetrics?>> _inFlight =
      <String, Future<AvatarVisualMetrics?>>{};

  /// Synchronously returns cached metrics if available.
  static AvatarVisualMetrics? getCachedSync(String? cacheKey) {
    if (cacheKey == null || cacheKey.isEmpty) return null;
    return ProfileInstantCache.instance.getAvatarMetricsSync(cacheKey);
  }

  /// Extracts (or retrieves from cache) [AvatarVisualMetrics] from [provider]
  /// by scaling down to 32x32 (~4 KB) before a single `toByteData` readback.
  static Future<AvatarVisualMetrics?> extract(
    ImageProvider provider, {
    String? cacheKey,
  }) {
    if (cacheKey != null && cacheKey.isNotEmpty) {
      final cached = ProfileInstantCache.instance.getAvatarMetricsSync(cacheKey);
      if (cached != null) return SynchronousFuture<AvatarVisualMetrics?>(cached);

      final existing = _inFlight[cacheKey];
      if (existing != null) return existing;
    }

    final future = _extractInternal(provider, cacheKey: cacheKey);
    if (cacheKey != null && cacheKey.isNotEmpty) {
      _inFlight[cacheKey] = future;
      future.whenComplete(() => _inFlight.remove(cacheKey));
    }
    return future;
  }

  static ImageProvider _toThumbnailProvider(ImageProvider provider) {
    // Unwrap any outer ResizeImage (e.g. from avatarImageProvider's default
    // 200x200 resize) because Flutter asserts in debug mode if a ResizeImage is
    // nested inside another ResizeImage.
    ImageProvider base = provider;
    while (base is ResizeImage) {
      base = base.imageProvider;
    }
    if (base is AvatarSubregionImageProvider) {
      return AvatarSubregionImageProvider(
        baseProvider: base.baseProvider,
        crop: base.crop,
        targetDimension: 32,
      );
    }
    return ResizeImage(
      base,
      width: 32,
      height: 32,
      policy: ResizeImagePolicy.fit,
    );
  }

  static Future<AvatarVisualMetrics?> _extractInternal(
    ImageProvider provider, {
    String? cacheKey,
  }) async {
    try {
      final ImageProvider thumbProvider = _toThumbnailProvider(provider);
      final ImageStream stream =
          thumbProvider.resolve(const ImageConfiguration());
      final Completer<ui.Image> completer = Completer<ui.Image>();
      late final ImageStreamListener listener;
      listener = ImageStreamListener(
        (ImageInfo info, bool _) {
          if (!completer.isCompleted) {
            completer.complete(info.image);
          }
          stream.removeListener(listener);
        },
        onError: (dynamic error, _) {
          if (!completer.isCompleted) {
            completer.completeError(error ?? StateError('Image load failed'));
          }
          stream.removeListener(listener);
        },
      );
      stream.addListener(listener);

      final ui.Image image = await completer.future;
      final ByteData? byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return null;

      final Uint8List bytes = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      final metrics =
          AvatarVisualMetrics.fromRgbaBytes(bytes, image.width, image.height);
      if (cacheKey != null && cacheKey.isNotEmpty) {
        ProfileInstantCache.instance.setAvatarMetrics(cacheKey, metrics);
      }
      return metrics;
    } catch (e) {
      debugPrint('[AvatarColorExtractor] Failed ($cacheKey): $e');
      return null;
    }
  }
}
