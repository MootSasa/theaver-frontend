import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../models/media_album.dart';

/// Position and corner radii for an item inside an album mosaic.
class AlbumTilePosition {
  final double left;
  final double top;
  final double width;
  final double height;
  final BorderRadius borderRadius;

  const AlbumTilePosition({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.borderRadius,
  });
}

/// Complete aspect-ratio-aware layout result for a visual album mosaic.
class AlbumLayoutResult {
  final double totalWidth;
  final double totalHeight;
  final List<AlbumTilePosition> positions;

  const AlbumLayoutResult({
    required this.totalWidth,
    required this.totalHeight,
    required this.positions,
  });
}

/// Calculates Telegram-style proportional mosaic layouts for 2 to 10 media items
/// based on each item's real aspect ratio.
class MediaAlbumLayoutCalculator {
  static const double spacing = 2.0;
  static const double outerRadius = 14.0;

  static AlbumTilePosition _makeTile({
    required double x,
    required double y,
    required double w,
    required double h,
    bool isTop = false,
    bool isBottom = false,
    bool isLeft = false,
    bool isRight = false,
  }) {
    return AlbumTilePosition(
      left: x,
      top: y,
      width: math.max(1.0, w),
      height: math.max(1.0, h),
      borderRadius: BorderRadius.only(
        topLeft:
            (isTop && isLeft) ? const Radius.circular(outerRadius) : Radius.zero,
        topRight: (isTop && isRight)
            ? const Radius.circular(outerRadius)
            : Radius.zero,
        bottomLeft: (isBottom && isLeft)
            ? const Radius.circular(outerRadius)
            : Radius.zero,
        bottomRight: (isBottom && isRight)
            ? const Radius.circular(outerRadius)
            : Radius.zero,
      ),
    );
  }

  static double _clampedAspect(MediaAlbumItem item) =>
      item.aspectRatio.clamp(0.45, 2.4);

  /// Computes both the optimal container height and exact tile rectangles for
  /// 2–10 items inside [maxWidth], preserving each item's aspect ratio as closely
  /// as possible (Telegram mosaic algorithm).
  static AlbumLayoutResult computeLayout({
    required List<MediaAlbumItem> items,
    required double maxWidth,
    required bool isMe,
    double? maxHeight,
  }) {
    final count = items.length.clamp(2, 10);
    final sliced = items.take(count).toList(growable: false);
    final ratios = sliced.map(_clampedAspect).toList(growable: false);

    AlbumLayoutResult result;
    if (count == 2) {
      result = _layoutTwo(ratios, maxWidth);
    } else if (count == 3) {
      result = _layoutThree(ratios, maxWidth);
    } else if (count == 4) {
      result = _layoutFour(ratios, maxWidth);
    } else {
      result = _layoutRowsOptimal(ratios, maxWidth);
    }

    final double effectiveMaxHeight =
        maxHeight ?? math.min(maxWidth * 1.25, 420.0);
    if (effectiveMaxHeight > 0 && result.totalHeight > effectiveMaxHeight) {
      return _scaleVerticallyPreservingGaps(result, effectiveMaxHeight);
    }
    return result;
  }

  /// Scales [layout] vertically to [targetHeight] while keeping every interior
  /// horizontal seam at an exact [spacing] (`2.0dp`) width so vertical gaps
  /// match horizontal gaps without subpixel thinning.
  static AlbumLayoutResult _scaleVerticallyPreservingGaps(
    AlbumLayoutResult layout,
    double targetHeight,
  ) {
    if (layout.totalHeight <= 0 || targetHeight <= 0) return layout;
    final double scaleY = targetHeight / layout.totalHeight;
    const double halfGap = spacing * 0.5;
    const double eps = 0.5;
    return AlbumLayoutResult(
      totalWidth: layout.totalWidth,
      totalHeight: targetHeight,
      positions: layout.positions.map((pos) {
        final bool touchesTop = pos.top <= eps;
        final bool touchesBottom =
            (pos.top + pos.height) >= layout.totalHeight - eps;
        final double newTop = touchesTop
            ? 0.0
            : ((pos.top - halfGap) * scaleY + halfGap)
                .clamp(0.0, targetHeight);
        final double newBottom = touchesBottom
            ? targetHeight
            : ((pos.top + pos.height + halfGap) * scaleY - halfGap)
                .clamp(newTop + 1.0, targetHeight);
        return AlbumTilePosition(
          left: pos.left,
          top: newTop,
          width: pos.width,
          height: math.max(1.0, newBottom - newTop),
          borderRadius: pos.borderRadius,
        );
      }).toList(growable: false),
    );
  }

