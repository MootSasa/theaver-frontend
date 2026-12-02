import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/blur_config.dart';
import '../core/blur_mask.dart';
import '../core/blur_shaders.dart';

/// Draws an [ImageProvider] directly through a single custom `FragmentShader`
/// quad (`blur_image_edge.frag`), combining image rendering, progressive edge
/// blur, smooth alpha dissolve, and an optional top scrim in **one draw call**.
///
/// - **Zero `BackdropFilter` readbacks**
/// - **Zero `saveLayer` offscreen textures**
/// - **Works identically on Impeller AND Skia/Web**
///
/// Ideal for single-image covers, profile banners, and hero headers.
class ImageEdgeBlur extends StatefulWidget {
  final ImageProvider image;
  final BoxFit fit;
  final Alignment alignment;
  final BlurEdge edge;

  /// Extent of the progressive blur band in logical pixels from [edge].
  final double blurExtent;

  /// Extent of the alpha-dissolve band in logical pixels from [edge].
  /// Pass `0` to keep full opacity.
  final double dissolveExtent;

  /// Peak blur sigma in logical pixels at [edge].
  final double sigma;

  /// Animation progress in `[0.0, 1.0]`.
  final double progress;

  final Curve blurCurve;
  final Curve dissolveCurve;
  final Color tintColor;
  final Color topScrimColor;
  final double topScrimExtent;
  final double saturation;
  final BlurQuality? quality;
  final bool enabled;
  final WidgetBuilder? placeholderBuilder;
  final WidgetBuilder? errorBuilder;

  const ImageEdgeBlur({
    super.key,
    required this.image,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
    this.edge = BlurEdge.bottom,
    this.blurExtent = 36.0,
    this.dissolveExtent = 44.0,
    this.sigma = 6.0,
    this.progress = 1.0,
    this.blurCurve = Curves.easeInQuart,
    this.dissolveCurve = Curves.easeOutCubic,
    this.tintColor = const Color(0x00000000),
    this.topScrimColor = const Color(0x00000000),
    this.topScrimExtent = 0.0,
    this.saturation = 1.0,
    this.quality,
    this.enabled = true,
    this.placeholderBuilder,
    this.errorBuilder,
  });

  @override
  State<ImageEdgeBlur> createState() => _ImageEdgeBlurState();
}

class _ImageEdgeBlurState extends State<ImageEdgeBlur> {
  ImageStream? _imageStream;
  ImageStreamListener? _streamListener;
  ImageInfo? _imageInfo;
  Object? _lastError;
  ui.FragmentShader? _shader;

  late final Listenable _globalListenable = Listenable.merge(<Listenable>[
    BlurConfig.revision,
    BlurShaders.loadRevision,
  ]);

  @override
  void initState() {
    super.initState();
    if (!BlurShaders.isImageEdgeLoaded) {
      BlurShaders.scheduleEnsureLoaded();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImage();
  }

  @override
  void didUpdateWidget(covariant ImageEdgeBlur oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _resolveImage();
    }
  }

  void _resolveImage() {
    final ImageStream nextStream = widget.image.resolve(
      createLocalImageConfiguration(context),
    );
    if (nextStream.key == _imageStream?.key) return;
    _unsubscribeStream();
    _imageStream = nextStream;
    _streamListener = ImageStreamListener(
      (ImageInfo info, bool _) {
        final ImageInfo? old = _imageInfo;
        if (!mounted) {
          info.dispose();
          return;
        }
        setState(() {
          _imageInfo = info;
          _lastError = null;
        });
        old?.dispose();
      },
      onError: (Object error, StackTrace? _) {
        if (!mounted) return;
        setState(() {
          _lastError = error;
        });
      },
    );
    _imageStream!.addListener(_streamListener!);
  }

  void _unsubscribeStream() {
    if (_imageStream != null && _streamListener != null) {
      _imageStream!.removeListener(_streamListener!);
    }
    _imageStream = null;
    _streamListener = null;
  }

  @override
  void dispose() {
    _unsubscribeStream();
    _imageInfo?.dispose();
    _imageInfo = null;
    _shader?.dispose();
    _shader = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_lastError != null && _imageInfo == null) {
      return widget.errorBuilder?.call(context) ?? const SizedBox.expand();
    }
    final ui.Image? resolvedImage = _imageInfo?.image;
    if (resolvedImage == null) {
      return widget.placeholderBuilder?.call(context) ??
          const SizedBox.expand();
    }

    return AnimatedBuilder(
      animation: _globalListenable,
      builder: (BuildContext context, Widget? _) {
        final double dpr = MediaQuery.devicePixelRatioOf(context);
        final bool blurActive =
            widget.enabled && BlurConfig.enabled && widget.sigma > 0.05;
        final double progress = widget.progress.clamp(0.0, 1.0);
        final bool hasDissolve = widget.dissolveExtent > 0.5;
        final bool hasTopScrim =
            widget.topScrimColor.a > 0.001 && widget.topScrimExtent > 0.5;

        if ((blurActive || hasDissolve || hasTopScrim) &&
            progress > 0.001 &&
            BlurShaders.isImageEdgeLoaded) {
          _shader ??= BlurShaders.tryCreateImageEdgeShader();
        }

        return CustomPaint(
          painter: _ImageEdgeBlurPainter(
            image: resolvedImage,
            shader: _shader,
            fit: widget.fit,
            alignment: widget.alignment,
            edge: widget.edge,
            blurExtent: widget.blurExtent,
            dissolveExtent: widget.dissolveExtent,
            sigma: blurActive ? widget.sigma : 0.0,
            progress: progress,
            blurCurve: BlurCurveLut.fromCurve(widget.blurCurve),
            dissolveCurve: BlurCurveLut.fromCurve(widget.dissolveCurve),
            tintColor: widget.tintColor,
            topScrimColor: widget.topScrimColor,
            topScrimExtent: widget.topScrimExtent,
            saturation: widget.saturation,
            maxTaps: BlurConfig.maxTapsFor(widget.quality),
            dpr: dpr,
          ),
          child: const SizedBox.expand(),
        );
      },
    );
  }
}

