import 'dart:async';
import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Smooth Telegram-style blur-to-sharp [ImageFrameBuilder] for [Image.file] and
/// [Image.memory]. Displays frame 0 immediately when [wasSynchronouslyLoaded]
/// (zero flicker while scrolling cached media), and otherwise crossfades in over
/// 180ms once the first decoded frame is ready while keeping the underlying
/// [BlurredMediaPlaceholder] visible with zero black flash.
Widget theavMediaFadeInFrameBuilder(
  BuildContext context,
  Widget child,
  int? frame,
  bool wasSynchronouslyLoaded,
) {
  if (wasSynchronouslyLoaded) return child;
  return AnimatedOpacity(
    opacity: frame != null ? 1.0 : 0.0,
    duration: const Duration(milliseconds: 180),
    curve: Curves.easeOut,
    child: child,
  );
}

/// Renders a high-performance blurred preview placeholder for photos/videos
/// using the micro-thumbnail or a subtle fallback background.
///
/// Pre-bakes the Gaussian blur (`sigma = 18`) and `0.14` dark overlay into a
/// compact `64×64` GPU [ui.Image] once per thumbnail (cached in an LRU map),
/// avoiding a live `ImageFiltered` (`ImageFilterLayer`) offscreen blur pass on
/// every scroll frame in Impeller.
class BlurredMediaPlaceholder extends StatefulWidget {
  final String? thumbBase64;
  final double aspectRatio;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final double blurSigma;

  const BlurredMediaPlaceholder({
    Key? key,
    this.thumbBase64,
    this.aspectRatio = 1.0,
    this.fit = BoxFit.cover,
    this.borderRadius,
    this.blurSigma = 18.0,
  }) : super(key: key);

  @override
  State<BlurredMediaPlaceholder> createState() =>
      _BlurredMediaPlaceholderState();
}

class _BlurredMediaPlaceholderState extends State<BlurredMediaPlaceholder> {
  static const int _kBakedSizePx = 160;
  static const int _kMaxCacheEntries = 64;
  static final Map<String, ui.Image> _bakedThumbCache = <String, ui.Image>{};
  static final Map<String, Future<ui.Image?>> _pendingBakes =
      <String, Future<ui.Image?>>{};

  ui.Image? _bakedImage;
  String? _currentCacheKey;
  bool _isBaking = false;

  @override
  void initState() {
    super.initState();
    _resolveBakedThumb();
  }

  @override
  void didUpdateWidget(covariant BlurredMediaPlaceholder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.thumbBase64 != widget.thumbBase64 ||
        oldWidget.blurSigma != widget.blurSigma) {
      _resolveBakedThumb();
    }
  }

  void _resolveBakedThumb() {
    final rawThumb = widget.thumbBase64?.trim();
    if (rawThumb == null || rawThumb.isEmpty) {
      _bakedImage = null;
      _currentCacheKey = null;
      _isBaking = false;
      return;
    }

    final String key = '$rawThumb|${widget.blurSigma.round()}';
    _currentCacheKey = key;

    final ui.Image? cached = _bakedThumbCache[key];
    if (cached != null) {
      _bakedImage = cached;
      _isBaking = false;
      return;
    }

    _isBaking = true;
    final Future<ui.Image?> future = _pendingBakes[key] ??= _bakeThumb(
      rawThumb: rawThumb,
      blurSigma: widget.blurSigma,
    );

    future.then((img) {
      _pendingBakes.remove(key);
      if (img != null) {
        if (_bakedThumbCache.length >= _kMaxCacheEntries &&
            !_bakedThumbCache.containsKey(key)) {
          _bakedThumbCache.remove(_bakedThumbCache.keys.first);
        }
        _bakedThumbCache[key] = img;
      }
      if (mounted && _currentCacheKey == key) {
        setState(() {
          _bakedImage = img;
          _isBaking = false;
        });
      }
    });
  }

  static Future<ui.Image?> _bakeThumb({
    required String rawThumb,
    required double blurSigma,
  }) async {
    try {
      String raw = rawThumb.trim();
      final int commaIndex = raw.indexOf(',');
      if (commaIndex != -1) {
        raw = raw.substring(commaIndex + 1);
      }
      final decodedBytes = base64Decode(raw);
      if (decodedBytes.isEmpty) return null;

      final ui.Codec codec = await ui.instantiateImageCodec(decodedBytes);
      final ui.FrameInfo frame = await codec.getNextFrame();
      final ui.Image srcImg = frame.image;

      // Preserve the source thumbnail's natural aspect ratio (longest edge = 160px)
      // instead of cropping portrait/landscape thumbs into a 160x160 square.
      final int srcW = srcImg.width > 0 ? srcImg.width : _kBakedSizePx;
      final int srcH = srcImg.height > 0 ? srcImg.height : _kBakedSizePx;
      final double maxSide = _kBakedSizePx.toDouble();
      final double scale = maxSide / (srcW >= srcH ? srcW : srcH);
      final int outW = (srcW * scale).round().clamp(32, _kBakedSizePx);
      final int outH = (srcH * scale).round().clamp(32, _kBakedSizePx);

      final ui.PictureRecorder recorder = ui.PictureRecorder();
      final Canvas canvas = Canvas(recorder);
      final Rect rect = Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble());

      // 1. Dark neutral base
      canvas.drawRect(rect, Paint()..color = const Color(0xFF181818));

      // 2. Telegram-style readable Gaussian blur (preserves silhouettes & colors
      // instead of over-blurring micro-thumbnails into an unrecognizable smudge).
      final double scaledSigma = (blurSigma * 0.36).clamp(3.0, 9.5);
      canvas.saveLayer(
        rect,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: scaledSigma,
            sigmaY: scaledSigma,
            tileMode: TileMode.clamp,
          ),
      );
      final Rect overscaledRect = Rect.fromCenter(
        center: rect.center,
        width: rect.width * 1.12,
        height: rect.height * 1.12,
      );
      paintImage(
        canvas: canvas,
        rect: overscaledRect,
        image: srcImg,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      );
      canvas.restore();

      // 3. Subtle darkening overlay for download button contrast
      canvas.drawRect(
        rect,
        Paint()..color = Colors.black.withValues(alpha: 0.14),
      );

      final ui.Picture picture = recorder.endRecording();
      final ui.Image baked = await picture.toImage(outW, outH);
      picture.dispose();
      srcImg.dispose();
      return baked;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    Widget content;
    final ui.Image? baked = _bakedImage;
    if (baked != null) {
      content = RawImage(
        image: baked,
        fit: widget.fit,
        width: double.infinity,
        height: double.infinity,
        filterQuality: FilterQuality.medium,
      );
    } else if (_isBaking) {
      // Avoid flashing the broken/empty image icon while the micro-thumbnail is
      // actively baking on the first frame.
      content = const ColoredBox(color: Color(0xFF181818));
    } else {
      content = const ColoredBox(
        color: Color(0xFF181818),
        child: Center(
          child: Icon(
            Icons.image_outlined,
            color: Colors.white24,
            size: 32,
          ),
        ),
      );
    }

    if (widget.borderRadius != null) {
      content = ClipRRect(
        borderRadius: widget.borderRadius!,
        child: content,
      );
    }

    return content;
  }
}
