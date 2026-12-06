import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'skeleton_theme.dart';

/// Shared synchronization scope owning a SINGLE [AnimationController] for all
/// descendant skeleton bones, painting a unified world-space shimmer wave or
/// synchronized pulse without `ShaderMask` or offscreen `saveLayer` allocations.
class SkeletonScope extends StatefulWidget {
  final Widget child;

  /// Optional per-scope override of the inherited [SkeletonThemeData].
  final SkeletonThemeData? theme;

  /// Set `false` to pause the scope's ticker completely (zero idle frames).
  final bool active;

  const SkeletonScope({
    super.key,
    required this.child,
    this.theme,
    this.active = true,
  });

  static SkeletonScopeState? maybeOf(BuildContext context) {
    final inherited =
        context.dependOnInheritedWidgetOfExactType<_SkeletonScopeInherited>();
    return inherited?.state;
  }

  @override
  State<SkeletonScope> createState() => SkeletonScopeState();
}

class SkeletonScopeState extends State<SkeletonScope>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;
  late SkeletonThemeData _effectiveTheme;
  bool _disableAnimations = false;

  SkeletonThemeData get theme => _effectiveTheme;

  /// Live animation listenable (`null` when static/paused -> zero tickers).
  Animation<double>? get animation => _controller;

  /// Whether this scope is currently active (`widget.active`).
  bool get active => widget.active;

  /// Returns `true` when this scope currently has an active ticking animation.
  bool get isAnimating => _controller?.isAnimating ?? false;

  /// Global bounding rect of this scope in screen coordinates for world-space
  /// gradient alignment across sibling bones.
  Rect? get globalBounds {
    final ro = context.findRenderObject();
    if (ro is! RenderBox || !ro.hasSize || !ro.attached) return null;
    final origin = ro.localToGlobal(Offset.zero);
    return origin & ro.size;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncTicker();
  }

  @override
  void didUpdateWidget(covariant SkeletonScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncTicker();
  }

  void _syncTicker() {
    _effectiveTheme = widget.theme ?? SkeletonTheme.of(context);
    _disableAnimations = MediaQuery.maybeDisableAnimationsOf(context) ?? false;

    final shouldAnimate = widget.active &&
        _effectiveTheme.animate &&
        _effectiveTheme.effect != SkeletonEffect.none &&
        !_disableAnimations;

    if (shouldAnimate) {
      if (_controller == null) {
        _controller = AnimationController(
          vsync: this,
          duration: _effectiveTheme.duration,
        )..repeat();
      } else {
        if (_controller!.duration != _effectiveTheme.duration) {
          _controller!.duration = _effectiveTheme.duration;
        }
        if (!_controller!.isAnimating) {
          _controller!.repeat();
        }
      }
    } else {
      if (_controller != null) {
        _controller!.stop();
        _controller!.dispose();
        _controller = null;
      }
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    _controller = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SkeletonScopeInherited(
      state: this,
      theme: _effectiveTheme,
      hasAnimation: _controller != null,
      child: widget.child,
    );
  }
}

class _SkeletonScopeInherited extends InheritedWidget {
  final SkeletonScopeState state;
  final SkeletonThemeData theme;
  final bool hasAnimation;

  const _SkeletonScopeInherited({
    required this.state,
    required this.theme,
    required this.hasAnimation,
    required super.child,
  });

  @override
  bool updateShouldNotify(covariant _SkeletonScopeInherited oldWidget) {
    return oldWidget.state != state ||
        oldWidget.theme != theme ||
        oldWidget.hasAnimation != hasAnimation;
  }
}

/// Zero-saveLayer leaf render widget painting a single rounded-rectangle or
/// circular skeleton bone synced to the enclosing [SkeletonScope].
///
/// Automatically falls back to wrapping itself in a local [SkeletonScope] if
/// rendered standalone outside any scope.
class SkeletonBoneRenderWidget extends StatelessWidget {
  final double? width;
  final double? height;
  final BorderRadiusGeometry? borderRadius;
  final bool isCircle;
  final Color? baseColor;
  final Color? highlightColor;

