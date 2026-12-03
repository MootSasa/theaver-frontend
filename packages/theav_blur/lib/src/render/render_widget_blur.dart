import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';

/// Low-level direct widget filter box applying `theav_blur` shaders directly to
/// its [child] via `ImageFilterLayer` (**zero** `BackdropFilter` readbacks).
///
/// Used by `WidgetEdgeBlur`, `AnimatedWidgetBlur`, and `RadialProgressiveBlur`
/// (when `blurChildDirectly: true`).
class TheavWidgetBlurBox extends SingleChildRenderObjectWidget {
  const TheavWidgetBlurBox({
    super.key,
    required this.spec,
    required this.devicePixelRatio,
    this.quality,
    this.preferSinglePassForEdge = false,
    super.child,
  });

  final BlurPassSpec spec;
  final double devicePixelRatio;
  final BlurQuality? quality;
  final bool preferSinglePassForEdge;

  @override
  RenderTheavWidgetBlur createRenderObject(BuildContext context) {
    return RenderTheavWidgetBlur(
      spec: spec,
      devicePixelRatio: devicePixelRatio,
      quality: quality,
      preferSinglePassForEdge: preferSinglePassForEdge,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTheavWidgetBlur renderObject,
  ) {
    renderObject
      ..spec = spec
      ..devicePixelRatio = devicePixelRatio
      ..quality = quality
      ..preferSinglePassForEdge = preferSinglePassForEdge;
  }
}

/// Render object applying a 1-pass or 2-pass local `ImageFilter.shader`
/// directly to its child subtree (no backdrop snapshot).
class RenderTheavWidgetBlur extends RenderProxyBox {
  RenderTheavWidgetBlur({
    required BlurPassSpec spec,
    required double devicePixelRatio,
    BlurQuality? quality,
    bool preferSinglePassForEdge = false,
  })  : _spec = spec,
        _devicePixelRatio = devicePixelRatio,
        _quality = quality,
        _preferSinglePassForEdge = preferSinglePassForEdge;

  BlurPassSpec _spec;
  BlurPassSpec get spec => _spec;
  set spec(BlurPassSpec value) {
    if (_spec == value) return;
    _spec = value;
    _invalidateFilter();
  }

  double _devicePixelRatio;
  double get devicePixelRatio => _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    _invalidateFilter();
  }

  BlurQuality? _quality;
  BlurQuality? get quality => _quality;
  set quality(BlurQuality? value) {
    if (_quality == value) return;
    _quality = value;
    _invalidateFilter();
  }

  bool _preferSinglePassForEdge;
  bool get preferSinglePassForEdge => _preferSinglePassForEdge;
  set preferSinglePassForEdge(bool value) {
    if (_preferSinglePassForEdge == value) return;
    _preferSinglePassForEdge = value;
    _invalidateFilter();
  }

  final LayerHandle<ImageFilterLayer> _filterLayerHandle =
      LayerHandle<ImageFilterLayer>();

  ui.FragmentShader? _onePassShader;
  ui.FragmentShader? _sepHShader;
  ui.FragmentShader? _sepVShader;

  ui.ImageFilter? _cachedFilter;
  Size? _lastSize;
  bool? _lastTwoPass;
  bool _dirty = true;

  /// Exposed for widget tests to assert zero offscreen filter layers at rest.
  bool get debugHasActiveFilterLayer => _filterLayerHandle.layer != null;

  bool get _hasVisibleEffect {
    final double p = _spec.progress.clamp(0.0, 1.0);
    if (p <= 0.001) return false;
    final bool hasBlur = _spec.effectiveSigma >= 0.05;
    final bool hasDissolve = _spec.alphaDissolve;
    final bool hasTint = _spec.tintColor.a * _spec.tintProgress > 0.001;
    final bool hasSat = (_spec.saturation - 1.0).abs() > 0.001;
    return hasBlur || hasDissolve || hasTint || hasSat;
  }

