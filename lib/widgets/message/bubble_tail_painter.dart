import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../models/theav_theme.dart';

/// Resolved flat bubble surface styling (solid color, optional viewport-anchored
/// gradient, and optional selection tint overlay) shared across [MessageBubble],
/// [MediaAlbumWidget], [GroupedDocumentsBubble], [GroupedAudioBubble], and
/// theme preview widgets.
class BubbleSurfaceStyle {
  final Color backgroundColor;
  final List<Color>? gradientColors;
  final Color? selectionOverlayTint;

  const BubbleSurfaceStyle({
    required this.backgroundColor,
    this.gradientColors,
    this.selectionOverlayTint,
  });

  bool get hasGradient =>
      gradientColors != null && gradientColors!.length >= 2;

  static BubbleSurfaceStyle resolve({
    required ThemeData theme,
    required TheavThemeExtension? themeExt,
    required bool isMe,
    required bool isHighlighted,
  }) {
    final bool isDark = theme.brightness == Brightness.dark;
    final Color solid = isHighlighted
        ? (isMe
            ? (themeExt?.palette.chatBubbleOutgoingSelected ??
                theme.colorScheme.primary)
            : (themeExt?.palette.chatBubbleIncomingSelected ??
                theme.colorScheme.secondaryContainer))
        : (isMe
            ? (themeExt?.palette.chatBubbleOutgoing ??
                theme.colorScheme.primary)
            : (themeExt?.palette.chatBubbleIncoming ??
                theme.colorScheme.secondaryContainer));

    final List<Color>? explicitSelectedGrad = isMe
        ? themeExt?.palette.chatBubbleOutgoingSelectedGradient
        : themeExt?.palette.chatBubbleIncomingSelectedGradient;
    final List<Color>? baseGrad = isMe
        ? themeExt?.palette.chatBubbleOutgoingGradient
        : themeExt?.palette.chatBubbleIncomingGradient;

    final List<Color>? activeGrad = isHighlighted
        ? (explicitSelectedGrad ?? baseGrad)
        : baseGrad;
    final bool hasGrad = activeGrad != null && activeGrad.length >= 2;

    // Built-in themes rarely specify a separate *SelectedGradient; apply a
    // cohesive tint over the exact same unified bubble+tail Path so selected
    // gradient bubbles visibly respond to selection/highlight.
    final Color? overlayTint =
        (isHighlighted && hasGrad && explicitSelectedGrad == null)
            ? (isMe
                ? Colors.black.withValues(alpha: isDark ? 0.22 : 0.14)
                : theme.colorScheme.primary
                    .withValues(alpha: isDark ? 0.18 : 0.12))
            : null;

    return BubbleSurfaceStyle(
      backgroundColor: solid,
      gradientColors: hasGrad ? activeGrad : null,
      selectionOverlayTint: overlayTint,
    );
  }
}

/// Computes Theaver cluster corner radii for a message bubble or album.
///
/// External corners use [outerRadius] (`16dp` by default). On the author's side
/// (`right` when [isMe] is true, `left` otherwise), internal stacked corners
/// shrink to [innerRadius] (`6dp`), and the bottom author corner shrinks to
/// [tailCornerRadius] (`4dp`) when [isLastInCluster] and [hasTail] are true.
BorderRadius computeClusterBubbleBorderRadius({
  required bool isMe,
  required bool isFirstInCluster,
  required bool isLastInCluster,
  double outerRadius = 16.0,
  double innerRadius = 6.0,
  double tailCornerRadius = 4.0,
  bool hasTail = true,
}) {
  final double effOuter = math.max(0.0, outerRadius);
  final double effInner = math.min(effOuter, math.max(0.0, innerRadius));
  final double effTail = math.min(effInner, math.max(0.0, tailCornerRadius));

  final Radius outer = Radius.circular(effOuter);
  final Radius topAuthor = Radius.circular(isFirstInCluster ? effOuter : effInner);
  final Radius bottomAuthor = Radius.circular(
    isLastInCluster ? (hasTail ? effTail : effOuter) : effInner,
  );

  if (isMe) {
    return BorderRadius.only(
      topLeft: outer,
      bottomLeft: outer,
      topRight: topAuthor,
      bottomRight: bottomAuthor,
    );
  }
  return BorderRadius.only(
    topRight: outer,
    bottomRight: outer,
    topLeft: topAuthor,
    bottomLeft: bottomAuthor,
  );
}

