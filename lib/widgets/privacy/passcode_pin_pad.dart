import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;

import '../../utils/haptic_utils.dart';
import '../design_system/theav_design_system.dart';
import 'privacy_visual_tokens.dart';

/// Tactile borderless PIN dots + numeric keypad shared by [PasscodeScreen] and
/// [AppLockGate], with spring dot entry, damped-sine error shake, and physical
/// keyboard support on desktop/web.
class PasscodePinPad extends StatefulWidget {
  final int length;
  final String value;
  final bool hasError;
  final bool enabled;
  final bool showBiometricsButton;
  final ValueChanged<String> onDigit;
  final VoidCallback onBackspace;
  final VoidCallback? onBiometricsTap;

  const PasscodePinPad({
    super.key,
    required this.length,
    required this.value,
    this.hasError = false,
    this.enabled = true,
    this.showBiometricsButton = false,
    required this.onDigit,
    required this.onBackspace,
    this.onBiometricsTap,
  });

  @override
  State<PasscodePinPad> createState() => _PasscodePinPadState();
}

class _PasscodePinPadState extends State<PasscodePinPad>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shakeController;
  final FocusNode _keyboardFocus = FocusNode(debugLabel: 'PasscodePinPad');

  @override
  void initState() {
    super.initState();
    _shakeController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
  }

  @override
  void didUpdateWidget(covariant PasscodePinPad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasError && !oldWidget.hasError) {
      if (PrivacyPastelPalette.animationsEnabled(context)) {
        _shakeController.forward(from: 0.0);
      }
      HapticUtils.heavy();
    }
  }

  @override
  void dispose() {
    _shakeController.dispose();
    _keyboardFocus.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!widget.enabled || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      widget.onBackspace();
      return KeyEventResult.handled;
    }
    final char = event.character;
    if (char != null && char.length == 1 && RegExp(r'^[0-9]$').hasMatch(char)) {
      widget.onDigit(char);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final lavender = PrivacyPastelPalette.resolve(context, PrivacyTone.lavender);
    final rose = PrivacyPastelPalette.resolve(context, PrivacyTone.rose);
    final dotAnimDuration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 180);

    return Focus(
      focusNode: _keyboardFocus,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedBuilder(
            animation: _shakeController,
            builder: (context, child) {
              final t = _shakeController.value;
              final dx = t == 0
                  ? 0.0
                  : math.sin(t * math.pi * 5.0) * (1.0 - t) * 14.0;
              return Transform.translate(offset: Offset(dx, 0), child: child);
            },
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(widget.length, (index) {
                final filled = index < widget.value.length;
                final dotColor = widget.hasError
                    ? rose.foreground
                    : (filled
                        ? lavender.foreground
                        : palette.onSurface.withValues(alpha: 0.14));

                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 9),
                  child: AnimatedContainer(
                    duration: dotAnimDuration,
                    curve: Curves.easeOutBack,
                    width: filled ? 15 : 13,
                    height: filled ? 15 : 13,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dotColor,
                    ),
                  ),
                );
              }),
            ),
          ),
          const SizedBox(height: 30),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 296),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildRow(context, ['1', '2', '3']),
                const SizedBox(height: 14),
                _buildRow(context, ['4', '5', '6']),
                const SizedBox(height: 14),
                _buildRow(context, ['7', '8', '9']),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    if (widget.showBiometricsButton &&
                        widget.onBiometricsTap != null)
                      _PinActionKey(
                        onTap: widget.enabled ? widget.onBiometricsTap : null,
                        child: iconoir.Fingerprint(
                          width: 26,
                          height: 26,
                          color: lavender.foreground,
                        ),
                      )
                    else
                      const SizedBox(width: 72, height: 72),
                    _PinDigitKey(
                      digit: '0',
                      enabled: widget.enabled,
                      onTap: () => widget.onDigit('0'),
                    ),
                    _PinActionKey(
                      onTap: widget.enabled && widget.value.isNotEmpty
                          ? widget.onBackspace
                          : null,
                      child: iconoir.ArrowLeft(
                        width: 24,
                        height: 24,
                        color: widget.value.isNotEmpty
                            ? palette.onSurface
                            : palette.subtext.withValues(alpha: 0.35),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(BuildContext context, List<String> digits) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        for (final d in digits)
          _PinDigitKey(
            digit: d,
            enabled: widget.enabled,
            onTap: () => widget.onDigit(d),
          ),
      ],
    );
  }
}

class _PinDigitKey extends StatefulWidget {
  final String digit;
  final bool enabled;
  final VoidCallback onTap;

  const _PinDigitKey({
    required this.digit,
    required this.enabled,
    required this.onTap,
  });

  @override
  State<_PinDigitKey> createState() => _PinDigitKeyState();
}

class _PinDigitKeyState extends State<_PinDigitKey> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lavender = PrivacyPastelPalette.resolve(context, PrivacyTone.lavender);
    final baseFill = palette.onSurface.withValues(alpha: isDark ? 0.08 : 0.055);
    final pressedFill = lavender.surface;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
      onTapUp: widget.enabled
          ? (_) {
              setState(() => _pressed = false);
              HapticUtils.tap();
              widget.onTap();
            }
          : null,
      onTapCancel: () {
        if (_pressed) setState(() => _pressed = false);
      },
      child: AnimatedScale(
        scale: _pressed ? 0.92 : 1.0,
        duration: PrivacyPastelPalette.motionDuration(context, milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: PrivacyPastelPalette.motionDuration(context, milliseconds: 140),
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _pressed ? pressedFill : baseFill,
          ),
          alignment: Alignment.center,
          child: Text(
            widget.digit,
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w500,
              color: widget.enabled
                  ? (_pressed ? lavender.foreground : palette.onSurface)
                  : palette.subtext.withValues(alpha: 0.4),
            ),
          ),
        ),
      ),
    );
  }
}

class _PinActionKey extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;

  const _PinActionKey({
    required this.child,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 72,
      height: 72,
      child: Material(
        color: Colors.transparent,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  HapticUtils.tap();
                  onTap!();
                },
          child: Center(child: child),
        ),
      ),
    );
  }
}