  void _invalidateFilter() {
    _dirty = true;
    _cachedFilter = null;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _hasVisibleEffect;

  ui.ImageFilter? _resolveFilter() {
    if (!_hasVisibleEffect || size.isEmpty || !BlurShaders.supportsBackdropShader) {
      return null;
    }

    final bool useTwoPass = BlurConfig.shouldUseTwoPass(
      effectiveSigma: _spec.effectiveSigma,
      overrideQuality: _quality,
      preferSinglePassForEdge: _preferSinglePassForEdge,
    );

    if (!_dirty &&
        _cachedFilter != null &&
        _lastSize == size &&
        _lastTwoPass == useTwoPass) {
      return _cachedFilter;
    }

    final Rect localRect = Offset.zero & size;
    ui.ImageFilter? filter;

    if (useTwoPass) {
      _sepHShader ??= BlurShaders.tryCreateSeparableHShader();
      _sepVShader ??= BlurShaders.tryCreateSeparableVShader();
      if (_sepHShader != null && _sepVShader != null) {
        BlurShaderUniforms.packSeparableH(
          _sepHShader!,
          surfaceSize: size,
          rectLogical: localRect,
          clipRectLogical: null,
          dpr: _devicePixelRatio,
          spec: _spec,
          isLocal: true,
        );
        BlurShaderUniforms.packSeparableV(
          _sepVShader!,
          surfaceSize: size,
          rectLogical: localRect,
          clipRectLogical: null,
          dpr: _devicePixelRatio,
          spec: _spec,
          isLocal: true,
        );
        filter = ui.ImageFilter.compose(
          outer: ui.ImageFilter.shader(_sepVShader!),
          inner: ui.ImageFilter.shader(_sepHShader!),
        );
      }
    }

    if (filter == null) {
      _onePassShader ??= BlurShaders.tryCreateOnePassShader();
      if (_onePassShader == null) {
        BlurShaders.scheduleEnsureLoaded();
        return null;
      }
      BlurShaderUniforms.packOnePass(
        _onePassShader!,
        surfaceSize: size,
        rectLogical: localRect,
        dpr: _devicePixelRatio,
        spec: _spec,
        isLocal: true,
        maxTaps: BlurConfig.maxTapsFor(_quality),
      );
      filter = ui.ImageFilter.shader(_onePassShader!);
    }

    _dirty = false;
    _lastSize = size;
    _lastTwoPass = useTwoPass;
    return _cachedFilter = filter;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final ui.ImageFilter? filter = _resolveFilter();
    if (filter == null) {
      _filterLayerHandle.layer = null;
      super.paint(context, offset);
      return;
    }

    final ImageFilterLayer layer =
        _filterLayerHandle.layer ??= ImageFilterLayer();
    layer
      ..imageFilter = filter
      ..offset = offset;
    context.pushLayer(layer, _paintFilteredChild, Offset.zero);
  }

  void _paintFilteredChild(PaintingContext context, Offset offset) {
    if (_spec.mirrorSplitFraction > 0.001 && !size.isEmpty) {
      // Impeller sizes ImageFilterLayer subpass textures (`u_size`) strictly to
      // the DisplayList bounds of painted child primitives, not RenderBox.size.
      // When mirror extension leaves the skirt unpainted in the child subtree,
      // draw a 1-alpha-bit full-bounds anchor so `u_size` covers the entire
      // box including the mirrored skirt; the shader overwrites every skirt
      // pixel via `mirrorSampleUv` without ever sampling the anchor.
      context.canvas.drawRect(
        offset & size,
        Paint()..color = const Color(0x01000000),
      );
    }
    super.paint(context, offset);
  }

  @override
  void dispose() {
    _cachedFilter = null;
    _filterLayerHandle.layer = null;
    _onePassShader?.dispose();
    _onePassShader = null;
    _sepHShader?.dispose();
    _sepHShader = null;
    _sepVShader?.dispose();
    _sepVShader = null;
    super.dispose();
  }
}
