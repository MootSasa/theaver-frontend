import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../config/app_config.dart';
import '../../l10n/app_localizations.dart';
import '../../services/app_icon_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/update_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/link_opener.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/os_standard_app_icons.dart' show SquircleBorder;
import '../../widgets/settings/settings_floating_header.dart';
import 'service_menu_screen.dart';
import 'widgets/update_dialog.dart';

/// "About Theaver" settings screen built on Theaver's unified design system:
/// - Compact hero header with 5-tap hidden `Debug // W.I.P` activation
/// - Update status & channel switcher (`TheavSwitch` + `TheavCheckCircle`)
/// - Direct in-app links to official channels & community chats (`@theaver_*`)
/// - Source code commit badge and Privacy Policy sheet
class AboutTheaverScreen extends StatefulWidget {
  static const String debugMenuUnlockedKey = 'debug_menu_unlocked';

  /// Optional link opener hook for widget tests.
  final Future<void> Function(String url)? onOpenLinkOverride;

  const AboutTheaverScreen({
    super.key,
    this.onOpenLinkOverride,
  });

  @override
  State<AboutTheaverScreen> createState() => _AboutTheaverScreenState();
}

class _AboutTheaverScreenState extends State<AboutTheaverScreen> {
  bool _debugUnlocked = false;
  bool _autoCheckEnabled = true;
  String _selectedChannel = 'beta';
  bool _isChecking = false;

  int _tapCount = 0;
  DateTime? _lastTapTime;

  @override
  void initState() {
    super.initState();
    if (!kIsWeb) {
      unawaited(AppUpdateService.instance.init());
    }
    unawaited(_loadPrefs());
  }

