import 'dart:async';
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/app_lock_service.dart';
import '../design_system/theav_design_system.dart';
import '../privacy/passcode_pin_pad.dart';
import '../privacy/privacy_state_emblem.dart';

/// Root App Lock overlay enforcing lifecycle privacy shielding and PIN/biometric unlock.
class AppLockGate extends StatefulWidget {
  final Widget child;

  const AppLockGate({super.key, required this.child});

  @override
  State<AppLockGate> createState() => _AppLockGateState();
}

class _AppLockGateState extends State<AppLockGate> with WidgetsBindingObserver {
  String _enteredPin = '';
  bool _hasError = false;
  bool _biometricPromptedForCurrentLock = false;
  bool _wasLocked = false;
  Timer? _countdownTimer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppLockService.instance.addListener(_onServiceChanged);
    _syncLockState();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppLockService.instance.removeListener(_onServiceChanged);
    _countdownTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLockService.instance.onAppLifecycleChanged(state);
  }

  void _onServiceChanged() {
    if (!mounted) return;
    _syncLockState();
    setState(() {});
  }

  void _syncLockState() {
    final svc = AppLockService.instance;
    final shouldShowLock =
        svc.isLocked && svc.hasPin && AccountManager().hasSavedAccount;

    if (shouldShowLock && !_wasLocked) {
      _enteredPin = '';
      _hasError = false;
      _biometricPromptedForCurrentLock = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _maybeTriggerBiometrics();
      });
    } else if (!shouldShowLock && _wasLocked) {
      _enteredPin = '';
      _hasError = false;
      _biometricPromptedForCurrentLock = false;
    }
    _wasLocked = shouldShowLock;

    if (svc.isLockedOut && _countdownTimer == null) {
      _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        if (!AppLockService.instance.isLockedOut) {
          _countdownTimer?.cancel();
          _countdownTimer = null;
        }
        setState(() {});
      });
    } else if (!svc.isLockedOut && _countdownTimer != null) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
    }
  }

  Future<void> _maybeTriggerBiometrics() async {
    final svc = AppLockService.instance;
    if (_biometricPromptedForCurrentLock ||
        !svc.isLocked ||
        !svc.biometricsEnabled ||
        svc.isLockedOut ||
        kIsWeb) {
      return;
    }
    _biometricPromptedForCurrentLock = true;
    final reason = context.mounted
        ? context.l10n.translate('app_lock_biometric_reason')
        : 'Unlock Theaver';
    await svc.authenticateWithBiometrics(reason);
  }

  void _onDigitPressed(String digit) async {
    final svc = AppLockService.instance;
    if (svc.isLockedOut) return;
    if (_enteredPin.length >= svc.pinLength) return;

    setState(() {
      _hasError = false;
      _enteredPin += digit;
    });

    if (_enteredPin.length == svc.pinLength) {
      final ok = await svc.verifyPin(_enteredPin);
      if (!mounted) return;
      if (!ok) {
        HapticFeedback.heavyImpact();
        setState(() {
          _hasError = true;
          _enteredPin = '';
        });
      }
    }
  }

  void _onBackspace() {
    if (_enteredPin.isEmpty) return;
    setState(() {
      _hasError = false;
      _enteredPin = _enteredPin.substring(0, _enteredPin.length - 1);
    });
  }

  String _tr(AppLocalizations l10n, String key, String fallback) {
    final val = l10n.translate(key);
    return val == key ? fallback : val;
  }

  @override
  Widget build(BuildContext context) {
    final svc = context.watch<AppLockService>();
    final hasAccount = AccountManager().hasSavedAccount;
    final showLockOverlay = svc.isLocked && svc.hasPin && hasAccount;
    final showPrivacyShield =
        svc.isPrivacyShieldActive && svc.hasPin && hasAccount && !showLockOverlay;

    return Stack(
      children: [
        widget.child,
        if (showPrivacyShield)
          Positioned.fill(
            child: ClipRect(
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                child: Container(
                  color: Theme.of(context)
                      .scaffoldBackgroundColor
                      .withValues(alpha: 0.92),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const PrivacyStateEmblem(
                        kind: PrivacyEmblemKind.lock,
                        progress: 1.0,
                        size: 76,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Theaver',
                        style: TextStyle(
                          color: context.theav.onSurface,
                          fontSize: 20,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (showLockOverlay)
          Positioned.fill(
            child: Material(
              color: Theme.of(context).scaffoldBackgroundColor,
              child: SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 20,
                    ),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: _buildLockBody(context, svc),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildLockBody(BuildContext context, AppLockService svc) {
    final l10n = context.l10n;
    final palette = context.theav;
    final lockoutSec = svc.lockoutRemaining.inSeconds;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        PrivacyStateEmblem(
          kind: PrivacyEmblemKind.lock,
          progress: 1.0,
          isError: _hasError || lockoutSec > 0,
          size: 76,
        ),
        const SizedBox(height: 18),
        Text(
          _tr(l10n, 'app_lock_enter_passcode', 'Введите код-пароль'),
          style: TextStyle(
            color: palette.onSurface,
            fontSize: 20,
            fontWeight: FontWeight.w600,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        SizedBox(
          height: 22,
          child: lockoutSec > 0
              ? Text(
                  _tr(
                    l10n,
                    'app_lock_locked_out_seconds',
                    'Подождите {seconds} сек.',
                  ).replaceAll('{seconds}', '$lockoutSec'),
                  style: TextStyle(
                    color: palette.error,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                )
              : (_hasError
                  ? Text(
                      _tr(l10n, 'app_lock_wrong_pin', 'Неверный код-пароль'),
                      style: TextStyle(
                        color: palette.error,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    )
                  : const SizedBox.shrink()),
        ),
        const SizedBox(height: 20),
        PasscodePinPad(
          length: svc.pinLength,
          value: _enteredPin,
          hasError: _hasError,
          enabled: lockoutSec == 0,
          showBiometricsButton: svc.biometricsEnabled,
          onDigit: _onDigitPressed,
          onBackspace: _onBackspace,
          onBiometricsTap: () {
            _biometricPromptedForCurrentLock = false;
            _maybeTriggerBiometrics();
          },
        ),
      ],
    );
  }
}
