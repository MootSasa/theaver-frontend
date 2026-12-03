import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// Shared asset cache and preloader for `theav_blur` fragment programs.
///
/// Call `await BlurShaders.ensureLoaded();` during app startup (e.g. inside
/// `main()` alongside `LiquidGlassShaders.ensureLoaded()`) so the first frame
/// renders shader blurs synchronously without a fallback flicker.
class BlurShaders {
  BlurShaders._();

  static const String _kOnePassAsset =
      'lib/assets/shaders/blur_progressive_1pass.frag';
  static const String _kSeparableHAsset =
      'lib/assets/shaders/blur_separable_h.frag';
  static const String _kSeparableVAsset =
      'lib/assets/shaders/blur_separable_v.frag';
  static const String _kImageEdgeAsset =
      'lib/assets/shaders/blur_image_edge.frag';

  static ui.FragmentProgram? _onePassProgram;
  static ui.FragmentProgram? _separableHProgram;
  static ui.FragmentProgram? _separableVProgram;
  static ui.FragmentProgram? _imageEdgeProgram;

  static Future<void>? _inFlight;
  static final ValueNotifier<int> loadRevision = ValueNotifier<int>(0);

  /// Override hook for unit/widget tests to simulate Impeller vs Skia/Web.
  @visibleForTesting
  static bool? debugBackdropShaderSupportOverride;

  /// Override hook for unit/widget tests to toggle Skia/Web direct widget
  /// shader capture (`TheavSkiaWidgetBlurLayer`).
  @visibleForTesting
  static bool? debugWidgetShaderSupportOverride;

  static bool _runtimeWidgetShaderCaptureOk = true;

  /// Whether the running engine supports `ui.ImageFilter.shader` (Impeller).
  static bool get supportsBackdropShader =>
      debugBackdropShaderSupportOverride ??
      ui.ImageFilter.isShaderFilterSupported;

  /// Whether direct widget shader passes (`WidgetEdgeBlur`,
  /// `RadialProgressiveBlur(blurChildDirectly: true)`) are supported on this
  /// engine: via `ImageFilter.shader` on Impeller, or via offscreen
  /// `Scene.toImageSync` + `Paint.shader` on Skia (Windows/Linux) and Web
  /// (CanvasKit/Skwasm).
  static bool get supportsWidgetShader =>
      debugWidgetShaderSupportOverride ??
      (supportsBackdropShader || _runtimeWidgetShaderCaptureOk);

  /// Records a runtime capture failure (e.g. broken WebGL context) so Skia/Web
  /// widget blur cleanly degrades to its zero-shader fallback without repeating
  /// exceptions every frame.
  @internal
  static void markWidgetShaderCaptureUnsupported() {
    if (!_runtimeWidgetShaderCaptureOk) return;
    _runtimeWidgetShaderCaptureOk = false;
    loadRevision.value++;
  }

  /// Resets test/runtime overrides (intended for unit/widget tests).
  @visibleForTesting
  static void resetSupportOverridesForTest() {
    debugBackdropShaderSupportOverride = null;
    debugWidgetShaderSupportOverride = null;
    _runtimeWidgetShaderCaptureOk = true;
  }

  /// Whether all shader programs have finished loading.
  static bool get isLoaded =>
      _onePassProgram != null &&
      _separableHProgram != null &&
      _separableVProgram != null &&
      _imageEdgeProgram != null;

  /// Whether the direct `ImageEdgeBlur` shader is ready.
  static bool get isImageEdgeLoaded => _imageEdgeProgram != null;

  /// Preloads all `theav_blur` fragment programs concurrently.
  ///
  /// Safe to call repeatedly; concurrent calls await the same future.
  static Future<void> ensureLoaded() {
    if (isLoaded) return Future<void>.value();
    return _inFlight ??= _loadAll();
  }

  static Future<void> _loadAll() async {
    try {
      final List<ui.FragmentProgram?> results = await Future.wait<ui.FragmentProgram?>(
        <Future<ui.FragmentProgram?>>[
          _onePassProgram != null
              ? Future<ui.FragmentProgram?>.value(_onePassProgram)
              : _loadProgramSafe(_kOnePassAsset),
          _separableHProgram != null
              ? Future<ui.FragmentProgram?>.value(_separableHProgram)
              : _loadProgramSafe(_kSeparableHAsset),
          _separableVProgram != null
              ? Future<ui.FragmentProgram?>.value(_separableVProgram)
              : _loadProgramSafe(_kSeparableVAsset),
          _imageEdgeProgram != null
              ? Future<ui.FragmentProgram?>.value(_imageEdgeProgram)
              : _loadProgramSafe(_kImageEdgeAsset),
        ],
      );
      _onePassProgram ??= results[0];
      _separableHProgram ??= results[1];
      _separableVProgram ??= results[2];
      _imageEdgeProgram ??= results[3];
      loadRevision.value++;
    } finally {
      _inFlight = null;
    }
  }

  static Future<ui.FragmentProgram?> _loadProgramSafe(String relativePath) async {
    try {
      return await ui.FragmentProgram.fromAsset(
        'packages/theav_blur/$relativePath',
      );
    } catch (_) {
      try {
        return await ui.FragmentProgram.fromAsset(relativePath);
      } catch (e) {
        debugPrint('theav_blur: failed to load shader $relativePath: $e');
        return null;
      }
    }
  }

  /// Synchronously creates a fresh 1-pass progressive blur shader, or `null`
  /// if programs are still loading.
  static ui.FragmentShader? tryCreateOnePassShader() =>
      _onePassProgram?.fragmentShader();

  /// Synchronously creates a fresh horizontal separable pass shader.
  static ui.FragmentShader? tryCreateSeparableHShader() =>
      _separableHProgram?.fragmentShader();

  /// Synchronously creates a fresh vertical separable pass shader.
  static ui.FragmentShader? tryCreateSeparableVShader() =>
      _separableVProgram?.fragmentShader();

  /// Synchronously creates a fresh direct image-edge shader.
  static ui.FragmentShader? tryCreateImageEdgeShader() =>
      _imageEdgeProgram?.fragmentShader();

  /// Triggers background loading if programs are not loaded yet.
  static void scheduleEnsureLoaded() {
    if (!isLoaded && _inFlight == null) {
      ensureLoaded();
    }
  }
}
