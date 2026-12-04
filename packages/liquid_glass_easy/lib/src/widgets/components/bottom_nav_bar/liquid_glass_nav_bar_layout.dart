/// Geometry shared between the bar shell, the bar lens, and the
/// moving selection pill of the liquid-glass bottom nav bar.
///
/// The animated bottom nav bar uses a dual liquid-glass pipeline: an
/// INNER view captures the wallpaper + bar capsule, and an OUTER
/// view composites the moving selection pill on top. The result is a
/// selection pill that refracts the bar capsule's own glass output
/// — the "morphing pill" feel.
///
/// Supports both uniform equal-width tabs ([itemWidths] == `null`) and
/// proportional variable-width tabs ([itemWidths] supplied), where the
/// selection pill smoothly morphs both its horizontal position and width
/// to fit each item without overlapping neighboring labels.
class LiquidGlassTabBarLayout {
  final int itemCount;
  final double width;
  final double height;
  final double bottomMargin;
  final double padding;

  /// How much taller the moving selection pill is than the bar's
  /// inner cell height. A positive value makes the pill extend above
  /// and below the bar so it reads as a clear "raised" element.
  final double pillExtraHeight;

  /// The selection pill's width at rest when [itemWidths] is `null`.
  /// `null` makes it one cell, `(width - 2 * padding) / itemCount`, with
  /// every item centred in its cell.
  ///
  /// When set, the first and last items sit `padding + pillWidth / 2` in
  /// from the bar's ends and the items between share the rest of the row
  /// evenly, so the pill can be wider than an equal share.
  final double? restPillWidth;

  /// Optional per-item widths inside `width - padding * 2` (length must match
  /// [itemCount]). Normalized automatically to fill the inner row width so
  /// adjacent items never overlap and the selection pill hugs each item's
  /// exact width.
  final List<double>? itemWidths;

  const LiquidGlassTabBarLayout({
    required this.itemCount,
    this.width = 280,
    this.height = 64,
    this.bottomMargin = 28,
    this.padding = 6,
    this.pillExtraHeight = 36,
    this.restPillWidth,
    this.itemWidths,
  });

  bool get hasVariableWidths =>
      itemWidths != null &&
      itemWidths!.length == itemCount &&
      itemCount > 0;

  double get _rowWidth => (width - padding * 2).clamp(0.0, double.infinity);

  double get _variableScale {
    final widths = itemWidths;
    if (widths == null || widths.isEmpty) return 1.0;
    double sum = 0.0;
    for (final w in widths) {
      if (w > 0) sum += w;
    }
    if (sum <= 0 || _rowWidth <= 0) return 1.0;
    return _rowWidth / sum;
  }

  double get cellWidth => itemCount > 0 ? _rowWidth / itemCount : 0;
  double get cellHeight => height - padding * 2;

  /// The selection pill's default width at rest, never wider than the row.
  double get pillWidth =>
      restPillWidth?.clamp(0.0, _rowWidth) ?? cellWidth;
  double get pillHeight => cellHeight + pillExtraHeight;

  /// Exact width of item [index] inside the inner row.
  double itemWidth(int index) {
    if (!hasVariableWidths) return pillWidth;
    final i = index.clamp(0, itemCount - 1);
    final raw = itemWidths![i];
    return (raw > 0 ? raw : 1.0) * _variableScale;
  }

  /// Left edge of item [index] from the start of the inner row (inside [padding]).
  double itemLeft(int index) {
    final i = index.clamp(0, itemCount - 1);
    if (!hasVariableWidths) return i * itemStep;
    final scale = _variableScale;
    double x = 0.0;
    for (int k = 0; k < i; k++) {
      final raw = itemWidths![k];
      x += (raw > 0 ? raw : 1.0) * scale;
    }
    return x;
  }

  /// Horizontal center of item [index] from the start of the inner row.
  double itemCenter(int index) => itemLeft(index) + itemWidth(index) / 2;

