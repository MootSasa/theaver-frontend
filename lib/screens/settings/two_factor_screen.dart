import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/glass_toast_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_state_emblem.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';

/// Dedicated Telegram-style Two-Step Verification (Cloud Password) screen:
/// guided setup/change with password hint & eye toggles, non-destructive
/// recovery email & hint updates (preserving backup codes), clean 2-column
/// pastel recovery codes card, and disable flow with zero controller leaks.
class TwoFactorScreen extends StatefulWidget {
  const TwoFactorScreen({super.key});

  @override
  State<TwoFactorScreen> createState() => _TwoFactorScreenState();
}

class _TwoFactorScreenState extends State<TwoFactorScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PrivacySettingsProvider>().load2FA();
    });
  }

  Future<void> _openPasswordSheet({required bool isChange}) async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    final codes = await showTheavModalSheet<List<String>>(
      context: context,
      title: isChange
          ? l10n.translate('security_2fa_change_password_title')
          : l10n.translate('security_2fa_enable_title'),
      builder: (_) => _TwoFactorPasswordSheet(
        provider: provider,
        isChange: isChange,
        initialEmail: provider.twoFactor.recoveryEmail,
        initialHint: provider.twoFactor.passwordHint,
      ),
    );
    if (!mounted || codes == null) return;
    if (codes.isNotEmpty) {
      await _showRecoveryCodesSheet(codes);
    } else {
      GlassToastService().show(
        context,
        l10n.translate('security_2fa_enabled_toast'),
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    }
  }

  Future<void> _openHintSheet() async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    final saved = await showTheavModalSheet<bool>(
      context: context,
      title: l10n.translate('security_2fa_hint_title'),
      builder: (_) => _TwoFactorHintSheet(
        provider: provider,
        initialHint: provider.twoFactor.passwordHint,
      ),
    );
    if (saved == true && mounted) {
      GlassToastService().show(
        context,
        l10n.translate('security_2fa_hint_saved_toast'),
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    }
  }

  Future<void> _openRecoveryEmailSheet() async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    final saved = await showTheavModalSheet<bool>(
      context: context,
      title: l10n.translate('security_2fa_recovery_email'),
      builder: (_) => _TwoFactorRecoveryEmailSheet(
        provider: provider,
        initialEmail: provider.twoFactor.recoveryEmail,
      ),
    );
    if (saved == true && mounted) {
      GlassToastService().show(
        context,
        l10n.translate('security_2fa_email_saved_toast'),
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    }
  }

  Future<void> _openRegenerateCodesSheet() async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    final codes = await showTheavModalSheet<List<String>>(
      context: context,
      title: l10n.translate('security_2fa_regenerate_codes_title'),
      builder: (_) => _RegenerateCodesSheet(provider: provider),
    );
    if (!mounted || codes == null || codes.isEmpty) return;
    await _showRecoveryCodesSheet(codes);
  }

  Future<void> _openDisableSheet() async {
    final l10n = context.l10n;
    final provider = context.read<PrivacySettingsProvider>();
    final disabled = await showTheavModalSheet<bool>(
      context: context,
      title: l10n.translate('security_2fa_disable_title'),
      builder: (_) => _DisableTwoFactorSheet(provider: provider),
    );
    if (disabled == true && mounted) {
      GlassToastService().show(
        context,
        l10n.translate('security_2fa_disabled_toast'),
      );
    }
  }

  Future<void> _showRecoveryCodesSheet(List<String> codes) async {
    final l10n = context.l10n;
    await showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('security_2fa_recovery_codes_title'),
      barrierDismissible: false,
      enableDrag: false,
      builder: (ctx) {
        final palette = ctx.theav;
        final peach = PrivacyPastelPalette.resolve(ctx, PrivacyTone.peach);
        final mint = PrivacyPastelPalette.resolve(ctx, PrivacyTone.mint);
        return SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.translate('security_2fa_recovery_codes_desc'),
                style: TextStyle(
                  color: palette.subtext,
                  fontSize: 13.5,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: peach.softFill,
                  borderRadius: BorderRadius.circular(18),
                ),
                child: GridView.builder(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: codes.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 3.1,
                  ),
                  itemBuilder: (_, i) => Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: palette.surface,
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: SelectableText(
                      codes[i],
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.7,
                        color: palette.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              PrivacyActionButton(
                label: l10n.translate('security_2fa_copy_codes'),
                tonal: true,
                tone: PrivacyTone.mint,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: codes.join('\n')));
                  GlassToastService().show(
                    ctx,
                    l10n.translate('security_2fa_codes_copied'),
                    iconWidget: iconoir.Check(
                      width: 16,
                      height: 16,
                      color: mint.foreground,
                    ),
                  );
                },
              ),
              const SizedBox(height: 10),
              PrivacyActionButton(
                label: l10n.translate('security_2fa_codes_saved_button'),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 10;

    return SettingsFloatingScaffold(
      title: l10n.translate('security_2fa'),
      body: Consumer<PrivacySettingsProvider>(
        builder: (context, provider, _) {
          final tfa = provider.twoFactor;

          if (!tfa.enabled) {
            return ListView(
              padding: EdgeInsets.only(
                top: topClearance + 16,
                left: 20,
                right: 20,
                bottom: 32,
              ),
              children: [
                Center(
                  child: Column(
                    children: [
                      const PrivacyStateEmblem(
                        kind: PrivacyEmblemKind.twoFactor,
                        progress: 0.0,
                        size: 92,
                      ),
                      const SizedBox(height: 18),
                      Text(
                        l10n.translate('security_2fa'),
                        style: TextStyle(
                          color: palette.onSurface,
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          l10n.translate('security_2fa_intro_description'),
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: palette.subtext,
                            fontSize: 14,
                            height: 1.45,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 320),
                        child: PrivacyActionButton(
                          label: l10n.translate('security_2fa_setup_button'),
                          onPressed: () => _openPasswordSheet(isChange: false),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          }

          final hintDisplay = tfa.passwordHint.trim().isNotEmpty
              ? tfa.passwordHint.trim()
              : l10n.translate('privacy_not_set');
          final emailDisplay = tfa.recoveryEmail.trim().isNotEmpty
              ? tfa.recoveryEmail.trim()
              : l10n.translate('privacy_not_set');

          return ListView(
            padding: EdgeInsets.only(
              top: topClearance,
              bottom: 32,
            ),
            children: [
              Center(
                child: Column(
                  children: [
                    const PrivacyStateEmblem(
                      kind: PrivacyEmblemKind.twoFactor,
                      progress: 1.0,
                      size: 82,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      l10n.translate('security_2fa_active_status'),
                      style: TextStyle(
                        color: palette.onSurface,
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: Text(
                        l10n.translate('security_2fa_active_subtitle'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 13.5,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              TheavInsetGroup(
                footer: l10n.translate('security_2fa_hint_footer'),
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Key(),
                      tone: PrivacyTone.peach,
                    ),
                    title: l10n.translate('security_2fa_change_password_title'),
                    showChevron: true,
                    onTap: () => _openPasswordSheet(isChange: true),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.ChatBubbleQuestion(),
                      tone: PrivacyTone.lavender,
                    ),
                    title: l10n.translate('security_2fa_hint_title'),
                    valueText: hintDisplay,
                    showChevron: true,
                    onTap: _openHintSheet,
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Mail(),
                      tone: PrivacyTone.mint,
                    ),
                    title: l10n.translate('security_2fa_recovery_email'),
                    valueText: emailDisplay,
                    showChevron: true,
                    onTap: _openRecoveryEmailSheet,
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.ShieldCheck(),
                      tone: PrivacyTone.sky,
                    ),
                    title: l10n.translate('security_2fa_regenerate_codes_title'),
                    valueText: tfa.recoveryCodesRemaining > 0
                        ? '${tfa.recoveryCodesRemaining}'
                        : null,
                    showChevron: true,
                    onTap: _openRegenerateCodesSheet,
                  ),
                ],
              ),
              TheavInsetGroup(
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.ShieldXmark(),
                      isDestructive: true,
                    ),
                    title: l10n.translate('security_2fa_disable_title'),
                    isDestructive: true,
                    showChevron: true,
                    onTap: _openDisableSheet,
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

String _mapTwoFactorError(AppLocalizations l10n, String? code) {
  return switch (code) {
    'invalid_current_password' =>
      l10n.translate('security_2fa_error_wrong_current_password'),
    'password_too_short' => l10n.translate('security_2fa_password_too_short'),
    'hint_equals_password' =>
      l10n.translate('security_2fa_error_hint_equals_password'),
    'hint_too_long' => l10n.translate('security_2fa_error_hint_too_long'),
    _ => l10n.translate('common_error'),
  };
}

class _PasswordVisibilitySuffix extends StatelessWidget {
  final bool obscured;
  final VoidCallback onToggle;

  const _PasswordVisibilitySuffix({
    required this.obscured,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final palette = context.theav;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onToggle,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: obscured
            ? iconoir.Eye(width: 19, height: 19, color: palette.subtext)
            : iconoir.EyeClosed(width: 19, height: 19, color: palette.subtext),
      ),
    );
  }
}

class _TwoFactorPasswordSheet extends StatefulWidget {
  final PrivacySettingsProvider provider;
  final bool isChange;
  final String initialEmail;
  final String initialHint;

  const _TwoFactorPasswordSheet({
    required this.provider,
    required this.isChange,
    required this.initialEmail,
    required this.initialHint,
  });

  @override
  State<_TwoFactorPasswordSheet> createState() =>
      _TwoFactorPasswordSheetState();
}

class _TwoFactorPasswordSheetState extends State<_TwoFactorPasswordSheet> {
  final _currentCtrl = TextEditingController();
  final _newPwdCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  late final TextEditingController _hintCtrl;
  late final TextEditingController _emailCtrl;

  bool _obscureCurrent = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _hintCtrl = TextEditingController(text: widget.initialHint);
    _emailCtrl = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _currentCtrl.dispose();
    _newPwdCtrl.dispose();
    _confirmCtrl.dispose();
    _hintCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final current = _currentCtrl.text;
    final pwd = _newPwdCtrl.text;
    final confirm = _confirmCtrl.text;
    final hint = _hintCtrl.text.trim();
    final email = _emailCtrl.text.trim();

    if (current.isEmpty) {
      setState(() => _error = l10n.translate('security_2fa_current_required'));
      return;
    }
    if (pwd.length < 6) {
      setState(
        () => _error = l10n.translate('security_2fa_password_too_short'),
      );
      return;
    }
    if (pwd != confirm) {
      setState(
        () => _error = l10n.translate('security_2fa_passwords_mismatch'),
      );
      return;
    }
    if (hint.isNotEmpty && hint.toLowerCase() == pwd.trim().toLowerCase()) {
      setState(
        () => _error = l10n.translate('security_2fa_error_hint_equals_password'),
      );
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.provider.enable2FA(
      pwd,
      email,
      passwordHint: hint,
      currentPassword: widget.isChange ? null : current,
      current2faPassword: widget.isChange ? current : null,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      final codes = (res['recovery_codes'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          <String>[];
      Navigator.of(context).pop(codes);
    } else {
      setState(() {
        _loading = false;
        _error = _mapTwoFactorError(l10n, res['error']?.toString());
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            dividerIndent: 16,
            children: [
              TheavInlineTextField(
                controller: _currentCtrl,
                autofocus: true,
                obscureText: _obscureCurrent,
                placeholder: widget.isChange
                    ? l10n.translate('security_2fa_current_2fa_label')
                    : l10n.translate('security_2fa_account_password_label'),
                suffix: _PasswordVisibilitySuffix(
                  obscured: _obscureCurrent,
                  onToggle: () =>
                      setState(() => _obscureCurrent = !_obscureCurrent),
                ),
              ),
              TheavInlineTextField(
                controller: _newPwdCtrl,
                obscureText: _obscureNew,
                placeholder: l10n.translate('security_2fa_password_label'),
                suffix: _PasswordVisibilitySuffix(
                  obscured: _obscureNew,
                  onToggle: () => setState(() => _obscureNew = !_obscureNew),
                ),
              ),
              TheavInlineTextField(
                controller: _confirmCtrl,
                obscureText: _obscureConfirm,
                placeholder:
                    l10n.translate('security_2fa_confirm_password_label'),
                suffix: _PasswordVisibilitySuffix(
                  obscured: _obscureConfirm,
                  onToggle: () =>
                      setState(() => _obscureConfirm = !_obscureConfirm),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            dividerIndent: 16,
            footer: l10n.translate('security_2fa_hint_footer'),
            children: [
              TheavInlineTextField(
                controller: _hintCtrl,
                maxLength: 128,
                placeholder: l10n.translate('security_2fa_hint_placeholder'),
              ),
              TheavInlineTextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                placeholder: l10n.translate('security_2fa_recovery_email'),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: TextStyle(color: palette.error, fontSize: 13),
            ),
          ],
          const SizedBox(height: 16),
          PrivacyActionButton(
            label: widget.isChange
                ? l10n.translate('common_save')
                : l10n.translate('security_2fa_setup_button'),
            isLoading: _loading,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

class _TwoFactorHintSheet extends StatefulWidget {
  final PrivacySettingsProvider provider;
  final String initialHint;

  const _TwoFactorHintSheet({
    required this.provider,
    required this.initialHint,
  });

  @override
  State<_TwoFactorHintSheet> createState() => _TwoFactorHintSheetState();
}

class _TwoFactorHintSheetState extends State<_TwoFactorHintSheet> {
  final _pwdCtrl = TextEditingController();
  late final TextEditingController _hintCtrl;
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _hintCtrl = TextEditingController(text: widget.initialHint);
  }

  @override
  void dispose() {
    _pwdCtrl.dispose();
    _hintCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final pwd = _pwdCtrl.text;
    final hint = _hintCtrl.text.trim();
    if (pwd.isEmpty) {
      setState(() => _error = l10n.translate('security_2fa_current_required'));
      return;
    }
    if (hint.isNotEmpty && hint.toLowerCase() == pwd.trim().toLowerCase()) {
      setState(
        () => _error = l10n.translate('security_2fa_error_hint_equals_password'),
      );
      return;
    }

    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.provider.update2FAHint(
      hint,
      current2faPassword: pwd,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _loading = false;
        _error = _mapTwoFactorError(l10n, res['error']?.toString());
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            dividerIndent: 16,
            footer: l10n.translate('security_2fa_hint_footer'),
            children: [
              TheavInlineTextField(
                controller: _hintCtrl,
                autofocus: true,
                maxLength: 128,
                placeholder: l10n.translate('security_2fa_hint_placeholder'),
              ),
              TheavInlineTextField(
                controller: _pwdCtrl,
                obscureText: _obscure,
                placeholder: l10n.translate('security_2fa_current_2fa_label'),
                suffix: _PasswordVisibilitySuffix(
                  obscured: _obscure,
                  onToggle: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: palette.error, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          PrivacyActionButton(
            label: l10n.translate('common_save'),
            isLoading: _loading,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

class _TwoFactorRecoveryEmailSheet extends StatefulWidget {
  final PrivacySettingsProvider provider;
  final String initialEmail;

  const _TwoFactorRecoveryEmailSheet({
    required this.provider,
    required this.initialEmail,
  });

  @override
  State<_TwoFactorRecoveryEmailSheet> createState() =>
      _TwoFactorRecoveryEmailSheetState();
}

class _TwoFactorRecoveryEmailSheetState
    extends State<_TwoFactorRecoveryEmailSheet> {
  final _pwdCtrl = TextEditingController();
  late final TextEditingController _emailCtrl;
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _emailCtrl = TextEditingController(text: widget.initialEmail);
  }

  @override
  void dispose() {
    _pwdCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final pwd = _pwdCtrl.text;
    if (pwd.isEmpty) {
      setState(() => _error = l10n.translate('security_2fa_current_required'));
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.provider.update2FARecoveryEmail(
      _emailCtrl.text.trim(),
      current2faPassword: pwd,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _loading = false;
        _error = _mapTwoFactorError(l10n, res['error']?.toString());
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            dividerIndent: 16,
            footer: l10n.translate('security_2fa_recovery_email_safe_footer'),
            children: [
              TheavInlineTextField(
                controller: _emailCtrl,
                autofocus: true,
                keyboardType: TextInputType.emailAddress,
                placeholder: l10n.translate('security_2fa_recovery_email'),
              ),
              TheavInlineTextField(
                controller: _pwdCtrl,
                obscureText: _obscure,
                placeholder: l10n.translate('security_2fa_current_2fa_label'),
                suffix: _PasswordVisibilitySuffix(
                  obscured: _obscure,
                  onToggle: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: palette.error, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          PrivacyActionButton(
            label: l10n.translate('common_save'),
            isLoading: _loading,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

class _RegenerateCodesSheet extends StatefulWidget {
  final PrivacySettingsProvider provider;

  const _RegenerateCodesSheet({required this.provider});

  @override
  State<_RegenerateCodesSheet> createState() => _RegenerateCodesSheetState();
}

class _RegenerateCodesSheetState extends State<_RegenerateCodesSheet> {
  final _pwdCtrl = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _pwdCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final pwd = _pwdCtrl.text;
    if (pwd.isEmpty) {
      setState(() => _error = l10n.translate('security_2fa_current_required'));
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.provider.regenerateRecoveryCodes(pwd);
    if (!mounted) return;
    if (res['success'] == true) {
      final codes = (res['recovery_codes'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          <String>[];
      Navigator.of(context).pop(codes);
    } else {
      setState(() {
        _loading = false;
        _error = _mapTwoFactorError(l10n, res['error']?.toString());
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.translate('security_2fa_regenerate_codes_warning'),
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            children: [
              TheavInlineTextField(
                controller: _pwdCtrl,
                autofocus: true,
                obscureText: _obscure,
                placeholder: l10n.translate('security_2fa_current_2fa_label'),
                suffix: _PasswordVisibilitySuffix(
                  obscured: _obscure,
                  onToggle: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: palette.error, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          PrivacyActionButton(
            label: l10n.translate('security_2fa_regenerate_codes_button'),
            isLoading: _loading,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}

class _DisableTwoFactorSheet extends StatefulWidget {
  final PrivacySettingsProvider provider;

  const _DisableTwoFactorSheet({required this.provider});

  @override
  State<_DisableTwoFactorSheet> createState() => _DisableTwoFactorSheetState();
}

class _DisableTwoFactorSheetState extends State<_DisableTwoFactorSheet> {
  final _pwdCtrl = TextEditingController();
  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _pwdCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final l10n = context.l10n;
    final pwd = _pwdCtrl.text;
    if (pwd.isEmpty) {
      setState(() => _error = l10n.translate('security_2fa_current_required'));
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final res = await widget.provider.disable2FA(password: pwd);
    if (!mounted) return;
    if (res['success'] == true) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _loading = false;
        _error = _mapTwoFactorError(l10n, res['error']?.toString());
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.translate('security_2fa_disable_warning'),
            style: TextStyle(
              color: palette.subtext,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          TheavInsetGroup(
            margin: EdgeInsets.zero,
            children: [
              TheavInlineTextField(
                controller: _pwdCtrl,
                autofocus: true,
                obscureText: _obscure,
                placeholder: l10n.translate('security_2fa_current_2fa_label'),
                suffix: _PasswordVisibilitySuffix(
                  obscured: _obscure,
                  onToggle: () => setState(() => _obscure = !_obscure),
                ),
              ),
            ],
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Text(_error!, style: TextStyle(color: palette.error, fontSize: 13)),
          ],
          const SizedBox(height: 16),
          PrivacyActionButton(
            label: l10n.translate('security_2fa_disable_confirm_button'),
            isDestructive: true,
            isLoading: _loading,
            onPressed: _submit,
          ),
        ],
      ),
    );
  }
}
