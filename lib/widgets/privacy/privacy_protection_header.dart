import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import 'privacy_visual_tokens.dart';

/// Compact interactive protection status header for the unified
/// Privacy & Security screen:
/// - Card surface, pills, and CTA harmonize with the active app theme (`palette.primary`).
/// - The 3-segment protection ring & shield communicate security level via 3 clean
///   tiers: Red (0–1/3), Yellow (2/3), and Green (3/3).
class PrivacyProtectionHeader extends StatelessWidget {
  final bool emailVerified;
  final bool twoFactorEnabled;
  final bool passcodeEnabled;
  final VoidCallback onSetupEmail;
  final VoidCallback onSetupTwoFactor;
  final VoidCallback onSetupPasscode;

  const PrivacyProtectionHeader({
    super.key,
    required this.emailVerified,
    required this.twoFactorEnabled,
    required this.passcodeEnabled,
    required this.onSetupEmail,
    required this.onSetupTwoFactor,
    required this.onSetupPasscode,
  });

  int get _completedCount =>
      (emailVerified ? 1 : 0) +
      (twoFactorEnabled ? 1 : 0) +
      (passcodeEnabled ? 1 : 0);

  Color _ringLevelColor(bool isDark) {
    if (_completedCount >= 3) {
      // Level 3: Green
      return isDark ? const Color(0xFF6CE09C) : const Color(0xFF289D5C);
    }
    if (_completedCount == 2) {
      // Level 2: Yellow / Amber
      return isDark ? const Color(0xFFFFCA64) : const Color(0xFFD99A1E);
    }
    // Level 1 (0–1 of 3): Red
    return isDark ? const Color(0xFFFF7A85) : const Color(0xFFD94452);
  }

