import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../services/power_saving_provider.dart';

/// Shared visual tokens for in-app call bars (`ActiveCallTopBanner`,
/// `CallDeviceTransferBanner`, and the community voice dock).
///
/// Follows a calm, Telegram-inspired palette with no harsh neon glow, adapting
/// cleanly across Light/Dark themes and Liquid Glass vs Matte surfaces.
@immutable
class CallBannerPalette {
  final Color background;
  final Color glassTint;
  final Color border;
  final Color foreground;
  final Color secondaryForeground;
  final Color controlFill;
  final Color accent;
  final Color dangerForeground;
  final Color dangerFill;

  const CallBannerPalette({
    required this.background,
    required this.glassTint,
    required this.border,
    required this.foreground,
    required this.secondaryForeground,
    required this.controlFill,
    required this.accent,
    required this.dangerForeground,
    required this.dangerFill,
  });

  static const double compactRadius = 17.0;
  static const double transferRadius = 22.0;
  static const double dockRadius = 23.0;

  static CallBannerPalette resolve({
    required bool isDark,
    required bool useGlass,
    bool isScreenSharing = false,
    bool isMuted = false,
  }) {
    if (isScreenSharing) {
      if (useGlass) {
        return isDark
            ? CallBannerPalette(
                background: const Color(0xFF1C6BAE),
                glassTint: const Color(0xFF2A8AE0).withValues(alpha: 0.28),
                border: const Color(0xFF54AEFF).withValues(alpha: 0.26),
                foreground: Colors.white,
                secondaryForeground: Colors.white.withValues(alpha: 0.78),
                controlFill: Colors.white.withValues(alpha: 0.15),
                accent: const Color(0xFF64B5F6),
                dangerForeground: const Color(0xFFFF8A80),
                dangerFill: const Color(0xFFE53935).withValues(alpha: 0.24),
              )
            : CallBannerPalette(
                background: const Color(0xFF2481CC),
                glassTint: const Color(0xFF2481CC).withValues(alpha: 0.22),
                border: const Color(0xFF2481CC).withValues(alpha: 0.30),
                foreground: const Color(0xFF0E4474),
                secondaryForeground:
                    const Color(0xFF15568E).withValues(alpha: 0.82),
                controlFill: const Color(0xFF0E4474).withValues(alpha: 0.11),
                accent: const Color(0xFF1B74BE),
                dangerForeground: const Color(0xFFC62828),
                dangerFill: const Color(0xFFD32F2F).withValues(alpha: 0.14),
              );
      }
      return CallBannerPalette(
        background: isDark ? const Color(0xFF1D69AA) : const Color(0xFF2481CC),
        glassTint: const Color(0xFF2481CC).withValues(alpha: 0.24),
        border: Colors.white.withValues(alpha: isDark ? 0.08 : 0.12),
        foreground: Colors.white,
        secondaryForeground: Colors.white.withValues(alpha: 0.82),
        controlFill: Colors.white.withValues(alpha: 0.16),
        accent: Colors.white,
        dangerForeground: Colors.white,
        dangerFill: const Color(0xFFE53935).withValues(alpha: 0.32),
      );
    }

    if (isMuted) {
      if (useGlass) {
        return isDark
            ? CallBannerPalette(
                background: const Color(0xFF2B5E47),
                glassTint: const Color(0xFF3E7C60).withValues(alpha: 0.24),
                border: const Color(0xFF6BA88B).withValues(alpha: 0.22),
                foreground: Colors.white.withValues(alpha: 0.94),
                secondaryForeground: Colors.white.withValues(alpha: 0.72),
                controlFill: Colors.white.withValues(alpha: 0.16),
                accent: const Color(0xFF81C7A3),
                dangerForeground: const Color(0xFFFF8A80),
                dangerFill: const Color(0xFFE53935).withValues(alpha: 0.22),
              )
            : CallBannerPalette(
                background: const Color(0xFF477A62),
                glassTint: const Color(0xFF477A62).withValues(alpha: 0.20),
                border: const Color(0xFF477A62).withValues(alpha: 0.26),
                foreground: const Color(0xFF1E4433),
                secondaryForeground:
                    const Color(0xFF295642).withValues(alpha: 0.80),
                controlFill: const Color(0xFF1E4433).withValues(alpha: 0.12),
                accent: const Color(0xFF376A53),
                dangerForeground: const Color(0xFFC62828),
                dangerFill: const Color(0xFFD32F2F).withValues(alpha: 0.14),
              );
      }
      return CallBannerPalette(
        background: isDark ? const Color(0xFF2B5E47) : const Color(0xFF477A62),
        glassTint: const Color(0xFF477A62).withValues(alpha: 0.20),
        border: Colors.white.withValues(alpha: isDark ? 0.08 : 0.10),
        foreground: Colors.white,
        secondaryForeground: Colors.white.withValues(alpha: 0.78),
        controlFill: Colors.white.withValues(alpha: 0.18),
        accent: Colors.white,
        dangerForeground: Colors.white,
        dangerFill: const Color(0xFFE53935).withValues(alpha: 0.28),
      );
    }

    // Default calm Telegram-green active call tone.
    if (useGlass) {
      return isDark
          ? CallBannerPalette(
              background: const Color(0xFF1E824F),
              glassTint: const Color(0xFF22A861).withValues(alpha: 0.28),
              border: const Color(0xFF43C982).withValues(alpha: 0.24),
              foreground: Colors.white,
              secondaryForeground: Colors.white.withValues(alpha: 0.78),
              controlFill: Colors.white.withValues(alpha: 0.14),
              accent: const Color(0xFF5BE099),
              dangerForeground: const Color(0xFFFF8A80),
              dangerFill: const Color(0xFFE53935).withValues(alpha: 0.22),
            )
          : CallBannerPalette(
              background: const Color(0xFF259B5E),
              glassTint: const Color(0xFF22A05D).withValues(alpha: 0.22),
              border: const Color(0xFF1E8F52).withValues(alpha: 0.28),
              foreground: const Color(0xFF0E4D2D),
              secondaryForeground:
                  const Color(0xFF16613A).withValues(alpha: 0.82),
              controlFill: const Color(0xFF0E4D2D).withValues(alpha: 0.10),
              accent: const Color(0xFF1E8E53),
              dangerForeground: const Color(0xFFC62828),
              dangerFill: const Color(0xFFD32F2F).withValues(alpha: 0.14),
            );
    }

    return CallBannerPalette(
      background: isDark ? const Color(0xFF1E824F) : const Color(0xFF259B5E),
      glassTint: const Color(0xFF22A861).withValues(alpha: 0.24),
      border: Colors.white.withValues(alpha: isDark ? 0.08 : 0.12),
      foreground: Colors.white,
      secondaryForeground: Colors.white.withValues(alpha: 0.82),
      controlFill: Colors.white.withValues(alpha: 0.15),
      accent: Colors.white,
      dangerForeground: Colors.white,
      dangerFill: const Color(0xFFE53935).withValues(alpha: 0.28),
    );
  }
}