  /// Backward-compatible API computing tile positions scaled to a fixed
  /// [totalWidth] x [totalHeight] box.
  static List<AlbumTilePosition> computePositions({
    required List<MediaAlbumItem> items,
    required double totalWidth,
    required double totalHeight,
    required bool isMe,
  }) {
    final layout = computeLayout(
      items: items,
      maxWidth: totalWidth,
      isMe: isMe,
      maxHeight: totalHeight,
    );
    if (layout.totalHeight <= 0 ||
        (layout.totalHeight - totalHeight).abs() < 0.5) {
      return layout.positions;
    }
    return _scaleVerticallyPreservingGaps(layout, totalHeight).positions;
  }

  static AlbumLayoutResult _layoutTwo(List<double> r, double w) {
    final a0 = r[0];
    final a1 = r[1];
    final bothWide = a0 >= 1.4 && a1 >= 1.4;
    if (bothWide) {
      // 2 stacked landscape rows with heights proportional to 1/a_i
      final rawH0 = (w / a0).clamp(w * 0.28, w * 0.62);
      final rawH1 = (w / a1).clamp(w * 0.28, w * 0.62);
      final totalH = (rawH0 + rawH1 + spacing).clamp(w * 0.6, w * 1.24);
      final availH = totalH - spacing;
      final h0 = availH * (rawH0 / (rawH0 + rawH1));
      final h1 = availH - h0;
      return AlbumLayoutResult(
        totalWidth: w,
        totalHeight: totalH,
        positions: [
          _makeTile(
            x: 0,
            y: 0,
            w: w,
            h: h0,
            isTop: true,
            isLeft: true,
            isRight: true,
          ),
          _makeTile(
            x: 0,
            y: h0 + spacing,
            w: w,
            h: h1,
            isBottom: true,
            isLeft: true,
            isRight: true,
          ),
        ],
      );
    }

    // 2 side-by-side columns with proportional widths
    final availW = w - spacing;
    final ratioShare = (a0 / (a0 + a1)).clamp(0.35, 0.65);
    final w0 = availW * ratioShare;
    final w1 = availW - w0;
    final idealH = (availW / (a0 + a1)).clamp(w * 0.48, w * 1.12);
    return AlbumLayoutResult(
      totalWidth: w,
      totalHeight: idealH,
      positions: [
        _makeTile(
          x: 0,
          y: 0,
          w: w0,
          h: idealH,
          isTop: true,
          isBottom: true,
          isLeft: true,
        ),
        _makeTile(
          x: w0 + spacing,
          y: 0,
          w: w1,
          h: idealH,
          isTop: true,
          isBottom: true,
          isRight: true,
        ),
      ],
    );
  }