  /// The average distance between neighbouring items' centres.
  double get itemStep {
    if (itemCount <= 1) return 0;
    if (!hasVariableWidths) {
      return (_rowWidth - pillWidth) / (itemCount - 1);
    }
    return (itemCenter(itemCount - 1) - itemCenter(0)) / (itemCount - 1);
  }

  /// Interpolated resting pill width at fractional index [frac].
  double pillWidthAt(double frac) {
    if (!hasVariableWidths) return pillWidth;
    if (itemCount == 1) return itemWidth(0);
    if (frac <= 0) return itemWidth(0);
    final last = itemCount - 1;
    if (frac >= last) return itemWidth(last);
    final i0 = frac.floor();
    final i1 = i0 + 1;
    final t = frac - i0;
    final w0 = itemWidth(i0);
    final w1 = itemWidth(i1);
    return w0 + (w1 - w0) * t;
  }

  /// Interpolated pill center X from the start of the inner row at [frac].
  double pillCenterAt(double frac) {
    if (!hasVariableWidths) {
      return frac * itemStep + pillWidth / 2;
    }
    if (itemCount == 1) return itemCenter(0);
    final last = itemCount - 1;
    if (frac <= 0) {
      final step0 = itemCenter(1) - itemCenter(0);
      return itemCenter(0) + frac * step0;
    }
    if (frac >= last) {
      final stepLast = itemCenter(last) - itemCenter(last - 1);
      return itemCenter(last) + (frac - last) * stepLast;
    }
    final i0 = frac.floor();
    final i1 = i0 + 1;
    final t = frac - i0;
    final c0 = itemCenter(i0);
    final c1 = itemCenter(i1);
    return c0 + (c1 - c0) * t;
  }

  /// Where the pill's left edge sits at fractional index [frac], from the
  /// start of the row (inside [padding]).
  double pillOffset(double frac) {
    if (!hasVariableWidths) return frac * itemStep;
    return pillCenterAt(frac) - pillWidthAt(frac) / 2;
  }

  /// The fractional index whose pill is centred at [rowX], from the start
  /// of the row (inside [padding]), clamped to the items.
  double fracAt(double rowX) {
    if (itemCount < 2) return 0;
    if (!hasVariableWidths) {
      if (itemStep <= 0) return 0;
      return ((rowX - pillWidth / 2) / itemStep)
          .clamp(0.0, (itemCount - 1).toDouble());
    }
    final cFirst = itemCenter(0);
    if (rowX <= cFirst) return 0.0;
    final last = itemCount - 1;
    final cLast = itemCenter(last);
    if (rowX >= cLast) return last.toDouble();
    for (int i = 0; i < last; i++) {
      final c0 = itemCenter(i);
      final c1 = itemCenter(i + 1);
      if (rowX <= c1) {
        final span = c1 - c0;
        if (span <= 0) return i.toDouble();
        return i + ((rowX - c0) / span).clamp(0.0, 1.0);
      }
    }
    return last.toDouble();
  }

  /// The item at [rowX], from the start of the row.
  int indexAt(double rowX) {
    if (itemCount <= 1) return 0;
    if (!hasVariableWidths) return fracAt(rowX).round();
    if (rowX <= 0) return 0;
    double cursor = 0.0;
    for (int i = 0; i < itemCount; i++) {
      cursor += itemWidth(i);
      if (rowX < cursor || i == itemCount - 1) {
        return i;
      }
    }
    return itemCount - 1;
  }

  LiquidGlassTabBarLayout copyWith({
    int? itemCount,
    double? width,
    double? height,
    double? bottomMargin,
    double? padding,
    double? pillExtraHeight,
    double? restPillWidth,
    List<double>? itemWidths,
  }) {
    return LiquidGlassTabBarLayout(
      itemCount: itemCount ?? this.itemCount,
      width: width ?? this.width,
      height: height ?? this.height,
      bottomMargin: bottomMargin ?? this.bottomMargin,
      padding: padding ?? this.padding,
      pillExtraHeight: pillExtraHeight ?? this.pillExtraHeight,
      restPillWidth: restPillWidth ?? this.restPillWidth,
      itemWidths: itemWidths ?? this.itemWidths,
    );
  }
}
