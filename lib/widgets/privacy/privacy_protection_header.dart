import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../l10n/app_localizations.dart';
import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import 'privacy_visual_tokens.dart';

/// Compact interactive pastel protection status header for the unified
/// Privacy & Security screen. Displays 3 softly animated arcs for
/// (Email verified · 2FA active · App Lock active) and offers a single
/// direct tap-through pill for the highest-priority unconfigured step.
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

  PrivacyTone get _accentTone {
    if (_completedCount == 3) return PrivacyTone.mint;
    if (_completedCount == 2) return PrivacyTone.lavender;
    return PrivacyTone.peach;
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
    final tone = PrivacyPastelPalette.resolve(context, _accentTone);
    final emailTone = PrivacyPastelPalette.resolve(context, PrivacyTone.mint);
    final tfaTone = PrivacyPastelPalette.resolve(context, PrivacyTone.peach);
    final pinTone = PrivacyPastelPalette.resolve(context, PrivacyTone.lavender);

    final duration = PrivacyPastelPalette.motionDuration(
      context,
      milliseconds: 340,
    );
    final nextAction = _nextAction(l10n);
    final allDone = _completedCount == 3;

    final cardFill = style.isGlass
        ? palette.surface.withValues(alpha: style.isDark ? 0.72 : 0.84)
        : Color.alphaBlend(
            tone.foreground.withValues(alpha: style.isDark ? 0.065 : 0.055),
            palette.surface,
          );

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
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(end: _completedCount / 3.0),
                      duration: duration,
                      curve: Curves.easeOutCubic,
                      builder: (context, _, __) {
                        return CustomPaint(
                          painter: _ProtectionRingPainter(
                            arc1Active: emailVerified,
                            arc2Active: twoFactorEnabled,
                            arc3Active: passcodeEnabled,
                            arc1Color: emailTone.foreground,
                            arc2Color: tfaTone.foreground,
                            arc3Color: pinTone.foreground,
                            centerAccent: tone.foreground,
                            trackColor: palette.onSurface
                                .withValues(alpha: style.isDark ? 0.10 : 0.07),
                            centerFill: tone.surface,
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
            // Single balanced row of 3 interactive measure pills (zero orphan wrapping).
            Row(
              children: [
                Expanded(
                  child: _MeasurePill(
                    label: l10n.translate('privacy_pill_2fa'),
                    active: twoFactorEnabled,
                    tone: PrivacyTone.peach,
                    onTap: onSetupTwoFactor,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _MeasurePill(
                    label: l10n.translate('privacy_pill_email'),
                    active: emailVerified,
                    tone: PrivacyTone.mint,
                    onTap: onSetupEmail,
                  ),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: _MeasurePill(
                    label: l10n.translate('privacy_pill_passcode'),
                    active: passcodeEnabled,
                    tone: PrivacyTone.lavender,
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
                        color: tone.surface,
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
                                      color: tone.foreground,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                iconoir.NavArrowRight(
                                  width: 17,
                                  height: 17,
                                  color: tone.foreground,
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
  final PrivacyTone tone;
  final VoidCallback onTap;

  const _MeasurePill({
    required this.label,
    required this.active,
    required this.tone,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final resolved = PrivacyPastelPalette.resolve(
      context,
      active ? PrivacyTone.mint : tone,
    );
    final bg = active
        ? resolved.surface
        : palette.onSurface.withValues(alpha: isDark ? 0.075 : 0.05);
    final fg = active ? resolved.foreground : palette.subtext;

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
                    color: resolved.foreground.withValues(alpha: 0.85),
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
  final Color arc1Color;
  final Color arc2Color;
  final Color arc3Color;
  final Color centerAccent;
  final Color trackColor;
  final Color centerFill;
  final bool allActive;

  const _ProtectionRingPainter({
    required this.arc1Active,
    required this.arc2Active,
    required this.arc3Active,
    required this.arc1Color,
    required this.arc2Color,
    required this.arc3Color,
    required this.centerAccent,
    required this.trackColor,
    required this.centerFill,
    required this.allActive,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.shortestSide / 2 - 4;
    const strokeW = 4.6;
    const gap = 0.24; // radians between the 3 segments
    const segSweep = (math.pi * 2 - gap * 3) / 3;

    // Soft pastel core
    canvas.drawCircle(c, r - 6, Paint()..color = centerFill);

    final segments = [
      (active: arc1Active, color: allActive ? centerAccent : arc1Color),
      (active: arc2Active, color: allActive ? centerAccent : arc2Color),
      (active: arc3Active, color: allActive ? centerAccent : arc3Color),
    ];

    final rect = Rect.fromCircle(center: c, radius: r);
    for (int i = 0; i < 3; i++) {
      final start = -math.pi / 2 + gap / 2 + i * (segSweep + gap);
      final paint = Paint()
        ..color = segments[i].active ? segments[i].color : trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeW
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(rect, start, segSweep, false, paint);
    }

    // Minimalist pastel shield silhouette in the middle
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
    canvas.drawPath(shield, Paint()..color = centerAccent);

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
        oldDelegate.centerAccent != centerAccent ||
        oldDelegate.trackColor != trackColor ||
        oldDelegate.allActive != allActive;
  }
}
