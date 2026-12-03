import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/auth_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_state_emblem.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Account email verification & secure email change flow styled natively
/// with Theaver inset cards, borderless pastel OTP input, eye toggles, and
/// floating toasts.
class ChangeEmailScreen extends StatefulWidget {
  const ChangeEmailScreen({super.key});

  @override
  State<ChangeEmailScreen> createState() => _ChangeEmailScreenState();
}

class _ChangeEmailScreenState extends State<ChangeEmailScreen> {
  final _verifyCodeCtrl = TextEditingController();
  final _newEmailCtrl = TextEditingController();
  final _currentPasswordCtrl = TextEditingController();
  final _twoFactorCtrl = TextEditingController();
  final _changeCodeCtrl = TextEditingController();

  String _currentEmail = '';
  bool _emailVerified = false;
  bool _verifyCodeSent = false;
  bool _changeCodeSent = false;
  bool _requires2FA = false;
  bool _obscurePassword = true;
  bool _obscure2FA = true;

  bool _isSendingVerify = false;
  bool _isConfirmingVerify = false;
  bool _isSendingChange = false;
  bool _isConfirmingChange = false;

  int _verifyCooldown = 0;
  int _changeCooldown = 0;
  Timer? _verifyTimer;
  Timer? _changeTimer;

  @override
  void initState() {
    super.initState();
    _loadCurrentEmail();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PrivacySettingsProvider>().load2FA();
    });
  }

  void _loadCurrentEmail() {
    final acc = AccountManager().currentAccount;
    final profile = SettingsService().userProfile;
    _currentEmail = (acc?.email?.isNotEmpty == true)
        ? acc!.email!
        : (profile?.email ?? '');
    _emailVerified = acc?.emailVerified ?? false;
  }

  @override
  void dispose() {
    _verifyTimer?.cancel();
    _changeTimer?.cancel();
    _verifyCodeCtrl.dispose();
    _newEmailCtrl.dispose();
    _currentPasswordCtrl.dispose();
    _twoFactorCtrl.dispose();
    _changeCodeCtrl.dispose();
    super.dispose();
  }

  void _startVerifyCooldown(int seconds) {
    _verifyTimer?.cancel();
    setState(() => _verifyCooldown = seconds.clamp(1, 300));
    _verifyTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_verifyCooldown <= 1) {
        t.cancel();
        setState(() => _verifyCooldown = 0);
      } else {
        setState(() => _verifyCooldown -= 1);
      }
    });
  }

  void _startChangeCooldown(int seconds) {
    _changeTimer?.cancel();
    setState(() => _changeCooldown = seconds.clamp(1, 300));
    _changeTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_changeCooldown <= 1) {
        t.cancel();
        setState(() => _changeCooldown = 0);
      } else {
        setState(() => _changeCooldown -= 1);
      }
    });
  }

  void _showFeedback(String message, {bool isError = false}) {
    if (!mounted) return;
    if (isError) {
      GlassToastService().showError(context, message);
    } else {
      GlassToastService().show(
        context,
        message,
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    }
  }

  String _mapBackendError(AppLocalizations l10n, Map<String, dynamic> res) {
    final err = res['error']?.toString() ?? '';
    switch (err) {
      case 'email_not_configured':
        return l10n.translate('email_error_not_configured');
      case 'email_already_in_use':
        return l10n.translate('email_error_already_in_use');
      case 'invalid_email':
        return l10n.translate('email_error_invalid_format');
      case 'invalid_password':
        return l10n.translate('email_error_invalid_password');
      case '2fa_required':
      case 'invalid_2fa_password':
        return l10n.translate('email_error_invalid_2fa');
      case 'cooldown':
      case 'rate_limited':
        final wait = (res['cooldown_seconds'] as num?)?.toInt() ?? 60;
        return l10n
            .translate('email_error_cooldown')
            .replaceAll('{seconds}', '$wait');
      case 'invalid_code':
      case 'code_expired':
        return l10n.translate('email_error_invalid_code');
      case 'too_many_attempts':
        return l10n.translate('email_error_too_many_attempts');
      default:
        final msg = res['message']?.toString() ?? '';
        return msg.isNotEmpty ? msg : l10n.translate('common_error');
    }
  }

  Future<void> _sendVerifyCode() async {
    final l10n = context.l10n;
    setState(() => _isSendingVerify = true);
    final res = await AuthService.sendEmailVerifyCode();
    if (!mounted) return;
    setState(() => _isSendingVerify = false);
    if (res['success'] == true) {
      if (res['already_verified'] == true) {
        setState(() {
          _emailVerified = true;
          _verifyCodeSent = false;
        });
        _showFeedback(l10n.translate('email_already_verified'));
      } else {
        setState(() => _verifyCodeSent = true);
        _startVerifyCooldown((res['cooldown_seconds'] as num?)?.toInt() ?? 60);
        _showFeedback(l10n.translate('email_code_sent'));
      }
    } else {
      if (res['error'] == 'cooldown' || res['error'] == 'rate_limited') {
        _startVerifyCooldown((res['cooldown_seconds'] as num?)?.toInt() ?? 60);
      }
      _showFeedback(_mapBackendError(l10n, res), isError: true);
    }
  }

  Future<void> _confirmVerifyCode() async {
    final l10n = context.l10n;
    final code = _verifyCodeCtrl.text.trim();
    if (code.length < 4) {
      _showFeedback(l10n.translate('email_enter_code_hint'), isError: true);
      return;
    }
    setState(() => _isConfirmingVerify = true);
    final res = await AuthService.confirmEmailVerify(code);
    if (!mounted) return;
    setState(() => _isConfirmingVerify = false);
    if (res['success'] == true) {
      setState(() {
        _emailVerified = true;
        _verifyCodeSent = false;
        _verifyCodeCtrl.clear();
      });
      _showFeedback(l10n.translate('email_verified_success'));
    } else {
      _showFeedback(_mapBackendError(l10n, res), isError: true);
    }
  }

  Future<void> _requestEmailChange() async {
    final l10n = context.l10n;
    final newEmail = _newEmailCtrl.text.trim();
    final pwd = _currentPasswordCtrl.text;
    if (newEmail.isEmpty || !newEmail.contains('@')) {
      _showFeedback(l10n.translate('email_error_invalid_format'),
          isError: true);
      return;
    }
    if (pwd.isEmpty) {
      _showFeedback(l10n.translate('email_enter_password_hint'), isError: true);
      return;
    }
    setState(() => _isSendingChange = true);
    final res = await AuthService.requestEmailChange(
      newEmail: newEmail,
      currentPassword: pwd,
      twoFactorPassword: _twoFactorCtrl.text,
      locale: l10n.locale.languageCode,
    );
    if (!mounted) return;
    setState(() => _isSendingChange = false);
    if (res['success'] == true) {
      setState(() => _changeCodeSent = true);
      _startChangeCooldown((res['cooldown_seconds'] as num?)?.toInt() ?? 60);
      _showFeedback(l10n.translate('email_change_code_sent'));
    } else {
      if (res['requires_2fa'] == true) {
        setState(() => _requires2FA = true);
      }
      if (res['error'] == 'cooldown' || res['error'] == 'rate_limited') {
        _startChangeCooldown((res['cooldown_seconds'] as num?)?.toInt() ?? 60);
      }
      _showFeedback(_mapBackendError(l10n, res), isError: true);
    }
  }

  Future<void> _confirmEmailChange() async {
    final l10n = context.l10n;
    final newEmail = _newEmailCtrl.text.trim();
    final code = _changeCodeCtrl.text.trim();
    if (code.length < 4) {
      _showFeedback(l10n.translate('email_enter_code_hint'), isError: true);
      return;
    }
    setState(() => _isConfirmingChange = true);
    final res =
        await AuthService.confirmEmailChange(newEmail: newEmail, code: code);
    if (!mounted) return;
    setState(() => _isConfirmingChange = false);
    if (res['success'] == true) {
      setState(() {
        _currentEmail = res['email']?.toString() ?? newEmail;
        _emailVerified = true;
        _changeCodeSent = false;
        _verifyCodeSent = false;
        _newEmailCtrl.clear();
        _currentPasswordCtrl.clear();
        _twoFactorCtrl.clear();
        _changeCodeCtrl.clear();
      });
      _showFeedback(l10n.translate('email_changed_success'));
    } else {
      _showFeedback(_mapBackendError(l10n, res), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final tfa = context.watch<PrivacySettingsProvider>().twoFactor;
    final show2FAField = _requires2FA || tfa.enabled;
    final mint = PrivacyPastelPalette.resolve(context, PrivacyTone.mint);
    final peach = PrivacyPastelPalette.resolve(context, PrivacyTone.peach);
    final motionDuration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 260);

    return SettingsFloatingScaffold(
      title: l10n.translate('email_screen_title'),
      body: ListView(
        padding: EdgeInsets.only(
          top: SettingsFloatingHeader.topClearanceOf(context) + 12,
          bottom: 36,
        ),
        children: [
          Center(
            child: Column(
              children: [
                PrivacyStateEmblem(
                  kind: PrivacyEmblemKind.email,
                  progress: _emailVerified ? 1.0 : 0.0,
                  size: 82,
                ),
                const SizedBox(height: 12),
                Text(
                  _currentEmail.isEmpty
                      ? l10n.translate('security_not_set')
                      : _currentEmail,
                  style: TextStyle(
                    color: palette.onSurface,
                    fontSize: 16.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: _emailVerified ? mint.surface : peach.surface,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    _currentEmail.isEmpty
                        ? l10n.translate('email_add_hint')
                        : (_emailVerified
                            ? l10n.translate('email_status_verified')
                            : l10n.translate('email_status_unverified')),
                    style: TextStyle(
                      color:
                          _emailVerified ? mint.foreground : peach.foreground,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // Verification card (only when current email is unverified)
          AnimatedSize(
            duration: motionDuration,
            curve: Curves.easeOutCubic,
            child: (_currentEmail.isNotEmpty && !_emailVerified)
                ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_verifyCodeSent) ...[
                          _PastelOtpField(
                            controller: _verifyCodeCtrl,
                            label: l10n.translate('email_otp_label'),
                          ),
                          const SizedBox(height: 12),
                          PrivacyActionButton(
                            label: l10n.translate('email_confirm_verify'),
                            isLoading: _isConfirmingVerify,
                            onPressed: _confirmVerifyCode,
                          ),
                          const SizedBox(height: 10),
                        ],
                        PrivacyActionButton(
                          label: _verifyCooldown > 0
                              ? l10n
                                  .translate('email_resend_in')
                                  .replaceAll('{seconds}', '$_verifyCooldown')
                              : l10n.translate('email_send_verify_code'),
                          tonal: _verifyCodeSent,
                          tone: PrivacyTone.mint,
                          isLoading: _isSendingVerify,
                          onPressed:
                              _verifyCooldown > 0 ? null : _sendVerifyCode,
                        ),
                        const SizedBox(height: 14),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),

          // Change / Add email form
          TheavInsetGroup(
            header: l10n.translate('email_change_section'),
            footer: l10n.translate('email_change_footer'),
            dividerIndent: 16,
            children: [
              TheavInlineTextField(
                controller: _newEmailCtrl,
                keyboardType: TextInputType.emailAddress,
                placeholder: l10n.translate('email_new_label'),
                prefix: iconoir.Mail(
                  width: 19,
                  height: 19,
                  color: palette.subtext,
                ),
              ),
              TheavInlineTextField(
                controller: _currentPasswordCtrl,
                obscureText: _obscurePassword,
                placeholder: l10n.translate('email_current_password_label'),
                prefix: iconoir.Lock(
                  width: 19,
                  height: 19,
                  color: palette.subtext,
                ),
                suffix: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  child: _obscurePassword
                      ? iconoir.Eye(
                          width: 19, height: 19, color: palette.subtext)
                      : iconoir.EyeClosed(
                          width: 19, height: 19, color: palette.subtext),
                ),
              ),
              if (show2FAField)
                TheavInlineTextField(
                  controller: _twoFactorCtrl,
                  obscureText: _obscure2FA,
                  placeholder: tfa.passwordHint.trim().isNotEmpty
                      ? '${l10n.translate('email_2fa_password_label')} (${tfa.passwordHint.trim()})'
                      : l10n.translate('email_2fa_password_label'),
                  prefix: iconoir.Key(
                    width: 19,
                    height: 19,
                    color: palette.subtext,
                  ),
                  suffix: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _obscure2FA = !_obscure2FA),
                    child: _obscure2FA
                        ? iconoir.Eye(
                            width: 19, height: 19, color: palette.subtext)
                        : iconoir.EyeClosed(
                            width: 19, height: 19, color: palette.subtext),
                  ),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: PrivacyActionButton(
              label: _changeCooldown > 0
                  ? l10n
                      .translate('email_resend_in')
                      .replaceAll('{seconds}', '$_changeCooldown')
                  : l10n.translate('email_send_change_code'),
              tonal: _changeCodeSent,
              isLoading: _isSendingChange,
              onPressed: _changeCooldown > 0 ? null : _requestEmailChange,
            ),
          ),

          AnimatedSize(
            duration: motionDuration,
            curve: Curves.easeOutCubic,
            child: _changeCodeSent
                ? Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _PastelOtpField(
                          controller: _changeCodeCtrl,
                          label: l10n.translate('email_otp_label'),
                        ),
                        const SizedBox(height: 12),
                        PrivacyActionButton(
                          label: l10n.translate('email_confirm_change'),
                          isLoading: _isConfirmingChange,
                          onPressed: _confirmEmailChange,
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

/// Borderless pastel 6-cell visual OTP code input backed by a single
/// accessible text field for effortless paste and keyboard entry.
class _PastelOtpField extends StatefulWidget {
  final TextEditingController controller;
  final String label;

  const _PastelOtpField({
    required this.controller,
    required this.label,
  });

  @override
  State<_PastelOtpField> createState() => _PastelOtpFieldState();
}

class _PastelOtpFieldState extends State<_PastelOtpField> {
  final _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChanged);
    _focusNode.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChanged);
    _focusNode.removeListener(_onChanged);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    final sky = PrivacyPastelPalette.resolve(context, PrivacyTone.sky);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final text = widget.controller.text;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 8),
          child: Text(
            widget.label,
            style: TextStyle(
              color: palette.subtext,
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _focusNode.requestFocus(),
          child: Stack(
            alignment: Alignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: List.generate(6, (i) {
                  final hasChar = i < text.length;
                  final isCurrent = _focusNode.hasFocus && i == text.length;
                  final fill = isCurrent
                      ? sky.surface
                      : (hasChar
                          ? Color.alphaBlend(
                              sky.foreground
                                  .withValues(alpha: isDark ? 0.14 : 0.09),
                              palette.surface,
                            )
                          : palette.surface);
                  return Expanded(
                    child: AnimatedContainer(
                      duration: PrivacyPastelPalette.motionDuration(
                        context,
                        milliseconds: 160,
                      ),
                      height: 52,
                      margin: EdgeInsets.only(right: i < 5 ? 8 : 0),
                      decoration: BoxDecoration(
                        color: fill,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        hasChar ? text[i] : '',
                        style: TextStyle(
                          color: palette.onSurface,
                          fontSize: 21,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  );
                }),
              ),
              Opacity(
                opacity: 0.0,
                child: TextField(
                  controller: widget.controller,
                  focusNode: _focusNode,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(counterText: ''),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