/// Builds a single unified Telegram-style message bubble [Path] (body + smooth
/// C1-continuous teardrop tail) inside [rect] so solid fills, viewport-anchored
/// gradients, translucent glass fills, and selection tints all render in ONE
/// paint pass with zero seams, zero color mismatch, and zero corner overlap.
///
/// The tail protrudes up to [BubbleTailPainter.horizontalOutset] (`6.5dp`) past
/// the author edge (`rect.right` when [isMe], `rect.left` otherwise) and sits
/// flush on `rect.bottom`.
Path buildTelegramBubblePath(
  Rect rect,
  BorderRadius borderRadius, {
  required bool isMe,
  required bool hasTail,
}) {
  final double w = rect.width;
  final double h = rect.height;
  if (w <= 0.0 || h <= 0.0) {
    return Path();
  }

  // Resolve canonical radii where X = 0 is the outer edge and X = w is the
  // author edge (tail side). We build in canonical outgoing space and mirror
  // horizontally when !isMe for mathematically exact symmetry.
  double rTopOuter = math.max(0.0, isMe ? borderRadius.topLeft.x : borderRadius.topRight.x);
  double rTopAuthor = math.max(0.0, isMe ? borderRadius.topRight.x : borderRadius.topLeft.x);
  double rBottomOuter = math.max(0.0, isMe ? borderRadius.bottomLeft.x : borderRadius.bottomRight.x);
  double rBottomAuthor = math.max(0.0, isMe ? borderRadius.bottomRight.x : borderRadius.bottomLeft.x);

  final double maxCorner = math.max(
    math.max(rTopOuter, rTopAuthor),
    math.max(rBottomOuter, rBottomAuthor),
  );
  final bool drawTail = hasTail && w >= 8.0 && h >= 12.0 && maxCorner >= 2.0;

  // Clamp horizontal corner pairs to width.
  final double topSum = rTopOuter + rTopAuthor;
  if (topSum > w && topSum > 0) {
    final double k = w / topSum;
    rTopOuter *= k;
    rTopAuthor *= k;
  }
  if (!drawTail) {
    final double botSum = rBottomOuter + rBottomAuthor;
    if (botSum > w && botSum > 0) {
      final double k = w / botSum;
      rBottomOuter *= k;
      rBottomAuthor *= k;
    }
  } else {
    rBottomOuter = math.min(rBottomOuter, w * 0.5);
  }

  // Clamp vertical corner pairs to height so adjacent arcs never collide.
  final double outerVertSum = rTopOuter + rBottomOuter;
  if (outerVertSum > h && outerVertSum > 0) {
    final double k = h / outerVertSum;
    rTopOuter *= k;
    rBottomOuter *= k;
  }

  double tailH = 0.0;
  if (drawTail) {
    // Guarantee at least 6dp vertical room for the tail so even 30dp single-line
    // bubbles with bubbleRadius = 24dp never detach or step at the top-author arc.
    final double maxTopAuthor = math.max(0.0, h - 6.5);
    if (rTopAuthor > maxTopAuthor) {
      rTopAuthor = maxTopAuthor;
    }
    tailH = math.min(14.5, math.max(6.5, h - rTopAuthor));
  } else {
    final double authorVertSum = rTopAuthor + rBottomAuthor;
    if (authorVertSum > h && authorVertSum > 0) {
      final double k = h / authorVertSum;
      rTopAuthor *= k;
      rBottomAuthor *= k;
    }
  }

  final Path canonical = Path();
  canonical.moveTo(rTopOuter, 0.0);
  canonical.lineTo(w - rTopAuthor, 0.0);

  // Top-author corner
  if (rTopAuthor > 0.01) {
    canonical.arcToPoint(
      Offset(w, rTopAuthor),
      radius: Radius.circular(rTopAuthor),
      clockwise: true,
    );
  }

  if (drawTail) {
    final double scale = (tailH / 14.5).clamp(0.52, 1.0);
    final double outset = BubbleTailPainter.horizontalOutset * scale;
    final double tailStartY = h - tailH;

    // Straight author edge down to tail start (vertical tangent into sweep)
    if (tailStartY > rTopAuthor + 0.01) {
      canonical.lineTo(w, tailStartY);
    }

    // 1. Outward C1-smooth Telegram sweep from right wall to rounded tip start
    canonical.cubicTo(
      w,
      h - tailH * 0.44,
      w + outset * 0.36,
      h - tailH * 0.12,
      w + outset * 0.90,
      h - 1.25 * scale,
    );

    // 2. Softly rounded tip settling flush onto baseline y = h
    canonical.cubicTo(
      w + outset * 1.05,
      h - 0.72 * scale,
      w + outset * 0.98,
      h,
      w + outset * 0.68,
      h,
    );

    // 3. Classic Telegram underside scoop: horizontal tangent at tip, horizontal
    //    tangent at subtle 1.6dp neck apex, horizontal tangent into flat bottom.
    final double bottomJoinX = math.max(rBottomOuter, w - 10.5 * scale);
    final double neckSpan = math.max(2.0, (w + outset * 0.68) - bottomJoinX);
    final double apexX = bottomJoinX + neckSpan * 0.50;
    final double apexY = h - 1.65 * scale;

    canonical.cubicTo(
      w + outset * 0.22,
      h,
      apexX + neckSpan * 0.18,
      apexY,
      apexX,
      apexY,
    );
    canonical.cubicTo(
      apexX - neckSpan * 0.18,
      apexY,
      bottomJoinX + neckSpan * 0.16,
      h,
      bottomJoinX,
      h,
    );

    // Remaining flat bottom edge
    if (bottomJoinX > rBottomOuter + 0.01) {
      canonical.lineTo(rBottomOuter, h);
    }
  } else {
    canonical.lineTo(w, h - rBottomAuthor);
    if (rBottomAuthor > 0.01) {
      canonical.arcToPoint(
        Offset(w - rBottomAuthor, h),
        radius: Radius.circular(rBottomAuthor),
        clockwise: true,
      );
    }
    canonical.lineTo(rBottomOuter, h);
  }

  // Bottom-outer corner
  if (rBottomOuter > 0.01) {
    canonical.arcToPoint(
      Offset(0.0, h - rBottomOuter),
      radius: Radius.circular(rBottomOuter),
      clockwise: true,
    );
  }

  canonical.lineTo(0.0, rTopOuter);

  // Top-outer corner
  if (rTopOuter > 0.01) {
    canonical.arcToPoint(
      Offset(rTopOuter, 0.0),
      radius: Radius.circular(rTopOuter),
      clockwise: true,
    );
  }
  canonical.close();

  final Matrix4 transform = isMe
      ? Matrix4.translationValues(rect.left, rect.top, 0.0)
      : (Matrix4.translationValues(rect.right, rect.top, 0.0)
        ..scaleByDouble(-1.0, 1.0, 1.0, 1.0));
  return canonical.transform(transform.storage);
}

