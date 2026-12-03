import 'dart:async';

import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/app_lock_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/passcode_pin_pad.dart';
import '../../widgets/privacy/privacy_state_emblem.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';

enum PasscodeMode {
  setup,
  change,
  disable,
}

enum _PinStep {
  verifyCurrent,
  enterNew,
  confirmNew,
}

/// Interactive Telegram-style step-by-step PIN entry screen for setting up,
/// changing, or disabling local App Lock.
class PasscodeScreen extends StatefulWidget {
  final PasscodeMode? mode;

  const PasscodeScreen({super.key, this.mode});

  @override
  State<PasscodeScreen> createState() => _PasscodeScreenState();
}

class _PasscodeScreenState extends State<PasscodeScreen> {
  late PasscodeMode _mode;
  late _PinStep _step;
  late int _pinLength;

  String _entered = '';
  String? _verifiedCurrentPin;
  String? _firstNewPin;
  bool _hasError = false;
  bool _busy = false;
  String? _errorText;
  Timer? _errorTimer;

  @override
  void initState() {
    super.initState();
    final svc = AppLockService.instance;
    _mode = widget.mode ?? (svc.hasPin ? PasscodeMode.change : PasscodeMode.setup);
    _pinLength = svc.hasPin ? svc.pinLength : 4;
    _step = _mode == PasscodeMode.setup ? _PinStep.enterNew : _PinStep.verifyCurrent;
  }

  @override
  void dispose() {
    _errorTimer?.cancel();
    super.dispose();
  }

  int get _activeLength {
    if (_step == _PinStep.verifyCurrent) {
      return AppLockService.instance.pinLength;
    }
    return _pinLength;
  }

  double get _emblemProgress {
    return switch (_step) {
      _PinStep.verifyCurrent => 0.9,
      _PinStep.enterNew => 0.25,
      _PinStep.confirmNew => 1.0,
    };
  }

  String _screenTitle(AppLocalizations l10n) {
    return switch (_mode) {
      PasscodeMode.setup => l10n.translate('passcode_setup_title'),
      PasscodeMode.change => l10n.translate('passcode_change_title'),
      PasscodeMode.disable => l10n.translate('passcode_disable_action'),
    };
  }

  String _stepHeading(AppLocalizations l10n) {
    return switch (_step) {
      _PinStep.verifyCurrent => l10n.translate('passcode_step_enter_current'),
      _PinStep.enterNew => l10n.translate('passcode_step_enter_new'),
      _PinStep.confirmNew => l10n.translate('passcode_step_confirm_new'),
    };
  }

  void _triggerError(String message) {
    _errorTimer?.cancel();
    setState(() {
      _hasError = true;
      _errorText = message;
      _busy = false;
    });
    _errorTimer = Timer(const Duration(milliseconds: 560), () {
      if (!mounted) return;
      setState(() {
        _hasError = false;
        _entered = '';
      });
    });
  }

  Future<void> _onDigit(String digit) async {
    if (_busy || _hasError) return;
    if (_entered.length >= _activeLength) return;
    setState(() {
      _entered += digit;
      _errorText = null;
    });
    if (_entered.length == _activeLength) {
      await _onComplete(_entered);
    }
  }

  void _onBackspace() {
    if (_busy || _entered.isEmpty) return;
    setState(() {
      _entered = _entered.substring(0, _entered.length - 1);
      _hasError = false;
      _errorText = null;
    });
  }

  Future<void> _onComplete(String pin) async {
    final l10n = context.l10n;
    final svc = AppLockService.instance;
    final provider = context.read<PrivacySettingsProvider>();

    if (_step == _PinStep.verifyCurrent) {
      setState(() => _busy = true);
      if (_mode == PasscodeMode.disable) {
        final ok = await svc.disablePin(pin);
        if (!mounted) return;
        if (!ok) {
          _triggerError(l10n.translate('passcode_error_wrong_current'));
          return;
        }
        await provider.saveAppLock(
          AppLockSettings(
            hasPin: false,
            biometricsEnabled: false,
            autoLockTimeout: svc.autoLockTimeout,
          ),
        );
        if (!mounted) return;
        GlassToastService().show(
          context,
          l10n.translate('passcode_removed_toast'),
          iconWidget: iconoir.Check(
            width: 16,
            height: 16,
            color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
                .foreground,
          ),
        );
        Navigator.of(context).pop(true);
        return;
      }

      // Change flow: verify current PIN without unlocking/disabling
      final ok = await svc.verifyPin(pin, unlockOnSuccess: false);
      if (!mounted) return;
      if (!ok) {
        _triggerError(l10n.translate('passcode_error_wrong_current'));
        return;
      }
      setState(() {
        _verifiedCurrentPin = pin;
        _step = _PinStep.enterNew;
        _entered = '';
        _busy = false;
      });
      return;
    }

    if (_step == _PinStep.enterNew) {
      setState(() {
        _firstNewPin = pin;
        _step = _PinStep.confirmNew;
        _entered = '';
      });
      return;
    }

    // Confirm step
    if (pin != _firstNewPin) {
      _triggerError(l10n.translate('passcode_error_mismatch'));
      return;
    }

    setState(() => _busy = true);
    final ok = await svc.setPin(pin, currentPin: _verifiedCurrentPin);
    if (!mounted) return;
    if (!ok) {
      _triggerError(l10n.translate('passcode_error_wrong_current'));
      return;
    }

    await provider.saveAppLock(
      AppLockSettings(
        hasPin: true,
        biometricsEnabled: svc.biometricsEnabled,
        autoLockTimeout: svc.autoLockTimeout,
      ),
    );
    if (!mounted) return;

    GlassToastService().show(
      context,
      l10n.translate('passcode_saved_toast'),
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final duration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 220);

    return SettingsFloatingScaffold(
      title: _screenTitle(l10n),
      body: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            padding: EdgeInsets.only(
              top: SettingsFloatingHeader.topClearanceOf(context) + 16,
              left: 24,
              right: 24,
              bottom: 32,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (constraints.maxHeight -
                        SettingsFloatingHeader.topClearanceOf(context) -
                        48)
                    .clamp(0.0, double.infinity),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  PrivacyStateEmblem(
                    kind: PrivacyEmblemKind.lock,
                    progress: _emblemProgress,
                    isError: _hasError,
                    size: 76,
                  ),
                  const SizedBox(height: 18),
                  AnimatedSwitcher(
                    duration: duration,
                    child: Text(
                      _stepHeading(l10n),
                      key: ValueKey<_PinStep>(_step),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 20,
                    child: AnimatedSwitcher(
                      duration: duration,
                      child: _errorText != null
                          ? Text(
                              _errorText!,
                              key: ValueKey<String>(_errorText!),
                              style: TextStyle(
                                color: palette.error,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  if (_step == _PinStep.enterNew) ...[
                    const SizedBox(height: 12),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: TheavSegmentedControl<int>(
                        selected: _pinLength,
                        height: 36,
                        options: [
                          TheavSegmentOption(
                            value: 4,
                            label: l10n.translate('passcode_length_4'),
                          ),
                          TheavSegmentOption(
                            value: 6,
                            label: l10n.translate('passcode_length_6'),
                          ),
                        ],
                        onChanged: (len) {
                          setState(() {
                            _pinLength = len;
                            _entered = '';
                            _errorText = null;
                          });
                        },
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  PasscodePinPad(
                    length: _activeLength,
                    value: _entered,
                    hasError: _hasError,
                    enabled: !_busy,
                    onDigit: _onDigit,
                    onBackspace: _onBackspace,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
