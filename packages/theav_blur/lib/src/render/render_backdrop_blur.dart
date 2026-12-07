import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_easy/liquid_glass_easy.dart'
    show LiquidGlassSubpassRepackable, LiquidGlassTrackedLayer;

import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';
import 'blur_subpass_utils.dart';

/// Compositing-time backdrop layer that packs shader uniforms using this
/// frame's final global/subpass transform so scrolling never trails by 1 frame.
class TheavBackdropBlurLayer extends ContainerLayer
    implements LiquidGlassTrackedLayer {
  RenderTheavBackdropBlur? renderObject;

  @override
  int get paintRevision => renderObject?._paintRevision ?? 0;

  @override
  bool get alwaysNeedsAddToScene => true;

  /// Clears any previously retained engine layer (e.g. after detach/reattach).
  void resetEngineLayer() {
    engineLayer = null;
  }

  @override
  void addToScene(ui.SceneBuilder builder) {
    final RenderTheavBackdropBlur? ro = renderObject;
    if (ro == null || !ro.attached) return;

    final ui.ImageFilter? filter = ro._resolveBackdropFilterAtComposite();
    if (filter == null) {
      addChildrenToScene(builder);
      return;
    }

    engineLayer = builder.pushBackdropFilter(
      filter,
      oldLayer: engineLayer as ui.BackdropFilterEngineLayer?,
      backdropId: ro._backdropId,
    );
    addChildrenToScene(builder);
    builder.pop();
  }
}

/// Low-level Impeller backdrop shader box used by `ProgressiveEdgeBlur`,
/// `RadialProgressiveBlur`, and `FrostedBlurSurface`.
class TheavBackdropBlurBox extends SingleChildRenderObjectWidget {
  const TheavBackdropBlurBox({
    super.key,
    required this.spec,
    required this.screenSize,
    required this.devicePixelRatio,
    this.backdropId,
    this.quality,
    this.preferSinglePassForEdge = false,
    this.borderRadius,
    this.clipChild = false,
    super.child,
  });

  final BlurPassSpec spec;
  final Size screenSize;
  final double devicePixelRatio;
  final int? backdropId;
  final BlurQuality? quality;
  final bool preferSinglePassForEdge;
  final BorderRadius? borderRadius;
  final bool clipChild;

  @override
  RenderTheavBackdropBlur createRenderObject(BuildContext context) {
    return RenderTheavBackdropBlur(
      spec: spec,
      screenSize: screenSize,
      devicePixelRatio: devicePixelRatio,
      backdropId: backdropId,
      quality: quality,
      preferSinglePassForEdge: preferSinglePassForEdge,
      borderRadius: borderRadius,
      clipChild: clipChild,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTheavBackdropBlur renderObject,
  ) {
    renderObject
      ..spec = spec
      ..screenSize = screenSize
      ..devicePixelRatio = devicePixelRatio
      ..backdropId = backdropId
      ..quality = quality
      ..preferSinglePassForEdge = preferSinglePassForEdge
      ..borderRadius = borderRadius
      ..clipChild = clipChild;
  }
}

/// Render object executing a 1-pass or 2-pass Impeller `ImageFilter.shader`
/// backdrop blur with shared `backdropId` batching and zero scroll lag.
class RenderTheavBackdropBlur extends RenderProxyBox
    implements LiquidGlassSubpassRepackable {
  RenderTheavBackdropBlur({
    required BlurPassSpec spec,
    required Size screenSize,
    required double devicePixelRatio,
    int? backdropId,
    BlurQuality? quality,
    bool preferSinglePassForEdge = false,
    BorderRadius? borderRadius,
    bool clipChild = false,
  })  : _spec = spec,
        _screenSize = screenSize,
        _devicePixelRatio = devicePixelRatio,
        _backdropId = backdropId,
        _quality = quality,
        _preferSinglePassForEdge = preferSinglePassForEdge,
        _borderRadius = borderRadius,
        _clipChild = clipChild;

  BlurPassSpec _spec;
  BlurPassSpec get spec => _spec;
  set spec(BlurPassSpec value) {
    if (_spec == value) return;
    _spec = value;
    _invalidateFilter();
  }

  Size _screenSize;
  Size get screenSize => _screenSize;
  set screenSize(Size value) {
    if (_screenSize == value) return;
    _screenSize = value;
    _invalidateFilter();
  }

  double _devicePixelRatio;
  double get devicePixelRatio => _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    _invalidateFilter();
  }