  const SkeletonBoneRenderWidget({
    super.key,
    this.width,
    this.height,
    this.borderRadius,
    this.isCircle = false,
    this.baseColor,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    final existingScope = SkeletonScope.maybeOf(context);
    if (existingScope == null) {
      return SkeletonScope(
        child: _SkeletonBoneLeaf(
          width: width,
          height: height,
          borderRadius: borderRadius,
          isCircle: isCircle,
          baseColor: baseColor,
          highlightColor: highlightColor,
        ),
      );
    }
    return _SkeletonBoneLeaf(
      width: width,
      height: height,
      borderRadius: borderRadius,
      isCircle: isCircle,
      baseColor: baseColor,
      highlightColor: highlightColor,
    );
  }
}

class _SkeletonBoneLeaf extends LeafRenderObjectWidget {
  final double? width;
  final double? height;
  final BorderRadiusGeometry? borderRadius;
  final bool isCircle;
  final Color? baseColor;
  final Color? highlightColor;

  const _SkeletonBoneLeaf({
    this.width,
    this.height,
    this.borderRadius,
    this.isCircle = false,
    this.baseColor,
    this.highlightColor,
  });

  @override
  RenderObject createRenderObject(BuildContext context) {
    final scope = SkeletonScope.maybeOf(context);
    final theme = scope?.theme ?? SkeletonTheme.of(context);
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    return _RenderSkeletonBone(
      scope: scope,
      theme: theme,
      textDirection: textDirection,
      preferredWidth: width,
      preferredHeight: height,
      borderRadius: borderRadius,
      isCircle: isCircle,
      baseColorOverride: baseColor,
      highlightColorOverride: highlightColor,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderSkeletonBone renderObject,
  ) {
    final scope = SkeletonScope.maybeOf(context);
    final theme = scope?.theme ?? SkeletonTheme.of(context);
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    renderObject
      ..scope = scope
      ..theme = theme
      ..textDirection = textDirection
      ..preferredWidth = width
      ..preferredHeight = height
      ..borderRadius = borderRadius
      ..isCircle = isCircle
      ..baseColorOverride = baseColor
      ..highlightColorOverride = highlightColor;
  }
}

class _RenderSkeletonBone extends RenderBox {
  _RenderSkeletonBone({
    required SkeletonScopeState? scope,
    required SkeletonThemeData theme,
    required TextDirection textDirection,
    required double? preferredWidth,
    required double? preferredHeight,
    required BorderRadiusGeometry? borderRadius,
    required bool isCircle,
    required Color? baseColorOverride,
    required Color? highlightColorOverride,
  })  : _scope = scope,
        _theme = theme,
        _textDirection = textDirection,
        _preferredWidth = preferredWidth,
        _preferredHeight = preferredHeight,
        _borderRadius = borderRadius,
        _isCircle = isCircle,
        _baseColorOverride = baseColorOverride,
        _highlightColorOverride = highlightColorOverride;

  SkeletonScopeState? _scope;
  Animation<double>? _subscribedAnimation;
  SkeletonThemeData _theme;
  TextDirection _textDirection;
  double? _preferredWidth;
  double? _preferredHeight;
  BorderRadiusGeometry? _borderRadius;
  bool _isCircle;
  Color? _baseColorOverride;
  Color? _highlightColorOverride;

  set scope(SkeletonScopeState? value) {
    if (_scope == value && _subscribedAnimation == value?.animation) return;
    _scope = value;
    if (attached) _resubscribe();
    markNeedsPaint();
  }

  set theme(SkeletonThemeData value) {
    if (_theme == value) return;
    _theme = value;
    if (attached) _resubscribe();
    markNeedsPaint();
  }

  set textDirection(TextDirection value) {
    if (_textDirection == value) return;
    _textDirection = value;
    markNeedsPaint();
  }

  set preferredWidth(double? value) {
    if (_preferredWidth == value) return;
    _preferredWidth = value;
    markNeedsLayout();
  }

  set preferredHeight(double? value) {
    if (_preferredHeight == value) return;
    _preferredHeight = value;
    markNeedsLayout();
  }

  set borderRadius(BorderRadiusGeometry? value) {
    if (_borderRadius == value) return;
    _borderRadius = value;
    markNeedsPaint();
  }