/// Compact 3-bar Telegram-style voice activity indicator.
///
/// Animates smoothly when [isSpeaking] is true (and motion is allowed),
/// settles gently when connected and idle, and flattens softly when [isMuted].
class CallVoiceWaveIndicator extends StatefulWidget {
  final Color color;
  final bool isSpeaking;
  final bool isMuted;
  final double size;

  const CallVoiceWaveIndicator({
    super.key,
    required this.color,
    this.isSpeaking = false,
    this.isMuted = false,
    this.size = 14.0,
  });

  @override
  State<CallVoiceWaveIndicator> createState() => _CallVoiceWaveIndicatorState();
}

class _CallVoiceWaveIndicatorState extends State<CallVoiceWaveIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant CallVoiceWaveIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isSpeaking != widget.isSpeaking ||
        oldWidget.isMuted != widget.isMuted) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final allowMotion = !MediaQuery.disableAnimationsOf(context) &&
        PowerSavingProvider.instance.allowAnimations;
    final shouldAnimate = allowMotion && !widget.isMuted;
    if (!shouldAnimate) {
      if (_ctrl.isAnimating) _ctrl.stop();
      return;
    }
    final targetDuration = widget.isSpeaking
        ? const Duration(milliseconds: 620)
        : const Duration(milliseconds: 1450);
    if (_ctrl.duration != targetDuration) {
      _ctrl.duration = targetDuration;
      if (_ctrl.isAnimating) {
        _ctrl.repeat();
      }
    }
    if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final barWidth = (widget.size * 0.16).clamp(1.8, 2.5);
    final gap = (widget.size * 0.14).clamp(1.6, 2.2);
    final maxH = widget.size;

    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (context, _) {
          final phase = _ctrl.value * 2 * math.pi;
          double heightFor(int index) {
            if (widget.isMuted) {
              return index == 1 ? maxH * 0.36 : maxH * 0.24;
            }
            if (!_ctrl.isAnimating) {
              const staticFractions = [0.48, 0.84, 0.56];
              return maxH * staticFractions[index];
            }
            final offset = index * 1.45;
            final wave = 0.5 + 0.5 * math.sin(phase + offset);
            if (widget.isSpeaking) {
              final minF = index == 1 ? 0.36 : 0.26;
              final maxF = index == 1 ? 1.0 : 0.84;
              return maxH * (minF + (maxF - minF) * wave);
            }
            // Gentle idle breathing when connected and quiet.
            final minF = index == 1 ? 0.44 : 0.30;
            final maxF = index == 1 ? 0.72 : 0.52;
            return maxH * (minF + (maxF - minF) * wave);
          }

          final effectiveColor = widget.isMuted
              ? widget.color.withValues(alpha: 0.62)
              : widget.color;

          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              for (var i = 0; i < 3; i++) ...[
                if (i > 0) SizedBox(width: gap),
                Container(
                  width: barWidth,
                  height: heightFor(i),
                  decoration: BoxDecoration(
                    color: effectiveColor,
                    borderRadius: BorderRadius.circular(barWidth),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