  static AlbumLayoutResult _layoutThree(List<double> r, double w) {
    final a0 = r[0];
    final a1 = r[1];
    final a2 = r[2];
    if (a0 >= 1.25) {
      // 1 wide hero on top, 2 side-by-side below
      final availW = w - spacing;
      final hTop = (w / a0).clamp(w * 0.36, w * 0.62);
      final hBot = (availW / (a1 + a2)).clamp(w * 0.28, w * 0.54);
      final totalH = (hTop + spacing + hBot).clamp(w * 0.68, w * 1.22);
      final scale = (totalH - spacing) / (hTop + hBot);
      final topH = hTop * scale;
      final botH = totalH - spacing - topH;
      final share1 = (a1 / (a1 + a2)).clamp(0.35, 0.65);
      final w1 = availW * share1;
      final w2 = availW - w1;
      return AlbumLayoutResult(
        totalWidth: w,
        totalHeight: totalH,
        positions: [
          _makeTile(
            x: 0,
            y: 0,
            w: w,
            h: topH,
            isTop: true,
            isLeft: true,
            isRight: true,
          ),
          _makeTile(
            x: 0,
            y: topH + spacing,
            w: w1,
            h: botH,
            isBottom: true,
            isLeft: true,
          ),
          _makeTile(
            x: w1 + spacing,
            y: topH + spacing,
            w: w2,
            h: botH,
            isBottom: true,
            isRight: true,
          ),
        ],
      );
    }

    // 1 tall hero on left, 2 stacked on right
    final availW = w - spacing;
    final rightCombinedRatio = 1.0 / ((1.0 / a1) + (1.0 / a2));
    final leftShare = (a0 / (a0 + rightCombinedRatio)).clamp(0.50, 0.66);
    final leftW = availW * leftShare;
    final rightW = availW - leftW;
    final totalH = (leftW / a0).clamp(w * 0.66, w * 1.18);
    final availH = totalH - spacing;
    final r1Inv = 1.0 / a1;
    final r2Inv = 1.0 / a2;
    final topRightShare = (r1Inv / (r1Inv + r2Inv)).clamp(0.35, 0.65);
    final rightH0 = availH * topRightShare;
    final rightH1 = availH - rightH0;

    return AlbumLayoutResult(
      totalWidth: w,
      totalHeight: totalH,
      positions: [
        _makeTile(
          x: 0,
          y: 0,
          w: leftW,
          h: totalH,
          isTop: true,
          isBottom: true,
          isLeft: true,
        ),
        _makeTile(
          x: leftW + spacing,
          y: 0,
          w: rightW,
          h: rightH0,
          isTop: true,
          isRight: true,
        ),
        _makeTile(
          x: leftW + spacing,
          y: rightH0 + spacing,
          w: rightW,
          h: rightH1,
          isBottom: true,
          isRight: true,
        ),
      ],
    );
  }

  static AlbumLayoutResult _layoutFour(List<double> r, double w) {
    final a0 = r[0];
    if (a0 >= 1.35) {
      return _buildRowPartitionLayout(r, w, const [1, 3]);
    }
    if (a0 <= 0.78) {
      // 1 tall hero left + 3 stacked on right
      final availW = w - spacing;
      final rightStackRatio =
          1.0 / ((1.0 / r[1]) + (1.0 / r[2]) + (1.0 / r[3]));
      final leftShare = (a0 / (a0 + rightStackRatio)).clamp(0.52, 0.66);
      final leftW = availW * leftShare;
      final rightW = availW - leftW;
      final totalH = (leftW / a0).clamp(w * 0.76, w * 1.24);
      final availH = totalH - 2 * spacing;
      final invs = [1.0 / r[1], 1.0 / r[2], 1.0 / r[3]];
      final sumInv = invs[0] + invs[1] + invs[2];
      final h0 = (availH * (invs[0] / sumInv)).clamp(availH * 0.24, availH * 0.46);
      final h1 = (availH * (invs[1] / sumInv)).clamp(availH * 0.24, availH * 0.46);
      final h2 = math.max(availH * 0.20, availH - h0 - h1);
      final norm = availH / (h0 + h1 + h2);
      final rh0 = h0 * norm;
      final rh1 = h1 * norm;
      final rh2 = availH - rh0 - rh1;

      return AlbumLayoutResult(
        totalWidth: w,
        totalHeight: totalH,
        positions: [
          _makeTile(
            x: 0,
            y: 0,
            w: leftW,
            h: totalH,
            isTop: true,
            isBottom: true,
            isLeft: true,
          ),
          _makeTile(
            x: leftW + spacing,
            y: 0,
            w: rightW,
            h: rh0,
            isTop: true,
            isRight: true,
          ),
          _makeTile(
            x: leftW + spacing,
            y: rh0 + spacing,
            w: rightW,
            h: rh1,
            isRight: true,
          ),
          _makeTile(
            x: leftW + spacing,
            y: rh0 + rh1 + 2 * spacing,
            w: rightW,
            h: rh2,
            isBottom: true,
            isRight: true,
          ),
        ],
      );
    }
    return _buildRowPartitionLayout(r, w, const [2, 2]);
  }

  static AlbumLayoutResult _layoutRowsOptimal(List<double> r, double w) {
    final candidates = switch (r.length) {
      5 => const <List<int>>[
          [2, 3],
          [3, 2],
        ],
      6 => const <List<int>>[
          [3, 3],
          [2, 2, 2],
          [1, 2, 3],
        ],
      7 => const <List<int>>[
          [1, 3, 3],
          [2, 2, 3],
          [2, 3, 2],
        ],
      8 => const <List<int>>[
          [2, 3, 3],
          [3, 2, 3],
          [3, 3, 2],
        ],
      9 => const <List<int>>[
          [3, 3, 3],
        ],
      _ => const <List<int>>[
          [2, 3, 3, 2],
          [2, 4, 4],
          [3, 3, 4],
        ],
    };

    AlbumLayoutResult? best;
    double bestScore = double.infinity;
    for (final partition in candidates) {
      final candidate = _buildRowPartitionLayout(r, w, partition);
      final score = _distortionScore(candidate, r, w);
      if (score < bestScore) {
        bestScore = score;
        best = candidate;
      }
    }
    return best ?? _buildRowPartitionLayout(r, w, candidates.first);
  }

