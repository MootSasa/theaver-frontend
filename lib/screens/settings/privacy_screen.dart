import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/account_manager.dart';
import '../../services/app_lock_service.dart';
import '../../services/auth_service.dart';
import '../../services/deep_link_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/privacy_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../services/tiling_layout_controller.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/privacy/privacy_protection_header.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../auth/login_screen.dart';
import 'app_lock_screen.dart';
import 'auto_delete_messages_screen.dart';
import 'blocked_users_screen.dart';
import 'change_email_screen.dart';
import 'devices_screen.dart';
import 'privacy_detail_screen.dart';
import 'two_factor_screen.dart';

/// Unified Telegram-style Privacy & Security hub:
/// interactive protection ring header → Security controls → 10 Privacy rules
/// with live exception counts → Read receipts & Account lifecycle.
class PrivacyScreen extends StatefulWidget {
  const PrivacyScreen({super.key});

  @override
  State<PrivacyScreen> createState() => _PrivacyScreenState();
}

class _PrivacyScreenState extends State<PrivacyScreen> {
  bool _initialLoadPending = false;

  @override
  void initState() {
    super.initState();
    _initialLoadPending = !context.read<PrivacySettingsProvider>().hasLoadedPrivacy;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<PrivacySettingsProvider>().loadAll().whenComplete(() {
        if (mounted && _initialLoadPending) {
          setState(() => _initialLoadPending = false);
        }
      });
    });
  }

  String _visibilityWithExceptions(
    AppLocalizations l10n,
    PrivacyVisibility visibility,
    String ruleType,
    Map<String, PrivacyExceptionCount> counts,
  ) {
    final base = switch (visibility) {
      PrivacyVisibility.everybody => l10n.translate('privacy_everybody'),
      PrivacyVisibility.contacts => l10n.translate('privacy_contacts'),
      PrivacyVisibility.nobody => l10n.translate('privacy_nobody'),
    };
    final c = counts[ruleType];
    if (c == null || c.total == 0) return base;

    final parts = <String>[];
    if (visibility != PrivacyVisibility.everybody && c.always > 0) {
      parts.add('+${c.always}');
    }
    if (visibility != PrivacyVisibility.nobody && c.never > 0) {
      parts.add('−${c.never}');
    }
    if (parts.isEmpty) return base;
    return '$base (${parts.join(', ')})';
  }

  String _maskEmail(String email) {
    final trimmed = email.trim();
    final at = trimmed.indexOf('@');
    if (at <= 1) return trimmed;
    final local = trimmed.substring(0, at);
    final domain = trimmed.substring(at);
    final visible = local.length <= 2 ? local.substring(0, 1) : local.substring(0, 2);
    return '$visible•••$domain';
  }

  String _ttlLabel(AppLocalizations l10n, int months) {
    switch (months) {
      case 1:
        return l10n.translate('security_account_ttl_1m');
      case 3:
        return l10n.translate('security_account_ttl_3m');
      case 6:
        return l10n.translate('security_account_ttl_6m');
      case 12:
        return l10n.translate('security_account_ttl_12m');
      case 18:
        return l10n.translate('security_account_ttl_18m');
      case 24:
        return l10n.translate('security_account_ttl_24m');
      default:
        return '$months ${l10n.translate('security_account_ttl_months')}';
    }
  }

  void _push(Widget screen) {
    Navigator.of(context)
        .push(SwipeBackPageRoute(builder: (_) => screen))
        .then((_) {
      if (mounted) {
        context.read<PrivacySettingsProvider>().loadActiveSessionsCount();
        setState(() {});
      }
    });
  }

  void _openRuleDetail({
    required String title,
    required String field,
    required String ruleType,
    bool allowNobody = true,
  }) {
    _push(
      PrivacyDetailScreen(
        title: title,
        field: field,
        ruleType: ruleType,
        allowNobody: allowNobody,
      ),
    );
  }

  void _showAccountTTLPicker(PrivacySettingsProvider provider) {
    final l10n = context.l10n;
    const options = [1, 3, 6, 12, 18, 24];
    showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('security_account_ttl_title'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (ctx) => TheavInsetGroup(
        margin: EdgeInsets.zero,
        dividerIndent: 16,
        footer: l10n.translate('security_account_ttl_desc'),
        children: [
          for (final months in options)
            TheavListRow(
              title: _ttlLabel(l10n, months),
              trailing: TheavCheckCircle(
                selected: provider.accountTTLMonths == months,
                size: 22,
              ),
              onTap: () async {
                Navigator.of(ctx).pop();
                final ok = await provider.saveAccountTTL(months);
                if (!mounted) return;
                if (!ok) {
                  GlassToastService()
                      .showError(context, l10n.translate('common_error'));
                }
              },
            ),
        ],
      ),
    );
  }

  Future<void> _showDeleteAccountSheet(PrivacySettingsProvider provider) async {
    final l10n = context.l10n;
    final deleted = await showTheavModalSheet<bool>(
      context: context,
      title: l10n.translate('security_delete_account_sheet_title'),
      builder: (_) => _DeleteAccountSheetBody(provider: provider),
    );
    if (deleted == true && mounted) {
      final toastMsg = l10n.translate('security_delete_account_scheduled_toast');
      TilingLayoutController.instance.closeAllChats();
      final nav = DeepLinkService().navigatorKey.currentState ??
          Navigator.of(context, rootNavigator: true);
      nav.pushAndRemoveUntil(
        SwipeBackPageRoute(builder: (_) => const LoginScreen()),
        (route) => false,
      );
      await AuthService.logout();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final navCtx = DeepLinkService().navigatorKey.currentContext;
        if (navCtx != null && navCtx.mounted) {
          GlassToastService().show(navCtx, toastMsg);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final acc = AccountManager().currentAccount;
    final cachedEmail = SettingsService().userProfile?.email ?? '';
    final email = (acc?.email?.isNotEmpty == true ? acc!.email! : cachedEmail);
    final emailVerified = acc?.emailVerified ?? false;

    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: l10n.translate('privacy_and_security_title'),
      body: Consumer2<PrivacySettingsProvider, AppLockService>(
        builder: (context, provider, appLock, _) {
          final showSkeleton = !provider.hasLoadedPrivacy &&
              (provider.isLoading || _initialLoadPending);
          final p = provider.privacy;
          final tfa = provider.twoFactor;
          final counts = p.exceptionCounts;

          final blockedValue = provider.blockedUsers.isEmpty
              ? l10n.translate('privacy_none')
              : '${provider.blockedUsers.length}';
          final sessionsValue = provider.activeSessionsCount != null
              ? '${provider.activeSessionsCount}'
              : '';
          final emailValue = email.isEmpty
              ? l10n.translate('privacy_not_set')
              : (emailVerified
                  ? _maskEmail(email)
                  : l10n.translate('email_status_unverified'));

          final isGlass = TheavSurfaceStyle.of(context).isGlass;
          Widget? valueSkeleton(bool loading, {double width = 58}) => loading
              ? TheavInlineValueSkeleton(
                  loading: true,
                  width: width,
                  child: const SizedBox.shrink(),
                )
              : null;

          return SkeletonScope(
            active: showSkeleton,
            child: ListView(
              padding: EdgeInsets.only(
                top: topClearance,
                bottom: 36,
              ),
              children: [
              TheavSkeleton(
                loading: showSkeleton,
                showDelay: Duration.zero,
                skeleton: const TheavHeaderBannerSkeleton(showBottomBar: false),
                child: PrivacyProtectionHeader(
                  emailVerified: emailVerified,
                  twoFactorEnabled: tfa.enabled,
                  passcodeEnabled: appLock.hasPin,
                  onSetupEmail: () => _push(const ChangeEmailScreen()),
                  onSetupTwoFactor: () => _push(const TwoFactorScreen()),
                  onSetupPasscode: () => _push(const AppLockScreen()),
                ),
              ),

              // 1. Security block
              TheavInsetGroup(
                header: l10n.translate('security_title'),
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Prohibition(),
                      tone: PrivacyTone.rose,
                    ),
                    title: l10n.translate('privacy_blocked_short'),
                    valueText: showSkeleton ? null : blockedValue,
                    trailing: valueSkeleton(showSkeleton, width: 38),
                    showChevron: true,
                    onTap: () => _push(const BlockedUsersScreen()),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Laptop(),
                      tone: PrivacyTone.sky,
                    ),
                    title: l10n.translate('devices_title'),
                    valueText: showSkeleton ? null : sessionsValue,
                    trailing: valueSkeleton(showSkeleton, width: 28),
                    showChevron: true,
                    onTap: () => _push(const DevicesScreen()),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Lock(),
                      tone: PrivacyTone.lavender,
                    ),
                    title: l10n.translate('privacy_passcode_short'),
                    valueText: appLock.hasPin
                        ? l10n.translate('privacy_on')
                        : l10n.translate('privacy_off'),
                    showChevron: true,
                    onTap: () => _push(const AppLockScreen()),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Key(),
                      tone: PrivacyTone.peach,
                    ),
                    title: l10n.translate('privacy_2fa_short'),
                    valueText: showSkeleton
                        ? null
                        : (tfa.enabled
                            ? l10n.translate('privacy_on')
                            : l10n.translate('privacy_off')),
                    trailing: valueSkeleton(showSkeleton, width: 42),
                    showChevron: true,
                    onTap: () => _push(const TwoFactorScreen()),
                  ),
                  TheavListRow(
                    leading: PrivacyIconBadge(
                      icon: const iconoir.Mail(),
                      tone: emailVerified
                          ? PrivacyTone.mint
                          : PrivacyTone.peach,
                    ),
                    title: l10n.translate('privacy_account_email'),
                    valueText: showSkeleton ? null : emailValue,
                    trailing: valueSkeleton(showSkeleton, width: 78),
                    showChevron: true,
                    onTap: () => _push(const ChangeEmailScreen()),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Timer(),
                      tone: PrivacyTone.lilac,
                    ),
                    title: l10n.translate('privacy_auto_delete_title'),
                    valueText: showSkeleton
                        ? null
                        : AutoDeleteMessagesScreen.formatShortBadge(
                            l10n,
                            p.defaultMessageAutoDeleteTime,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 48),
                    showChevron: true,
                    onTap: () => _push(const AutoDeleteMessagesScreen()),
                  ),
                ],
              ),

              // 2. Privacy rules block (10 unified Telegram-grade rules)
              TheavInsetGroup(
                header: l10n.translate('privacy_title'),
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Phone(),
                      tone: PrivacyTone.mint,
                    ),
                    title: l10n.translate('privacy_phone_number'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.phoneNumberVisibility,
                            'phone_number',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 64),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_phone_number'),
                      field: 'phone_number_visibility',
                      ruleType: 'phone_number',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Clock(),
                      tone: PrivacyTone.sage,
                    ),
                    title: l10n.translate('privacy_last_seen'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.lastSeenVisibility,
                            'last_seen',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 58),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_last_seen'),
                      field: 'last_seen_visibility',
                      ruleType: 'last_seen',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.MediaImage(),
                      tone: PrivacyTone.sky,
                    ),
                    title: l10n.translate('privacy_profile_photo'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.profilePhotoVisibility,
                            'profile_photo',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 52),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_profile_photo'),
                      field: 'profile_photo_visibility',
                      ruleType: 'profile_photo',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.ForwardMessage(),
                      tone: PrivacyTone.lilac,
                    ),
                    title: l10n.translate('privacy_forwarded_messages'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.forwardedMessages,
                            'forwarded_messages',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 60),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_forwarded_messages'),
                      field: 'forwarded_messages',
                      ruleType: 'forwarded_messages',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.PhoneIncome(),
                      tone: PrivacyTone.sky,
                    ),
                    title: l10n.translate('privacy_calls'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.callPrivacy,
                            'call',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 56),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_calls'),
                      field: 'call_privacy',
                      ruleType: 'call',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Microphone(),
                      tone: PrivacyTone.lavender,
                    ),
                    title: l10n.translate('privacy_voice_messages'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.voiceMessagesPrivacy,
                            'voice_messages',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 54),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_voice_messages'),
                      field: 'voice_messages_privacy',
                      ruleType: 'voice_messages',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.ChatBubble(),
                      tone: PrivacyTone.mint,
                    ),
                    title: l10n.translate('privacy_messages'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.messagesPrivacy,
                            'messages',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 58),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_messages'),
                      field: 'messages_privacy',
                      ruleType: 'messages',
                      allowNobody: false,
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Group(),
                      tone: PrivacyTone.sage,
                    ),
                    title: l10n.translate('privacy_groups_channels'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.groupsChannelsPrivacy,
                            'groups_channels',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 62),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_groups_channels'),
                      field: 'groups_channels_privacy',
                      ruleType: 'groups_channels',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.User(),
                      tone: PrivacyTone.lavender,
                    ),
                    title: l10n.translate('privacy_bio'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.bioVisibility,
                            'bio',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 52),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_bio'),
                      field: 'bio_visibility',
                      ruleType: 'bio',
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.BirthdayCake(),
                      tone: PrivacyTone.peach,
                    ),
                    title: l10n.translate('privacy_birthday'),
                    valueText: showSkeleton
                        ? null
                        : _visibilityWithExceptions(
                            l10n,
                            p.birthdayVisibility,
                            'birthday',
                            counts,
                          ),
                    trailing: valueSkeleton(showSkeleton, width: 60),
                    showChevron: true,
                    onTap: () => _openRuleDetail(
                      title: l10n.translate('privacy_birthday'),
                      field: 'birthday_visibility',
                      ruleType: 'birthday',
                    ),
                  ),
                ],
              ),

              // 3. Messages & Account lifecycle
              TheavInsetGroup(
                header: l10n.translate('privacy_account_section'),
                footer: l10n.translate('security_account_ttl_desc'),
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.DoubleCheck(),
                      tone: PrivacyTone.sky,
                    ),
                    title: l10n.translate('privacy_read_receipts'),
                    trailing: TheavInlineValueSkeleton(
                      loading: showSkeleton,
                      width: 46,
                      height: 24,
                      transitionDuration: isGlass ? Duration.zero : null,
                      child: TheavSwitch(
                        value: p.showReadReceipts,
                        onChanged: (v) async {
                          final ok = await provider.updatePrivacyField(
                            'show_read_receipts',
                            v,
                          );
                          if (!mounted) return;
                          if (!ok) {
                            GlassToastService().showError(
                              this.context,
                              l10n.translate('common_error'),
                            );
                          }
                        },
                      ),
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Calendar(),
                      tone: PrivacyTone.peach,
                    ),
                    title: l10n.translate('security_account_ttl_if_away'),
                    valueText: showSkeleton
                        ? null
                        : _ttlLabel(l10n, provider.accountTTLMonths),
                    trailing: valueSkeleton(showSkeleton, width: 68),
                    showChevron: true,
                    onTap: () => _showAccountTTLPicker(provider),
                  ),
                ],
              ),

              // 4. Delete account (isolated destructive card)
              TheavInsetGroup(
                footer: l10n.translate('security_delete_account_subtitle'),
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Trash(),
                      isDestructive: true,
                    ),
                    title: l10n.translate('security_delete_account_title'),
                    isDestructive: true,
                    showChevron: true,
                    onTap: () => _showDeleteAccountSheet(provider),
                  ),
                ],
              ),
            ],
          ),
          );
        },
      ),
    );
  }
}