  Future<void> _loadPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final unlocked =
          prefs.getBool(AboutTheaverScreen.debugMenuUnlockedKey) ?? false;
      final autoCheck = kIsWeb
          ? false
          : await AppUpdateService.instance.isAutoCheckEnabled();
      final channel = kIsWeb
          ? (AppConfig.webDomainChannel ?? 'stable')
          : await AppUpdateService.instance.getChannel();
      if (!mounted) return;
      setState(() {
        _debugUnlocked = unlocked;
        _autoCheckEnabled = autoCheck;
        _selectedChannel = channel;
      });
    } catch (e) {
      debugPrint('[AboutTheaverScreen] Failed to load prefs: $e');
    }
  }

  Future<void> _handleInfoTap() async {
    HapticUtils.tap();
    final now = DateTime.now();
    if (_lastTapTime == null ||
        now.difference(_lastTapTime!) > const Duration(seconds: 2)) {
      _tapCount = 0;
    }
    _lastTapTime = now;
    _tapCount++;

    if (_tapCount < 5) return;
    _tapCount = 0;

    if (!_debugUnlocked) {
      final l10n = context.l10n;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(AboutTheaverScreen.debugMenuUnlockedKey, true);
      } catch (e) {
        debugPrint('[AboutTheaverScreen] Failed to persist debug unlock: $e');
      }
      if (!mounted) return;
      setState(() => _debugUnlocked = true);
      GlassToastService().show(
        context,
        l10n.translate('about_debug_unlocked'),
      );
    } else {
      await _openServiceMenu();
    }
  }

  Future<void> _openServiceMenu() async {
    HapticUtils.tap();
    await Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => const ServiceMenuScreen(),
      ),
    );
    await _loadPrefs();
  }

  Future<void> _checkForUpdates() async {
    if (kIsWeb || _isChecking) return;
    HapticUtils.tap();
    final l10n = context.l10n;
    setState(() => _isChecking = true);
    try {
      final info = await AppUpdateService.instance.checkForUpdate(silent: false);
      if (!mounted) return;
      if (info.hasUpdate) {
        await UpdateDialog.show(context, info, isManual: true);
      } else {
        GlassToastService().show(
          context,
          l10n.translate('update_up_to_date'),
        );
      }
    } catch (e) {
      if (!mounted) return;
      GlassToastService().show(
        context,
        l10n.translate('update_check_error', {'error': e.toString()}),
      );
    } finally {
      if (mounted) {
        setState(() => _isChecking = false);
      }
    }
  }

  Future<void> _openLink(String rawUrl) async {
    HapticUtils.tap();
    if (widget.onOpenLinkOverride != null) {
      await widget.onOpenLinkOverride!(rawUrl);
      return;
    }
    if (!mounted) return;
    await LinkOpener.openUrl(context, rawUrl);
  }

  Future<void> _openExternalUri(Uri uri) async {
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('[AboutTheaverScreen] Failed to open $uri: $e');
    }
  }

  Future<void> _openSourceCommit() async {
    HapticUtils.tap();
    final commit = AppConfig.gitCommit.trim();
    final url = commit.isNotEmpty
        ? '${AppConfig.sourceCodeUrl}/commit/$commit'
        : AppConfig.sourceCodeUrl;
    if (widget.onOpenLinkOverride != null) {
      await widget.onOpenLinkOverride!(url);
      return;
    }
    if (!mounted) return;
    await LinkOpener.openUrl(context, url);
  }

  void _showPrivacySheet() {
    HapticUtils.tap();
    final l10n = context.l10n;

    showTheavModalSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => const SizedBox.shrink(),
      customSheetBuilder: (sheetCtx) {
        final palette = sheetCtx.theav;

        return SettingsAttachedSheet(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  iconoir.ShieldCheck(
                    width: 24,
                    height: 24,
                    color: palette.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      l10n.translate('about_privacy_policy'),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                        color: palette.onSurface,
                      ),
                    ),
                  ),
                  _SheetCloseButton(
                    iconColor: palette.subtext,
                    borderColor: palette.divider,
                    onTap: () => Navigator.of(sheetCtx).maybePop(),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                l10n.translate('about_privacy_summary'),
                style: TextStyle(
                  fontSize: 14.5,
                  height: 1.48,
                  color: palette.onSurface.withValues(alpha: 0.88),
                ),
              ),
              const SizedBox(height: 20),
              TheavFloatingPillButton(
                label: l10n.translate('about_open_in_browser'),
                icon: const iconoir.OpenNewWindow(
                  width: 18,
                  height: 18,
                  color: Colors.white,
                ),
                isPrimary: true,
                height: 48,
                onTap: () async {
                  HapticUtils.tap();
                  Navigator.of(sheetCtx).maybePop();
                  final uri = Uri.tryParse(AppConfig.privacyPolicyUrl);
                  if (uri != null) {
                    await _openExternalUri(uri);
                  }
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _showUpdateSettingsSheet() {
    HapticUtils.tap();

    showTheavModalSheet<void>(
      context: context,
      enableDrag: false,
      builder: (_) => const SizedBox.shrink(),
      customSheetBuilder: (sheetCtx) {
        final l10n = sheetCtx.l10n;
        final palette = sheetCtx.theav;
        final isDark = Theme.of(sheetCtx).brightness == Brightness.dark;
        final cardBg = (isDark ? Colors.white : Colors.black)
            .withValues(alpha: isDark ? 0.06 : 0.04);

        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            Future<void> selectChannel(String channel) async {
              HapticUtils.selection();
              if (kIsWeb && AppConfig.webDomainChannel != null) {
                final targetUrl = AppConfig.getWebChannelUrl(channel);
                final uri = Uri.tryParse(targetUrl);
                if (uri != null) {
                  Navigator.of(sheetCtx).maybePop();
                  await _openExternalUri(uri);
                  return;
                }
              }
              await AppUpdateService.instance.setChannel(channel);
              if (mounted) {
                setState(() => _selectedChannel = channel);
              }
              setSheetState(() {});
            }

            Future<void> toggleAutoCheck(bool value) async {
              HapticUtils.selection();
              await AppUpdateService.instance.setAutoCheckEnabled(value);
              if (mounted) {
                setState(() => _autoCheckEnabled = value);
              }
              setSheetState(() {});
            }

            return SettingsAttachedSheet(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        iconoir.ControlSlider(
                          width: 22,
                          height: 22,
                          color: palette.primary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            l10n.translate('about_update_settings'),
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.3,
                              color: palette.onSurface,
                            ),
                          ),
                        ),
                        _SheetCloseButton(
                          iconColor: palette.subtext,
                          borderColor: palette.divider,
                          onTap: () => Navigator.of(sheetCtx).maybePop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    if (!kIsWeb) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: cardBg,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    l10n.translate('about_auto_check_updates'),
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      color: palette.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    l10n.translate(
                                      'about_auto_check_updates_desc',
                                    ),
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      height: 1.35,
                                      color: palette.subtext,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            TheavSwitch(
                              value: _autoCheckEnabled,
                              onChanged: toggleAutoCheck,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 18),
                    ],

                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 8),
                      child: Text(
                        l10n.translate('about_update_channel'),
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: palette.primary,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),

                    _ChannelOptionTile(
                      title: kIsWeb ? 'Stable (theaver.app)' : 'Stable',
                      subtitle: l10n.translate('about_channel_stable_desc'),
                      selected: _selectedChannel == 'stable',
                      accent: palette.primary,
                      cardBg: cardBg,
                      textPrimary: palette.onSurface,
                      textSecondary: palette.subtext,
                      onTap: () => selectChannel('stable'),
                    ),
                    const SizedBox(height: 8),
                    _ChannelOptionTile(
                      title: kIsWeb ? 'Beta (beta.theaver.app)' : 'Beta',
                      subtitle: l10n.translate('about_channel_beta_desc'),
                      selected: _selectedChannel == 'beta',
                      accent: palette.primary,
                      cardBg: cardBg,
                      textPrimary: palette.onSurface,
                      textSecondary: palette.subtext,
                      onTap: () => selectChannel('beta'),
                    ),
                    const SizedBox(height: 8),
                    _ChannelOptionTile(
                      title: kIsWeb ? 'Alpha (alpha.theaver.app)' : 'Alpha',
                      subtitle: l10n.translate('about_channel_alpha_desc'),
                      selected: _selectedChannel == 'alpha',
                      accent: palette.primary,
                      cardBg: cardBg,
                      textPrimary: palette.onSurface,
                      textSecondary: palette.subtext,
                      onTap: () => selectChannel('alpha'),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _formatLastChecked(AppLocalizations l10n, DateTime? dt) {
    if (dt == null) {
      return l10n.translate('about_last_checked_never');
    }
    final local = dt.toLocal();
    final monthName = l10n.translate('month_gen_${local.month}');
    final dateStr = '${local.day} $monthName';
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final timeStr = '$hh:$mm';
    return l10n.translate('about_last_checked', {
      'date': dateStr,
      'time': timeStr,
    });
  }

  Widget _buildHeroHeader(
    BuildContext context,
    AppLocalizations l10n,
    String versionTitle,
  ) {
    final palette = context.theav;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconService = AppIconService.of(context, listen: false);

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 6, 24, 14),
      child: GestureDetector(
        key: const ValueKey('about_hero_version'),
        behavior: HitTestBehavior.opaque,
        onTap: _handleInfoTap,
        child: Column(
          children: [
            ListenableBuilder(
              listenable: iconService,
              builder: (context, _) {
                final activeVariant = iconService.activeVariant;
                return Container(
                  key: ValueKey('about_app_icon_${activeVariant.id}'),
                  width: 72,
                  height: 72,
                  decoration: ShapeDecoration(
                    shape: const SquircleBorder(),
                    shadows: [
                      BoxShadow(
                        color: Colors.black
                            .withValues(alpha: isDark ? 0.42 : 0.16),
                        blurRadius: 14,
                        offset: const Offset(0, 5),
                      ),
                    ],
                  ),
                  child: ClipPath(
                    clipper: const ShapeBorderClipper(
                      shape: SquircleBorder(),
                    ),
                    child: Image.asset(
                      activeVariant.assetPath,
                      fit: BoxFit.cover,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            Text(
              versionTitle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 19,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.3,
                color: palette.onSurface,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              l10n.translate('about_app_description'),
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                color: palette.subtext,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final bottomPadding =
        math.max(36.0, MediaQuery.paddingOf(context).bottom + 24.0);

    final versionTitle =
        'Theaver ${AppConfig.currentVersion}${AppConfig.currentBuildNumber > 0 ? ' (${AppConfig.currentBuildNumber})' : ''}';

    return SettingsFloatingScaffold(
      title: l10n.translate('about_title'),
      body: ListView(
        physics: TheavScrollBehavior.settingsPhysicsOf(context),
        padding: EdgeInsets.only(
          top: topClearance,
          bottom: bottomPadding,
        ),
        children: [
          _buildHeroHeader(context, l10n, versionTitle),

          // 1. Updates & hidden Debug // W.I.P
          if (!kIsWeb || _debugUnlocked)
            TheavInsetGroup(
              header: l10n.translate('about_info_section'),
              children: [
                if (!kIsWeb)
                  ValueListenableBuilder<AppUpdateDownloadState>(
                    valueListenable: AppUpdateService.instance.stateNotifier,
                    builder: (context, state, _) {
                      final checking = _isChecking ||
                          state.status == AppUpdateStatus.checking;
                      final update = state.availableUpdate;
                      final hasUpdate =
                          state.hasAvailableUpdate && update != null;
                      final subtitleText = hasUpdate
                          ? l10n.translate('about_update_available_sub', {
                              'version': update.latestVersion,
                              'build': update.latestBuild.toString(),
                            })
                          : _formatLastChecked(l10n, state.lastCheckedAt);

                      return TheavListRow(
                        key: const ValueKey('about_updates_row'),
                        leading: checking
                            ? SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.0,
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    palette.primary,
                                  ),
                                ),
                              )
                            : iconoir.RefreshDouble(
                                width: 22,
                                height: 22,
                                color: palette.primary,
                              ),
                        title: l10n.translate('about_updates_title'),
                        subtitleWidget: Text(
                          subtitleText,
                          style: TextStyle(
                            color: hasUpdate ? palette.primary : palette.subtext,
                            fontSize: 13,
                            height: 1.3,
                          ),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (hasUpdate)
                              Container(
                                width: 8,
                                height: 8,
                                margin: const EdgeInsets.only(right: 6),
                                decoration: BoxDecoration(
                                  color: palette.primary,
                                  shape: BoxShape.circle,
                                ),
                              ),
                            Tooltip(
                              message: l10n.translate('about_update_settings'),
                              child: GestureDetector(
                                onTap: _showUpdateSettingsSheet,
                                behavior: HitTestBehavior.opaque,
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: iconoir.ControlSlider(
                                    width: 20,
                                    height: 20,
                                    color: palette.primary,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        onTap: _checkForUpdates,
                      );
                    },
                  ),
                if (_debugUnlocked)
                  TheavListRow(
                    key: const ValueKey('about_debug_row'),
                    leading: iconoir.Flask(
                      width: 22,
                      height: 22,
                      color: palette.primary,
                    ),
                    title: 'Debug // W.I.P',
                    subtitle: l10n.translate('about_debug_subtitle'),
                    showChevron: true,
                    onTap: _openServiceMenu,
                  ),
              ],
            ),

          // 2. Official Channels
          TheavInsetGroup(
            header: l10n.translate('about_links_section'),
            children: [
              TheavListRow(
                key: const ValueKey('about_link_news'),
                leading: iconoir.Megaphone(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('about_news_channel'),
                showChevron: true,
                onTap: () => _openLink(AppConfig.newsChannelUrl),
              ),
              TheavListRow(
                key: const ValueKey('about_link_beta'),
                leading: iconoir.Megaphone(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('about_beta_channel'),
                showChevron: true,
                onTap: () => _openLink(AppConfig.betaChannelUrl),
              ),
            ],
          ),

          // 3. Community Chats
          TheavInsetGroup(
            header: l10n.trOr('about_community_section', 'Сообщество'),
            children: [
              TheavListRow(
                key: const ValueKey('about_link_chat'),
                leading: iconoir.Community(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('about_official_chat'),
                showChevron: true,
                onTap: () => _openLink(AppConfig.officialChatUrl),
              ),
              TheavListRow(
                key: const ValueKey('about_link_discussion'),
                leading: iconoir.ChatBubble(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('about_discussion_chat'),
                showChevron: true,
                onTap: () => _openLink(AppConfig.floodChatUrl),
              ),
            ],
          ),

          // 4. Source Code & Privacy Policy
          TheavInsetGroup(
            header: l10n.trOr('about_project_section', 'О проекте'),
            children: [
              TheavListRow(
                key: const ValueKey('about_link_source'),
                leading: iconoir.Github(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('about_source_code'),
                trailing: Text(
                  'commit ${AppConfig.shortGitCommit}',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: palette.primary,
                  ),
                ),
                onTap: _openSourceCommit,
              ),
              TheavListRow(
                key: const ValueKey('about_link_privacy'),
                leading: iconoir.ShieldCheck(
                  width: 22,
                  height: 22,
                  color: palette.primary,
                ),
                title: l10n.translate('about_privacy_policy'),
                showChevron: true,
                onTap: _showPrivacySheet,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SheetCloseButton extends StatelessWidget {
  final Color iconColor;
  final Color borderColor;
  final VoidCallback onTap;

  const _SheetCloseButton({
    required this.iconColor,
    required this.borderColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticUtils.tap();
        onTap();
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: 34,
        height: 34,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: borderColor, width: 0.7),
        ),
        child: Center(
          child: iconoir.Xmark(
            width: 17,
            height: 17,
            color: iconColor,
          ),
        ),
      ),
    );
  }
}

class _ChannelOptionTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final Color accent;
  final Color cardBg;
  final Color textPrimary;
  final Color textSecondary;
  final VoidCallback onTap;

  const _ChannelOptionTile({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accent,
    required this.cardBg,
    required this.textPrimary,
    required this.textSecondary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected ? accent.withValues(alpha: 0.12) : cardBg,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TheavCheckCircle(
                selected: selected,
                size: 22,
                activeColor: accent,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