/// Vector [CustomPainter] that draws a Theaver curved message tail on
/// the bottom author corner of the last bubble in a cluster.
///
/// Designed for a `10 x 16` box positioned `6dp` outside the bubble's author
/// edge (`right: -6.0` for outgoing, `left: -6.0` for incoming) at `bottom: 0.0`.
class BubbleTailPainter extends CustomPainter {
  final Color color;
  final bool isMe;
  final double cornerRadius;

  static const Size defaultSize = Size(10.5, 16.0);
  static const double horizontalOutset = 6.5;

  const BubbleTailPainter({
    required this.color,
    required this.isMe,
    this.cornerRadius = 4.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (color.a <= 0.0 || size.width <= 0 || size.height <= 0) return;

    canvas.save();
    if (!isMe) {
      canvas.translate(size.width, 0.0);
      canvas.scale(-1.0, 1.0);
    }

    final double sx = size.width / defaultSize.width;
    final double sy = size.height / defaultSize.height;
    canvas.scale(sx, sy);

    const double bodyX = 4.0;
    final double r = cornerRadius.clamp(0.0, 4.0);
    final bool isOpaque = color.a >= 0.99;

    final Path path = Path()
      ..moveTo(bodyX, 3.0)
      ..cubicTo(bodyX, 9.2, 5.8, 13.0, 9.25, 14.55)
      ..cubicTo(10.1, 14.95, 9.85, 16.0, 8.95, 16.0)
      ..lineTo(0.0, 16.0);

    if (isOpaque) {
      // Slight overlap behind opaque bubbles eliminates subpixel seams on
      // fractional DPR displays.
      path
        ..lineTo(0.0, 11.5)
        ..lineTo(bodyX - 0.8, 3.0);
    } else {
      // Match the outer corner fillet exactly for translucent bubbles so there
      // is no double-alpha overlap.
      if (r > 0.0) {
        path.arcToPoint(
          Offset(bodyX, 16.0 - r),
          radius: Radius.circular(r),
          clockwise: false,
        );
      }
      path.lineTo(bodyX, 3.0);
    }
    path.close();

    final Paint paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant BubbleTailPainter oldDelegate) {
    return oldDelegate.color != color ||
        oldDelegate.isMe != isMe ||
        oldDelegate.cornerRadius != cornerRadius;
  }
}