  set isCircle(bool value) {
    if (_isCircle == value) return;
    _isCircle = value;
    markNeedsPaint();
  }

  set baseColorOverride(Color? value) {
    if (_baseColorOverride == value) return;
    _baseColorOverride = value;
    markNeedsPaint();
  }

  set highlightColorOverride(Color? value) {
    if (_highlightColorOverride == value) return;
    _highlightColorOverride = value;
    markNeedsPaint();
  }

  void _resubscribe() {
    final nextAnim = _scope?.animation;
    if (_subscribedAnimation == nextAnim) return;
    _subscribedAnimation?.removeListener(markNeedsPaint);
    _subscribedAnimation = nextAnim;
    _subscribedAnimation?.addListener(markNeedsPaint);
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _resubscribe();
  }

  @override
  void detach() {
    _subscribedAnimation?.removeListener(markNeedsPaint);
    _subscribedAnimation = null;
    super.detach();
  }

  @override
  void performLayout() {
    final w = _preferredWidth != null
        ? constraints.constrainWidth(_preferredWidth!)
        : (constraints.hasBoundedWidth ? constraints.maxWidth : 0.0);
    final h = _preferredHeight != null
        ? constraints.constrainHeight(_preferredHeight!)
        : (constraints.hasBoundedHeight ? constraints.maxHeight : 14.0);
    size = constraints.constrain(Size(w, h));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (size.isEmpty) return;

    final canvas = context.canvas;
    final rect = offset & size;
    final base = _baseColorOverride ?? _theme.baseColor;
    final highlight = _highlightColorOverride ?? _theme.highlightColor;
    final anim = _subscribedAnimation;

    final paint = Paint()..isAntiAlias = true;

    if (anim == null ||
        !_theme.animate ||
        _theme.effect == SkeletonEffect.none) {
      paint.color = base;
    } else if (_theme.effect == SkeletonEffect.pulse) {
      // Smooth sine breathing curve: 0 -> 1 -> 0
      final t = 0.5 - 0.5 * math.cos(anim.value * math.pi * 2.0);
      paint.color = Color.lerp(base, highlight, t) ?? base;
    } else {
      // World-space synchronized diagonal shimmer wave (zero saveLayer!)
      final progress = anim.value;
      final scopeRect = _scope?.globalBounds;
      final Rect worldRef;
      if (scopeRect != null && scopeRect.width > 1.0 && scopeRect.height > 1.0) {
        final boneOrigin = localToGlobal(Offset.zero);
        final relDx = boneOrigin.dx - scopeRect.left;
        final relDy = boneOrigin.dy - scopeRect.top;
        worldRef = Rect.fromLTWH(
          offset.dx - relDx,
          offset.dy - relDy,
          scopeRect.width,
          scopeRect.height,
        );
      } else {
        worldRef = rect;
      }

      final bwFrac = _theme.bandWidthFraction.clamp(0.15, 0.85);
      final bandW = math.max(110.0, worldRef.width * bwFrac);
      final totalTravel = worldRef.width + bandW * 2.0;
      final isRtl = _textDirection == TextDirection.rtl;
      final directedProgress = isRtl ? (1.0 - progress) : progress;
      final bandCenterX = -bandW + directedProgress * totalTravel;
      final tiltY = math.tan(_theme.angleRadians) * (bandW * 0.5);

      final p0 = Offset(
        worldRef.left + bandCenterX - bandW * 0.5,
        worldRef.top + worldRef.height * 0.5 - tiltY,
      );
      final p1 = Offset(
        worldRef.left + bandCenterX + bandW * 0.5,
        worldRef.top + worldRef.height * 0.5 + tiltY,
      );

      paint.shader = ui.Gradient.linear(
        p0,
        p1,
        <Color>[base, highlight, base],
        const <double>[0.0, 0.5, 1.0],
        TileMode.clamp,
      );
    }

    if (_isCircle) {
      final radius = size.shortestSide / 2.0;
      canvas.drawCircle(rect.center, radius, paint);
    } else {
      final resolvedRadius = (_borderRadius ??
              BorderRadius.circular(_theme.defaultBorderRadius))
          .resolve(_textDirection);
      canvas.drawRRect(resolvedRadius.toRRect(rect), paint);
    }
  }
}