  static double _distortionScore(
    AlbumLayoutResult layout,
    List<double> targetRatios,
    double maxWidth,
  ) {
    double penalty = 0.0;
    for (int i = 0; i < layout.positions.length && i < targetRatios.length; i++) {
      final p = layout.positions[i];
      final actual = p.width / math.max(1.0, p.height);
      final target = targetRatios[i];
      final logDiff = math.log(actual / target).abs();
      penalty += logDiff * logDiff;
    }
    // Slight preference for compact overall aspect ratio around 0.9–1.15
    final overallRatio = layout.totalHeight / math.max(1.0, maxWidth);
    if (overallRatio > 1.25) {
      penalty += (overallRatio - 1.25) * 1.4;
    }
    return penalty;
  }

  static AlbumLayoutResult _buildRowPartitionLayout(
    List<double> r,
    double w,
    List<int> rowCounts,
  ) {
    final rawRowHeights = <double>[];
    final rowSlices = <List<double>>[];
    int cursor = 0;
    for (final count in rowCounts) {
      final end = math.min(r.length, cursor + count);
      if (cursor >= end) break;
      final slice = r.sublist(cursor, end);
      cursor = end;
      rowSlices.add(slice);
      final availW = w - (slice.length - 1) * spacing;
      final sumR = slice.fold<double>(0.0, (acc, v) => acc + v);
      final idealH = (availW / math.max(0.25, sumR)).clamp(w * 0.22, w * 0.60);
      rawRowHeights.add(idealH);
    }

    final totalSpacingH = math.max(0, rowSlices.length - 1) * spacing;
    final rawTotalH =
        rawRowHeights.fold<double>(0.0, (a, b) => a + b) + totalSpacingH;
    final clampedTotalH = rawTotalH.clamp(w * 0.58, w * 1.36);
    final rawContentH = math.max(1.0, rawTotalH - totalSpacingH);
    final targetContentH = math.max(1.0, clampedTotalH - totalSpacingH);
    final heightScale = targetContentH / rawContentH;

    final positions = <AlbumTilePosition>[];
    double y = 0.0;
    for (int rowIdx = 0; rowIdx < rowSlices.length; rowIdx++) {
      final slice = rowSlices[rowIdx];
      final isFirstRow = rowIdx == 0;
      final isLastRow = rowIdx == rowSlices.length - 1;
      final rowH = isLastRow
          ? math.max(1.0, clampedTotalH - y)
          : rawRowHeights[rowIdx] * heightScale;

      final availW = w - (slice.length - 1) * spacing;
      final minTileW = availW * (slice.length >= 4 ? 0.16 : 0.22);
      final sumR = slice.fold<double>(0.0, (acc, v) => acc + v);
      final rawWidths = slice
          .map((ratio) => math.max(minTileW, availW * (ratio / sumR)))
          .toList();
      final sumRawW = rawWidths.fold<double>(0.0, (a, b) => a + b);
      final widthNorm = availW / math.max(1.0, sumRawW);

      double x = 0.0;
      for (int colIdx = 0; colIdx < slice.length; colIdx++) {
        final isFirstCol = colIdx == 0;
        final isLastCol = colIdx == slice.length - 1;
        final tileW = isLastCol
            ? math.max(1.0, w - x)
            : rawWidths[colIdx] * widthNorm;
        positions.add(
          _makeTile(
            x: x,
            y: y,
            w: tileW,
            h: rowH,
            isTop: isFirstRow,
            isBottom: isLastRow,
            isLeft: isFirstCol,
            isRight: isLastCol,
          ),
        );
        x += tileW + spacing;
      }
      y += rowH + spacing;
    }

    return AlbumLayoutResult(
      totalWidth: w,
      totalHeight: clampedTotalH,
      positions: positions,
    );
  }
}
