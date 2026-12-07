import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';

/// Compositing layer that brings `theav_blur`'s full progressive / mirror /
/// dissolve GLSL shaders to **Skia (Windows, Linux)** and **Web (CanvasKit /
/// Skwasm)** where `ui.ImageFilter.shader` is unavailable.
///
/// Captures the child layer subtree into an offscreen `ui.Image` at composite
/// time (`Scene.toImageSync`, zero widget-tree duplication) and renders the
/// exact same 1-pass Vogel+IGN or 2-pass separable H+V Gaussian fragment
/// shaders via standard `Paint.shader`.
class TheavSkiaWidgetBlurLayer extends ContainerLayer {
  RenderTheavWidgetBlur? renderObject;
  Offset paintOffset = Offset.zero;

  ui.Image? _capturedImage;
  ui.Image? _passHImage;
  ui.Picture? _picture;

  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  bool findAnnotations<S extends Object>(
    AnnotationResult<S> result,
    Offset localPosition, {
    required bool onlyFirst,
  }) {
    return super.findAnnotations<S>(
      result,
      localPosition - paintOffset,
      onlyFirst: onlyFirst,
    );
  }

  @override
  void applyTransform(Layer? child, Matrix4 transform) {
    assert(child != null);
    transform.translateByDouble(paintOffset.dx, paintOffset.dy, 0, 1);
  }

  void _disposeOwnedResources() {
    _picture?.dispose();
    _picture = null;
    _passHImage?.dispose();
    _passHImage = null;
    _capturedImage?.dispose();
    _capturedImage = null;
  }

  void _addFallbackToScene(ui.SceneBuilder builder) {
    engineLayer = builder.pushOffset(
      paintOffset.dx,
      paintOffset.dy,
      oldLayer: engineLayer as ui.OffsetEngineLayer?,
    );
    addChildrenToScene(builder);
    builder.pop();
  }

  @override
  void addToScene(ui.SceneBuilder builder) {
    final RenderTheavWidgetBlur? ro = renderObject;
    if (ro == null ||
        !ro.attached ||
        !ro._hasVisibleEffect ||
        ro.size.isEmpty ||
        !BlurShaders.supportsWidgetShader ||
        !BlurShaders.isLoaded) {
      _disposeOwnedResources();
      _addFallbackToScene(builder);
      return;
    }

    final Size logicalSize = ro.size;
    final double captureDpr = ro._devicePixelRatio.clamp(1.0, 2.0);
    final int texW = (logicalSize.width * captureDpr).ceil().clamp(1, 4096);
    final int texH = (logicalSize.height * captureDpr).ceil().clamp(1, 4096);
    final double sx = texW / logicalSize.width;
    final double sy = texH / logicalSize.height;
    final double effectiveDpr = (sx + sy) * 0.5;

    ui.Image? captured;
    ui.Image? passHImage;
    ui.Picture? finalPicture;
    try {
      final ui.SceneBuilder childBuilder = ui.SceneBuilder();
      childBuilder.pushTransform(Matrix4.diagonal3Values(sx, sy, 1.0).storage);
      childBuilder.pushClipRect(Offset.zero & logicalSize);
      addChildrenToScene(childBuilder);
      childBuilder.pop();
      childBuilder.pop();
      final ui.Scene childScene = childBuilder.build();
      try {
        captured = childScene.toImageSync(texW, texH);
      } finally {
        childScene.dispose();
      }

      final ({ui.Picture picture, ui.Image? passH})? rendered =
          ro._renderSkiaShaderPicture(
        captured: captured,
        logicalSize: logicalSize,
        texW: texW,
        texH: texH,
        sx: sx,
        sy: sy,
        effectiveDpr: effectiveDpr,
      );
      if (rendered == null) {
        captured.dispose();
        _disposeOwnedResources();
        _addFallbackToScene(builder);
        return;
      }
      finalPicture = rendered.picture;
      passHImage = rendered.passH;
    } catch (e) {
      finalPicture?.dispose();
      passHImage?.dispose();
      captured?.dispose();
      debugPrint('theav_blur: Skia/Web widget shader capture failed: $e');
      BlurShaders.markWidgetShaderCaptureUnsupported();
      _disposeOwnedResources();
      _addFallbackToScene(builder);
      return;
    }

    final ui.Picture? oldPicture = _picture;
    final ui.Image? oldPassH = _passHImage;
    final ui.Image? oldCaptured = _capturedImage;

    _capturedImage = captured;
    _passHImage = passHImage;
    _picture = finalPicture;

    oldPicture?.dispose();
    oldPassH?.dispose();
    oldCaptured?.dispose();

    engineLayer = builder.pushOffset(
      paintOffset.dx,
      paintOffset.dy,
      oldLayer: engineLayer as ui.OffsetEngineLayer?,
    );
    builder.addPicture(ui.Offset.zero, finalPicture);
    builder.pop();
  }