  ({String label, VoidCallback onTap})? _nextAction(AppLocalizations l10n) {
    if (!twoFactorEnabled) {
      return (
        label: l10n.translate('privacy_header_action_2fa'),
        onTap: onSetupTwoFactor,
      );
    }
    if (!emailVerified) {
      return (
        label: l10n.translate('privacy_header_action_email'),
        onTap: onSetupEmail,
      );
    }
    if (!passcodeEnabled) {
      return (
        label: l10n.translate('privacy_header_action_passcode'),
        onTap: onSetupPasscode,
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final style = TheavSurfaceStyle.of(context);
    final palette = style.palette;
    final isDark = style.isDark;

    final duration = PrivacyPastelPalette.motionDuration(
      context,
      milliseconds: 340,
    );
    final nextAction = _nextAction(l10n);
    final allDone = _completedCount == 3;
    final targetRingColor = _ringLevelColor(isDark);

    // Header panel styled cleanly with the active app theme color.
    final cardFill = style.isGlass
        ? Color.alphaBlend(
            palette.primary.withValues(alpha: isDark ? 0.07 : 0.05),
            palette.surface.withValues(alpha: isDark ? 0.74 : 0.86),
          )
        : Color.alphaBlend(
            palette.primary.withValues(alpha: isDark ? 0.085 : 0.06),
            palette.surface,
          );
    final ctaBg = palette.primary.withValues(alpha: isDark ? 0.18 : 0.12);

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: cardFill,
          borderRadius: BorderRadius.circular(22),
        ),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                RepaintBoundary(
                  child: SizedBox(
                    width: 60,
                    height: 60,
                    child: TweenAnimationBuilder<Color?>(
                      tween: ColorTween(end: targetRingColor),
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      builder: (context, animatedColor, _) {
                        final levelColor = animatedColor ?? targetRingColor;
                        return CustomPaint(
                          painter: _ProtectionRingPainter(
                            arc1Active: emailVerified,
                            arc2Active: twoFactorEnabled,
                            arc3Active: passcodeEnabled,
                            levelColor: levelColor,
                            trackColor: palette.onSurface
                                .withValues(alpha: isDark ? 0.11 : 0.08),
                            centerFill: levelColor
                                .withValues(alpha: isDark ? 0.18 : 0.13),
                            allActive: allDone,
                          ),
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AnimatedSwitcher(
                        duration: duration,
                        layoutBuilder: (currentChild, previousChildren) => Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            ...previousChildren,
                            if (currentChild != null) currentChild,
                          ],
                        ),
                        child: Text(
                          allDone
                              ? l10n.translate('privacy_header_all_set')
                              : l10n
                                  .translate('privacy_header_progress')
                                  .replaceAll('{count}', '$_completedCount'),
                          key: ValueKey<int>(_completedCount),
                          style: TextStyle(
                            color: palette.onSurface,
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            height: 1.2,
                          ),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        allDone
                            ? l10n.translate('privacy_header_all_set_subtitle')
                            : l10n.translate('privacy_header_improve_subtitle'),
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 13,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // Single balanced row of 3 interactive theme-tinted measure pills.
            Row(
              children: [
                Expanded(
                  child: _MeasurePill(
                    label: l10n.translate('privacy_pill_2fa'),
                    active: twoFactorEnabled,
                    onTap: onSetupTwoFactor,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _MeasurePill(
                    label: l10n.translate('privacy_pill_email'),
                    active: emailVerified,
                    onTap: onSetupEmail,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _MeasurePill(
                    label: l10n.translate('privacy_pill_passcode'),
                    active: passcodeEnabled,
                    onTap: onSetupPasscode,
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: duration,
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: nextAction == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Material(
                        color: ctaBg,
                        borderRadius: BorderRadius.circular(14),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            HapticUtils.tap();
                            nextAction.onTap();
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    nextAction.label,
                                    style: TextStyle(
                                      color: palette.primary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                iconoir.NavArrowRight(
                                  width: 17,
                                  height: 17,
                                  color: palette.primary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MeasurePill extends StatelessWidget {
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _MeasurePill({
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = active
        ? palette.primary.withValues(alpha: isDark ? 0.20 : 0.13)
        : palette.onSurface.withValues(alpha: isDark ? 0.075 : 0.05);
    final fg = active ? palette.primary : palette.subtext;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(999),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticUtils.tap();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.max,
            children: [
              if (active)
                iconoir.Check(width: 13, height: 13, color: fg)
              else
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: palette.subtext.withValues(alpha: 0.55),
                  ),
                ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 12.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProtectionRingPainter extends CustomPainter {
  final bool arc1Active;
  final bool arc2Active;
  final bool arc3Active;
  final Color levelColor;
  final Color trackColor;
  final Color centerFill;
  final bool allActive;

  const _ProtectionRingPainter({
    required this.arc1Active,
    required this.arc2Active,
    required this.arc3Active,
    required this.levelColor,
    required this.trackColor,
    required this.centerFill,
    required this.allActive,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2 - 4;
    const strokeW = 4.8;
    const gap = 0.24;
    const segSweep = (math.pi * 2 - gap * 3) / 3;

    // Soft level-tinted core
    canvas.drawCircle(c, r - 6, Paint()..color = centerFill);

    final activeFlags = [arc1Active, arc2Active, arc3Active];
    final rect = Rect.fromCircle(center: c, radius: r);
    for (int i = 0; i < 3; i++) {
      final start = -math.pi / 2 + gap / 2 + i * (segSweep + gap);
      final paint = Paint()
        ..color = activeFlags[i] ? levelColor : trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, start, segSweep, false, paint);
    }

    // Clean shield silhouette in the current protection level color
    final s = r * 0.44;
    final shield = Path()
      ..moveTo(c.dx, c.dy - s)
      ..cubicTo(
        c.dx + s * 0.44,
        c.dy - s * 0.94,
        c.dx + s * 0.78,
        c.dy - s * 0.76,
        c.dx + s * 0.86,
        c.dy - s * 0.62,
      )
      ..lineTo(c.dx + s * 0.86, c.dy + s * 0.08)
      ..cubicTo(
        c.dx + s * 0.86,
        c.dy + s * 0.64,
        c.dx + s * 0.36,
        c.dy + s * 0.92,
        c.dx,
        c.dy + s * 1.04,
      )
      ..cubicTo(
        c.dx - s * 0.36,
        c.dy + s * 0.92,
        c.dx - s * 0.86,
        c.dy + s * 0.64,
        c.dx - s * 0.86,
        c.dy + s * 0.08,
      )
      ..lineTo(c.dx - s * 0.86, c.dy - s * 0.62)
      ..cubicTo(
        c.dx - s * 0.78,
        c.dy - s * 0.76,
        c.dx - s * 0.44,
        c.dy - s * 0.94,
        c.dx,
        c.dy - s,
      )
      ..close();
    canvas.drawPath(shield, Paint()..color = levelColor);

    if (allActive) {
      final check = Path()
        ..moveTo(c.dx - s * 0.34, c.dy + s * 0.03)
        ..lineTo(c.dx - s * 0.06, c.dy + s * 0.32)
        ..lineTo(c.dx + s * 0.40, c.dy - s * 0.24);
      canvas.drawPath(
        check,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.95)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    } else {
      canvas.drawCircle(
        Offset(c.dx, c.dy + s * 0.04),
        s * 0.22,
        Paint()..color = Colors.white.withValues(alpha: 0.92),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ProtectionRingPainter oldDelegate) {
    return oldDelegate.arc1Active != arc1Active ||
        oldDelegate.arc2Active != arc2Active ||
        oldDelegate.arc3Active != arc3Active ||
        oldDelegate.levelColor != levelColor ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.allActive != allActive;
  }
}