class _ImageEdgeBlurPainter extends CustomPainter {
  final ui.Image image;
  final ui.FragmentShader? shader;
  final BoxFit fit;
  final Alignment alignment;
  final BlurEdge edge;
  final double blurExtent;
  final double dissolveExtent;
  final double sigma;
  final double progress;
  final BlurCurveLut blurCurve;
  final BlurCurveLut dissolveCurve;
  final Color tintColor;
  final Color topScrimColor;
  final double topScrimExtent;
  final double saturation;
  final double maxTaps;
  final double dpr;

  _ImageEdgeBlurPainter({
    required this.image,
    required this.shader,
    required this.fit,
    required this.alignment,
    required this.edge,
    required this.blurExtent,
    required this.dissolveExtent,
    required this.sigma,
    required this.progress,
    required this.blurCurve,
    required this.dissolveCurve,
    required this.tintColor,
    required this.topScrimColor,
    required this.topScrimExtent,
    required this.saturation,
    required this.maxTaps,
    required this.dpr,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || image.width <= 0 || image.height <= 0) return;

    final bool hasDissolve = dissolveExtent > 0.5;
    final bool hasTopScrim = topScrimColor.a > 0.001 && topScrimExtent > 0.5;
    final bool needsShader = shader != null &&
        progress > 0.001 &&
        (sigma > 0.05 || hasDissolve || hasTopScrim || tintColor.a > 0.001);

    if (!needsShader) {
      paintImage(
        canvas: canvas,
        rect: Offset.zero & size,
        image: image,
        fit: fit,
        alignment: alignment,
        filterQuality: FilterQuality.medium,
      );
      return;
    }

    final Size imgSize = Size(image.width.toDouble(), image.height.toDouble());
    final FittedSizes fitted = applyBoxFit(fit, imgSize, size);
    final Rect srcRect =
        alignment.inscribe(fitted.source, Offset.zero & imgSize);
    final Rect dstRect =
        alignment.inscribe(fitted.destination, Offset.zero & size);
    if (dstRect.isEmpty) return;

    final Rect normalizedUv = Rect.fromLTWH(
      (srcRect.left / imgSize.width).clamp(0.0, 1.0),
      (srcRect.top / imgSize.height).clamp(0.0, 1.0),
      (srcRect.width / imgSize.width).clamp(0.0001, 1.0),
      (srcRect.height / imgSize.height).clamp(0.0001, 1.0),
    );

    final bool vertical = edge == BlurEdge.top || edge == BlurEdge.bottom;
    final double axisLen =
        math.max(1.0, vertical ? dstRect.height : dstRect.width);
    final double blurFrac = (blurExtent / axisLen).clamp(0.0001, 1.0);
    final double dissolveFrac =
        hasDissolve ? (dissolveExtent / axisLen).clamp(0.0001, 1.0) : 0.0001;
    final double topScrimFrac = hasTopScrim
        ? (topScrimExtent / math.max(1.0, dstRect.height)).clamp(0.0, 1.0)
        : 0.0;

    final BlurPassSpec spec = BlurPassSpec(
      mode: BlurMaskMode.fromEdge(edge),
      maxSigma: sigma,
      progress: progress,
      blurExtentFraction: blurFrac,
      dissolveExtentFraction: dissolveFrac,
      tintColor: tintColor,
      tintProgress: progress,
      saturation: saturation,
      blurCurve: blurCurve,
      tintCurve: dissolveCurve,
      alphaDissolve: hasDissolve,
    );

    BlurShaderUniforms.packImageEdge(
      shader!,
      image: image,
      boxSize: dstRect.size,
      normalizedSourceUvRect: normalizedUv,
      dpr: dpr,
      spec: spec,
      maxTaps: maxTaps,
      topScrimColor: topScrimColor,
      topScrimExtentFraction: topScrimFrac,
    );

    canvas.save();
    if (dstRect.topLeft != Offset.zero) {
      canvas.translate(dstRect.left, dstRect.top);
    }
    canvas.drawRect(
      Offset.zero & dstRect.size,
      Paint()..shader = shader!,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ImageEdgeBlurPainter oldDelegate) {
    return !identical(oldDelegate.image, image) ||
        !identical(oldDelegate.shader, shader) ||
        oldDelegate.fit != fit ||
        oldDelegate.alignment != alignment ||
        oldDelegate.edge != edge ||
        oldDelegate.blurExtent != blurExtent ||
        oldDelegate.dissolveExtent != dissolveExtent ||
        oldDelegate.sigma != sigma ||
        oldDelegate.progress != progress ||
        oldDelegate.blurCurve != blurCurve ||
        oldDelegate.dissolveCurve != dissolveCurve ||
        oldDelegate.tintColor != tintColor ||
        oldDelegate.topScrimColor != topScrimColor ||
        oldDelegate.topScrimExtent != topScrimExtent ||
        oldDelegate.saturation != saturation ||
        oldDelegate.maxTaps != maxTaps ||
        oldDelegate.dpr != dpr;
  }
}