/// Guided modal sheet for scheduling account deletion (zero controller leaks,
/// inline password eye toggles, and 2FA hint reminder).
class _DeleteAccountSheetBody extends StatefulWidget {
  final PrivacySettingsProvider provider;

  const _DeleteAccountSheetBody({required this.provider});

  @override
  State<_DeleteAccountSheetBody> createState() =>
      _DeleteAccountSheetBodyState();
}

class _DeleteAccountSheetBodyState extends State<_DeleteAccountSheetBody> {
  final _codeCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _twoFactorCtrl = TextEditingController();

  bool _requested = false;
  bool _hasEmail = true;
  bool _requires2FA = false;
  bool _obscurePassword = true;
  bool _obscure2FA = true;
  bool _loading = false;
  String _maskedEmail = '';
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _requires2FA = widget.provider.twoFactor.enabled;
  }

  @override
  void dispose() {
    _codeCtrl.dispose();
    _passwordCtrl.dispose();
    _twoFactorCtrl.dispose();
    super.dispose();
  }

  String _mapError(AppLocalizations l10n, Map<String, dynamic> res) {
    final err = res['error']?.toString() ?? '';
    switch (err) {
      case 'email_not_configured':
        return l10n.translate('email_error_not_configured');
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

  Future<void> _requestCode() async {
    final l10n = context.l10n;
    setState(() {
      _loading = true;
      _errorText = null;
    });
    final res = await widget.provider.sendDeleteAccountCode(
      locale: l10n.locale.languageCode,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      setState(() {
        _loading = false;
        _requested = true;
        _hasEmail = res['has_email'] == true;
        _maskedEmail = res['masked_email']?.toString() ?? '';
        if (res['requires_2fa'] == true) {
          _requires2FA = true;
        }
      });
    } else {
      setState(() {
        _loading = false;
        _errorText = _mapError(l10n, res);
      });
    }
  }

  Future<void> _confirmDelete() async {
    final l10n = context.l10n;
    final code = _codeCtrl.text.trim();
    final pwd = _passwordCtrl.text;
    if (_hasEmail && code.length < 4) {
      setState(() => _errorText = l10n.translate('email_error_invalid_code'));
      return;
    }
    if (!_hasEmail && pwd.isEmpty) {
      setState(
        () => _errorText = l10n.translate('email_error_invalid_password'),
      );
      return;
    }
    setState(() {
      _loading = true;
      _errorText = null;
    });
    final res = await widget.provider.confirmDeleteAccount(
      code: _hasEmail ? code : null,
      password: _hasEmail ? null : pwd,
      twoFactorPassword: _twoFactorCtrl.text,
      locale: l10n.locale.languageCode,
    );
    if (!mounted) return;
    if (res['success'] == true) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _loading = false;
        if (res['requires_2fa'] == true) _requires2FA = true;
        _errorText = _mapError(l10n, res);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final rose = PrivacyPastelPalette.resolve(context, PrivacyTone.rose);
    final hint = widget.provider.twoFactor.passwordHint.trim();

    return SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: rose.softFill,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Text(
              l10n.translate('security_delete_account_warning'),
              style: TextStyle(
                color: palette.onSurface,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ),
          if (_requested) ...[
            const SizedBox(height: 14),
            if (_hasEmail)
              Padding(
                padding: const EdgeInsets.only(bottom: 10, left: 2),
                child: Text(
                  l10n
                      .translate('security_delete_account_code_sent')
                      .replaceAll('{email}', _maskedEmail),
                  style: TextStyle(
                    color: palette.primary,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            TheavInsetGroup(
              margin: EdgeInsets.zero,
              dividerIndent: 16,
              children: [
                if (_hasEmail)
                  TheavInlineTextField(
                    controller: _codeCtrl,
                    autofocus: true,
                    keyboardType: TextInputType.number,
                    maxLength: 6,
                    placeholder:
                        l10n.translate('security_delete_account_code_label'),
                  )
                else
                  TheavInlineTextField(
                    controller: _passwordCtrl,
                    autofocus: true,
                    obscureText: _obscurePassword,
                    placeholder: l10n
                        .translate('security_delete_account_password_label'),
                    suffix: GestureDetector(
                      onTap: () =>
                          setState(() => _obscurePassword = !_obscurePassword),
                      child: _obscurePassword
                          ? iconoir.Eye(
                              width: 19, height: 19, color: palette.subtext)
                          : iconoir.EyeClosed(
                              width: 19, height: 19, color: palette.subtext),
                    ),
                  ),
                if (_requires2FA)
                  TheavInlineTextField(
                    controller: _twoFactorCtrl,
                    obscureText: _obscure2FA,
                    placeholder: hint.isNotEmpty
                        ? '${l10n.translate('security_delete_account_2fa_label')} ($hint)'
                        : l10n.translate('security_delete_account_2fa_label'),
                    suffix: GestureDetector(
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
          ],
          if (_errorText != null) ...[
            const SizedBox(height: 10),
            Text(
              _errorText!,
              style: TextStyle(color: palette.error, fontSize: 13),
            ),
          ],
          const SizedBox(height: 16),
          PrivacyActionButton(
            label: _requested
                ? l10n.translate('security_delete_account_confirm_btn')
                : l10n.translate('security_delete_account_send_code'),
            isDestructive: true,
            isLoading: _loading,
            onPressed: _requested ? _confirmDelete : _requestCode,
          ),
        ],
      ),
    );
  }
}
