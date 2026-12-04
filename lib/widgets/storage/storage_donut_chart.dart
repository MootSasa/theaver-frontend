import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/cache_service.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/privacy_visual_tokens.dart';

/// One slice of [StorageDonutChart].
class StorageDonutSegment {
  final String key;
  final String label;
  final int bytes;
  final int fileCount;
  final Color color;
  final bool selected;

  const StorageDonutSegment({
    required this.key,
    required this.label,
    required this.bytes,
    required this.fileCount,
    required this.color,
    this.selected = true,
  });
}

/// Interactive Telegram-inspired animated donut chart for Storage Usage.
///
/// - Smoothly animates sweep changes when categories are toggled on/off.
/// - Tapping any arc highlights that slice and shows its exact label & size in
///   the center; tapping again or tapping the center restores the total readout.
class StorageDonutChart extends StatefulWidget {
  final List<StorageDonutSegment> segments;
  final String centerSubtitle;
  final String emptyLabel;
  final double size;
  final ValueChanged<String?>? onSegmentFocused;

  const StorageDonutChart({
    super.key,
    required this.segments,
    required this.centerSubtitle,
    required this.emptyLabel,
    this.size = 196,
    this.onSegmentFocused,
  });

  @override
  State<StorageDonutChart> createState() => _StorageDonutChartState();
}

class _StorageDonutChartState extends State<StorageDonutChart> {
  String? _focusedKey;
  List<({String key, double startAngle, double sweepAngle})> _hitArcs = const [];

  StorageDonutSegment? get _focusedSegment {
    if (_focusedKey == null) return null;
    for (final seg in widget.segments) {
      if (seg.key == _focusedKey && seg.selected && seg.bytes > 0) {
        return seg;
      }
    }
    return null;
  }

  void _handleTapUp(TapUpDetails details) {
    final center = Offset(widget.size / 2, widget.size / 2);
    final delta = details.localPosition - center;
    final radius = delta.distance;
    final outerR = widget.size / 2;
    final innerR = outerR - 34;

    if (radius < innerR || radius > outerR + 6) {
      if (_focusedKey != null) {
        HapticUtils.selection();
        setState(() => _focusedKey = null);
        widget.onSegmentFocused?.call(null);
      }
      return;
    }

    // Normalize angle so 0 starts at top (-pi/2) clockwise in [0, 2*pi)
    var angle = math.atan2(delta.dy, delta.dx) + math.pi / 2;
    if (angle < 0) angle += math.pi * 2;

    for (final arc in _hitArcs) {
      if (angle >= arc.startAngle && angle <= arc.startAngle + arc.sweepAngle) {
        HapticUtils.selection();
        final next = _focusedKey == arc.key ? null : arc.key;
        setState(() => _focusedKey = next);
        widget.onSegmentFocused?.call(next);
        return;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final duration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 340);

    final activeSegments =
        widget.segments.where((s) => s.selected && s.bytes > 0).toList();
    final totalSelectedBytes =
        activeSegments.fold<int>(0, (sum, s) => sum + s.bytes);

    // Precompute hit arcs for tap detection
    final computedArcs = <({String key, double startAngle, double sweepAngle})>[];
    if (totalSelectedBytes > 0) {
      const double minSweep = 0.08;
      final rawSweeps = <double>[];
      for (final seg in activeSegments) {
        final frac = seg.bytes / totalSelectedBytes;
        rawSweeps.add(math.max(frac * math.pi * 2, minSweep));
      }
      final sumRaw = rawSweeps.fold<double>(0, (a, b) => a + b);
      final scale = sumRaw > 0 ? (math.pi * 2) / sumRaw : 1.0;
      double cursor = 0;
      for (int i = 0; i < activeSegments.length; i++) {
        final sweep = rawSweeps[i] * scale;
        computedArcs.add((
          key: activeSegments[i].key,
          startAngle: cursor,
          sweepAngle: sweep,
        ));
        cursor += sweep;
      }
    }
    _hitArcs = computedArcs;

    final focused = _focusedSegment;
    final displayBytes = focused?.bytes ?? totalSelectedBytes;
    final displayValue = CacheService.formatBytes(displayBytes);
    final displaySub = focused != null
        ? focused.label
        : (totalSelectedBytes > 0 ? widget.centerSubtitle : widget.emptyLabel);
    final accentColor = focused?.color ?? palette.textPrimary;

    return Center(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: _handleTapUp,
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0.0, end: 1.0),
            duration: duration,
            curve: Curves.easeOutCubic,
            builder: (context, progress, child) {
              return CustomPaint(
                painter: _StorageDonutPainter(
                  segments: activeSegments,
                  arcs: computedArcs,
                  focusedKey: focused?.key,
                  progress: progress,
                  trackColor: isDark
                      ? Colors.white.withValues(alpha: 0.08)
                      : Colors.black.withValues(alpha: 0.07),
                ),
                child: child,
              );
            },
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 28),
                child: AnimatedSwitcher(
                  duration: PrivacyPastelPalette.motionDuration(
                    context,
                    milliseconds: 180,
                  ),
                  child: Column(
                    key: ValueKey('${focused?.key ?? 'total'}_$displayValue'),
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        displayValue,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 25,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.5,
                          color: accentColor,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        displaySub,
                        maxLines: 2,
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: palette.textSecondary,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StorageDonutPainter extends CustomPainter {
  final List<StorageDonutSegment> segments;
  final List<({String key, double startAngle, double sweepAngle})> arcs;
  final String? focusedKey;
  final double progress;
  final Color trackColor;

  _StorageDonutPainter({
    required this.segments,
    required this.arcs,
    required this.focusedKey,
    required this.progress,
    required this.trackColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const strokeWidth = 18.0;
    final radius = (math.min(size.width, size.height) - strokeWidth - 8) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = trackColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, trackPaint);

    if (segments.isEmpty || arcs.isEmpty) return;

    final double gapRadians = segments.length > 1 ? 0.06 : 0.0;

    for (int i = 0; i < segments.length && i < arcs.length; i++) {
      final seg = segments[i];
      final arc = arcs[i];
      final isFocused = focusedKey == null || focusedKey == seg.key;
      final isHighlighted = focusedKey == seg.key;

      final sweep = math.max(0.02, (arc.sweepAngle - gapRadians) * progress);
      final start = -math.pi / 2 + arc.startAngle + (gapRadians / 2);

      final paint = Paint()
        ..color = isFocused ? seg.color : seg.color.withValues(alpha: 0.28)
        ..style = PaintingStyle.stroke
        ..strokeWidth = isHighlighted ? strokeWidth + 3.5 : strokeWidth
        ..strokeCap = StrokeCap.round;

      canvas.drawArc(rect, start, sweep, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StorageDonutPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.focusedKey != focusedKey ||
        oldDelegate.segments != segments ||
        oldDelegate.trackColor != trackColor;
  }
}
