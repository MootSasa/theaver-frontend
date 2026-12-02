import 'package:flutter/foundation.dart';

/// Rendering quality profile for `theav_blur` Impeller shader passes.
enum BlurQuality {
  /// Always uses the single-pass Vogel-spiral + Interleaved Gradient Noise
  /// shader (zero intermediate textures, lowest memory bandwidth).
  fast,

  /// Automatically chooses 1-pass Vogel+IGN for smaller radii (`<= threshold`)
  /// and 2-pass separable H+V Gaussian for large smooth radii (`> threshold`).
  balanced,

  /// Always uses the 2-pass separable H+V Gaussian pipeline (smooth, zero
  /// frost grain at any sigma, +1 intermediate pass texture).
  smooth,
}

/// Package-wide runtime configuration for `theav_blur`.
///
/// Sync [enabled] with the application's power-saving policy (e.g.
/// `PowerSavingProvider.allowBlur`) so all blur surfaces gracefully degrade
/// to gradient/matte fallbacks without allocating backdrop passes.
class BlurConfig {
  BlurConfig._();

  static bool _enabled = true;
  static BlurQuality _quality = BlurQuality.balanced;
  static double _balancedTwoPassThreshold = 12.0;

  /// Notifies listening blur widgets when global settings change.
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  /// Global master switch. When `false`, every backdrop and widget blur
  /// degrades to its zero-cost fallback (scrim / matte / opaque spoiler cover).
  static bool get enabled => _enabled;
  static set enabled(bool value) {
    if (_enabled == value) return;
    _enabled = value;
    revision.value++;
  }

  /// Default quality tier used when a widget leaves its own `quality` null.
  static BlurQuality get quality => _quality;
  static set quality(BlurQuality value) {
    if (_quality == value) return;
    _quality = value;
    revision.value++;
  }

  /// Logical sigma threshold above which [BlurQuality.balanced] promotes a
  /// blur pass from 1-pass Vogel+IGN to 2-pass separable H+V Gaussian.
  static double get balancedTwoPassThreshold => _balancedTwoPassThreshold;
  static set balancedTwoPassThreshold(double value) {
    final clamped = value.clamp(0.0, 100.0);
    if (_balancedTwoPassThreshold == clamped) return;
    _balancedTwoPassThreshold = clamped;
    revision.value++;
  }

  /// Resolves whether a blur of [effectiveSigma] (in logical pixels) should
  /// run the 2-pass separable Gaussian pipeline or the 1-pass Vogel+IGN shader.
  static bool shouldUseTwoPass({
    required double effectiveSigma,
    BlurQuality? overrideQuality,
    bool preferSinglePassForEdge = false,
  }) {
    final BlurQuality resolved = overrideQuality ?? _quality;
    switch (resolved) {
      case BlurQuality.fast:
        return false;
      case BlurQuality.smooth:
        return effectiveSigma >= 0.5;
      case BlurQuality.balanced:
        final double threshold = preferSinglePassForEdge
            ? _balancedTwoPassThreshold + 2.0
            : _balancedTwoPassThreshold;
        return effectiveSigma > threshold;
    }
  }

  /// Recommended tap budget for the 1-pass Vogel+IGN shader.
  static double maxTapsFor(BlurQuality? overrideQuality) {
    final BlurQuality resolved = overrideQuality ?? _quality;
    switch (resolved) {
      case BlurQuality.fast:
        return 12.0;
      case BlurQuality.balanced:
        return 16.0;
      case BlurQuality.smooth:
        return 20.0;
    }
  }

  /// Resets global configuration to defaults (intended for tests).
  @visibleForTesting
  static void resetForTest() {
    _enabled = true;
    _quality = BlurQuality.balanced;
    _balancedTwoPassThreshold = 12.0;
    revision.value++;
  }
}