  int? _backdropId;
  int? get backdropId => _backdropId;
  set backdropId(int? value) {
    if (_backdropId == value) return;
    _backdropId = value;
    // Key is baked into the engine layer, so replace the layer handle.
    _backdropLayerHandle.layer?.renderObject = null;
    _backdropLayerHandle.layer = null;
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

  BorderRadius? _borderRadius;
  BorderRadius? get borderRadius => _borderRadius;
  set borderRadius(BorderRadius? value) {
    if (_borderRadius == value) return;
    _borderRadius = value;
    markNeedsPaint();
  }

  bool _clipChild;
  bool get clipChild => _clipChild;
  set clipChild(bool value) {
    if (_clipChild == value) return;
    _clipChild = value;
    markNeedsPaint();
  }

  final LayerHandle<ClipRectLayer> _clipRectHandle =
      LayerHandle<ClipRectLayer>();
  final LayerHandle<ClipRRectLayer> _clipRRectHandle =
      LayerHandle<ClipRRectLayer>();
  final LayerHandle<ClipRRectLayer> _childClipRRectHandle =
      LayerHandle<ClipRRectLayer>();
  final LayerHandle<TheavBackdropBlurLayer> _backdropLayerHandle =
      LayerHandle<TheavBackdropBlurLayer>();

  ui.FragmentShader? _onePassShader;
  ui.FragmentShader? _sepHShader;
  ui.FragmentShader? _sepVShader;

  int _paintRevision = 0;
  bool _uniformsDirty = true;
  ui.ImageFilter? _cachedFilter;
  double? _lastNativeSigma;
  Matrix4? _lastTransform;
  Size? _lastSize;
  Size? _lastSurfaceSize;
  Rect? _lastClipInSurface;
  bool? _lastTwoPass;

  /// Exposed for widget tests to assert zero backdrop layers when inactive.
  bool get debugHasActiveBackdropLayer => _backdropLayerHandle.layer != null;

  /// Exposed for tests to verify the retained layer remains bound to `this`
  /// across detach/reattach cycles.
  @visibleForTesting
  bool get debugHasBoundBackdropLayer =>
      identical(_backdropLayerHandle.layer?.renderObject, this);

  /// Exposed for unit/widget tests to verify uniform surfaces use the native
  /// hardware-downsampled blur fast path instead of full-res GLSL passes.
  bool get debugUsesNativeUniformBlur => _isUniformNativeBlur;

  bool get _isUniformNativeBlur =>
      _spec.mode == BlurMaskMode.uniform &&
      _spec.tintColor.a * _spec.tintProgress <= 0.001 &&
      (_spec.saturation - 1.0).abs() < 0.001;

  bool get _hasVisibleEffect {
    final double p = _spec.progress.clamp(0.0, 1.0);
    if (p <= 0.001) return false;
    final bool hasBlur = _spec.effectiveSigma >= 0.05;
    final bool hasTint = _spec.tintColor.a * _spec.tintProgress > 0.001;
    final bool hasSat = (_spec.saturation - 1.0).abs() > 0.001;
    return hasBlur || hasTint || hasSat;
  }

  void _invalidateFilter() {
    _lastNativeSigma = null;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  void markNeedsPaint() {
    _paintRevision++;
    _uniformsDirty = true;
    _cachedFilter = null;
    super.markNeedsPaint();
  }

  @override
  void onSubpassChanged() {
    _lastNativeSigma = null;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => _hasVisibleEffect;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!_hasVisibleEffect || size.isEmpty) {
      _clearBackdropLayers();
      super.paint(context, offset);
      return;
    }

    final Rect bounds = Offset.zero & size;
    final BorderRadius? radius = _borderRadius;

    if (radius != null && radius != BorderRadius.zero) {
      _clipRectHandle.layer = null;
      _clipRRectHandle.layer = context.pushClipRRect(
        needsCompositing,
        offset,
        bounds,
        radius.toRRect(bounds),
        _pushBackdropLayer,
        oldLayer: _clipRRectHandle.layer,
      );
    } else {
      _clipRRectHandle.layer = null;
      _clipRectHandle.layer = context.pushClipRect(
        needsCompositing,
        offset,
        bounds,
        _pushBackdropLayer,
        oldLayer: _clipRectHandle.layer,
      );
    }

    if (child != null) {
      if (_clipChild && radius != null && radius != BorderRadius.zero) {
        _childClipRRectHandle.layer = context.pushClipRRect(
          needsCompositing,
          offset,
          bounds,
          radius.toRRect(bounds),
          super.paint,
          oldLayer: _childClipRRectHandle.layer,
        );
      } else {
        _childClipRRectHandle.layer = null;
        super.paint(context, offset);
      }
    } else {
      _childClipRRectHandle.layer = null;
    }
  }

  void _pushBackdropLayer(PaintingContext context, Offset offset) {
    final TheavBackdropBlurLayer layer =
        _backdropLayerHandle.layer ??= TheavBackdropBlurLayer();
    layer.renderObject = this;
    context.pushLayer(
      layer,
      (PaintingContext _, Offset __) {},
      offset,
    );
  }

  void _clearBackdropLayers() {
    _backdropLayerHandle.layer?.renderObject = null;
    _backdropLayerHandle.layer = null;
    _clipRectHandle.layer = null;
    _clipRRectHandle.layer = null;
    _childClipRRectHandle.layer = null;
  }

  ui.ImageFilter? _resolveBackdropFilterAtComposite() {
    if (!_hasVisibleEffect || size.isEmpty || !BlurShaders.supportsBackdropShader) {
      return null;
    }

    // Fast path for uniform frosted surfaces (FrostedBlurSurface):
    // Impeller's native ui.ImageFilter.blur runs a hardware-downsampled
    // Gaussian pass (~50x fewer texture fetches than full-res GLSL), needs
    // zero per-scroll uniform repacking, and still participates in shared
    // BlurBatch / LiquidGlassBatch backdropId readbacks.
    if (_isUniformNativeBlur) {
      final double effSigma = _spec.effectiveSigma;
      if (effSigma < 0.05) return null;
      if (!_uniformsDirty &&
          _cachedFilter != null &&
          _lastNativeSigma == effSigma) {
        return _cachedFilter;
      }
      _uniformsDirty = false;
      _lastNativeSigma = effSigma;
      _lastTwoPass = false;
      return _cachedFilter = ui.ImageFilter.blur(
        sigmaX: effSigma,
        sigmaY: effSigma,
        tileMode: ui.TileMode.clamp,
      );
    }

    if (!ui.ImageFilter.isShaderFilterSupported) {
      return null;
    }

    final RenderObject? subpassAncestor = findBlurFilterSubpassAncestor(this);
    final Matrix4 transform = getTransformTo(subpassAncestor);
    final Size surfaceSize =
        (subpassAncestor is RenderBox && subpassAncestor.hasSize)
            ? subpassAncestor.size
            : _screenSize;

    final bool useTwoPass = BlurConfig.shouldUseTwoPass(
      effectiveSigma: _spec.effectiveSigma,
      overrideQuality: _quality,
      preferSinglePassForEdge: _preferSinglePassForEdge,
    );

    final Rect localBounds = Offset.zero & size;
    final Rect? clipInSurface = useTwoPass
        ? computeComposedPassClipInSurface(
            ownClipLayer: _backdropLayerHandle.layer?.parent,
            localClip: localBounds,
            toSurface: transform,
            surfaceAncestor: subpassAncestor,
            surfaceSize: surfaceSize,
          )
        : null;

    if (!_uniformsDirty &&
        _cachedFilter != null &&
        _lastTwoPass == useTwoPass &&
        _lastSize == size &&
        _lastSurfaceSize == surfaceSize &&
        _lastClipInSurface == clipInSurface &&
        _lastTransform != null &&
        MatrixUtils.matrixEquals(_lastTransform, transform)) {
      return _cachedFilter;
    }

    final Offset origin = MatrixUtils.transformPoint(transform, Offset.zero);
    final Rect rectInSurface = origin & size;

    ui.ImageFilter? filter;
    if (useTwoPass) {
      _sepHShader ??= BlurShaders.tryCreateSeparableHShader();
      _sepVShader ??= BlurShaders.tryCreateSeparableVShader();
      if (_sepHShader != null && _sepVShader != null) {
        BlurShaderUniforms.packSeparableH(
          _sepHShader!,
          surfaceSize: surfaceSize,
          rectLogical: rectInSurface,
          clipRectLogical: clipInSurface,
          dpr: _devicePixelRatio,
          spec: _spec,
          isLocal: false,
        );
        BlurShaderUniforms.packSeparableV(
          _sepVShader!,
          surfaceSize: surfaceSize,
          rectLogical: rectInSurface,
          clipRectLogical: clipInSurface,
          dpr: _devicePixelRatio,
          spec: _spec,
          isLocal: false,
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
        surfaceSize: surfaceSize,
        rectLogical: rectInSurface,
        dpr: _devicePixelRatio,
        spec: _spec,
        isLocal: false,
        maxTaps: BlurConfig.maxTapsFor(_quality),
      );
      filter = ui.ImageFilter.shader(_onePassShader!);
    }

    _uniformsDirty = false;
    _lastTwoPass = useTwoPass;
    _lastTransform = transform.clone();
    _lastSize = size;
    _lastSurfaceSize = surfaceSize;
    _lastClipInSurface = clipInSurface;
    return _cachedFilter = filter;
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    final TheavBackdropBlurLayer? layer = _backdropLayerHandle.layer;
    if (layer != null) {
      layer
        ..renderObject = this
        ..resetEngineLayer();
    }
    _lastNativeSigma = null;
    markNeedsPaint();
  }

  @override
  void detach() {
    _cachedFilter = null;
    _uniformsDirty = true;
    _backdropLayerHandle.layer?.renderObject = null;
    super.detach();
  }

  @override
  void dispose() {
    _cachedFilter = null;
    _clearBackdropLayers();
    _onePassShader?.dispose();
    _onePassShader = null;
    _sepHShader?.dispose();
    _sepHShader = null;
    _sepVShader?.dispose();
    _sepVShader = null;
    super.dispose();
  }
}