  @override
  void dispose() {
    renderObject = null;
    _disposeOwnedResources();
    super.dispose();
  }
}

/// Low-level direct widget filter box applying `theav_blur` shaders directly to
/// its [child] (**zero** `BackdropFilter` readbacks):
/// - **Impeller (Android, iOS, macOS):** `ImageFilterLayer` + `ImageFilter.shader`.
/// - **Skia / Web (Windows, Linux, CanvasKit, Skwasm):** [TheavSkiaWidgetBlurLayer]
///   (`Scene.toImageSync` + `Paint.shader`).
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
  final LayerHandle<TheavSkiaWidgetBlurLayer> _skiaLayerHandle =
      LayerHandle<TheavSkiaWidgetBlurLayer>();

  ui.FragmentShader? _onePassShader;
  ui.FragmentShader? _sepHShader;
  ui.FragmentShader? _sepVShader;

  ui.ImageFilter? _cachedFilter;
  Size? _lastSize;
  bool? _lastTwoPass;
  bool _dirty = true;

  /// Exposed for widget tests to assert zero offscreen filter layers at rest.
  bool get debugHasActiveFilterLayer =>
      _filterLayerHandle.layer != null || _skiaLayerHandle.layer != null;

  /// Exposed for widget tests to verify Skia/Web offscreen shader capture path.
  bool get debugHasActiveSkiaLayer => _skiaLayerHandle.layer != null;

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

  ({ui.Picture picture, ui.Image? passH})? _renderSkiaShaderPicture({
    required ui.Image captured,
    required Size logicalSize,
    required int texW,
    required int texH,
    required double sx,
    required double sy,
    required double effectiveDpr,
  }) {
    final bool useTwoPass = BlurConfig.shouldUseTwoPass(
      effectiveSigma: _spec.effectiveSigma,
      overrideQuality: _quality,
      preferSinglePassForEdge: _preferSinglePassForEdge,
    );

    final Size texLogicalSize = Size(texW / effectiveDpr, texH / effectiveDpr);
    final Rect texLogicalRect = Offset.zero & texLogicalSize;
    final Rect texPxRect = Rect.fromLTWH(0.0, 0.0, texW.toDouble(), texH.toDouble());

    if (useTwoPass) {
      _sepHShader ??= BlurShaders.tryCreateSeparableHShader();
      _sepVShader ??= BlurShaders.tryCreateSeparableVShader();
      if (_sepHShader != null && _sepVShader != null) {
        BlurShaderUniforms.packSeparableH(
          _sepHShader!,
          surfaceSize: texLogicalSize,
          rectLogical: texLogicalRect,
          clipRectLogical: null,
          dpr: effectiveDpr,
          spec: _spec,
          isLocal: true,
        );
        _sepHShader!.setImageSampler(0, captured);

        final ui.PictureRecorder hRecorder = ui.PictureRecorder();
        final ui.Canvas hCanvas = ui.Canvas(hRecorder, texPxRect);
        hCanvas.drawRect(texPxRect, ui.Paint()..shader = _sepHShader!);
        final ui.Picture hPicture = hRecorder.endRecording();
        final ui.Image passHImage;
        try {
          passHImage = hPicture.toImageSync(texW, texH);
        } finally {
          hPicture.dispose();
        }

        BlurShaderUniforms.packSeparableV(
          _sepVShader!,
          surfaceSize: texLogicalSize,
          rectLogical: texLogicalRect,
          clipRectLogical: null,
          dpr: effectiveDpr,
          spec: _spec,
          isLocal: true,
        );
        _sepVShader!.setImageSampler(0, passHImage);

        final ui.PictureRecorder vRecorder = ui.PictureRecorder();
        final ui.Canvas vCanvas = ui.Canvas(vRecorder, Offset.zero & logicalSize);
        vCanvas.scale(1.0 / sx, 1.0 / sy);
        vCanvas.drawRect(texPxRect, ui.Paint()..shader = _sepVShader!);
        return (picture: vRecorder.endRecording(), passH: passHImage);
      }
    }

    _onePassShader ??= BlurShaders.tryCreateOnePassShader();
    if (_onePassShader == null) {
      BlurShaders.scheduleEnsureLoaded();
      return null;
    }

    BlurShaderUniforms.packOnePass(
      _onePassShader!,
      surfaceSize: texLogicalSize,
      rectLogical: texLogicalRect,
      dpr: effectiveDpr,
      spec: _spec,
      isLocal: true,
      maxTaps: BlurConfig.maxTapsFor(_quality),
    );
    _onePassShader!.setImageSampler(0, captured);

    final ui.PictureRecorder recorder = ui.PictureRecorder();
    final ui.Canvas canvas = ui.Canvas(recorder, Offset.zero & logicalSize);
    canvas.scale(1.0 / sx, 1.0 / sy);
    canvas.drawRect(texPxRect, ui.Paint()..shader = _onePassShader!);
    return (picture: recorder.endRecording(), passH: null);
  }

  ui.ImageFilter? _resolveFilter() {
    if (!_hasVisibleEffect ||
        size.isEmpty ||
        !BlurShaders.supportsBackdropShader ||
        !ui.ImageFilter.isShaderFilterSupported) {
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

  void _clearSkiaLayer() {
    _skiaLayerHandle.layer?.renderObject = null;
    _skiaLayerHandle.layer = null;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_hasVisibleEffect || size.isEmpty) {
      _filterLayerHandle.layer = null;
      _clearSkiaLayer();
      super.paint(context, offset);
      return;
    }

    if (BlurShaders.supportsBackdropShader) {
      _clearSkiaLayer();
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
      return;
    }

    _filterLayerHandle.layer = null;
    if (BlurShaders.supportsWidgetShader && BlurShaders.isLoaded) {
      final TheavSkiaWidgetBlurLayer layer =
          _skiaLayerHandle.layer ??= TheavSkiaWidgetBlurLayer();
      layer
        ..renderObject = this
        ..paintOffset = offset;
      context.pushLayer(layer, super.paint, Offset.zero);
      return;
    }

    _clearSkiaLayer();
    super.paint(context, offset);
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
  void attach(PipelineOwner owner) {
    super.attach(owner);
    final TheavSkiaWidgetBlurLayer? layer = _skiaLayerHandle.layer;
    if (layer != null) {
      layer.renderObject = this;
    }
    markNeedsPaint();
  }

  @override
  void detach() {
    _skiaLayerHandle.layer?.renderObject = null;
    super.detach();
  }

  @override
  void dispose() {
    _cachedFilter = null;
    _filterLayerHandle.layer = null;
    _clearSkiaLayer();
    _onePassShader?.dispose();
    _onePassShader = null;
    _sepHShader?.dispose();
    _sepHShader = null;
    _sepVShader?.dispose();
    _sepVShader = null;
    super.dispose();
  }
}
