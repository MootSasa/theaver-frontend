import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/glass_toast_service.dart';
import '../../services/notification_service.dart';
import '../../services/notification_settings_launcher.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/push_service_detector.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/notifications/huawei_autostart_prompt.dart';
import '../../widgets/notifications/notification_keywords_card.dart';
import '../../widgets/notifications/notification_status_header.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'badge_settings_screen.dart';
import 'chat_type_notifications_screen.dart';
import 'notification_exceptions_screen.dart';
import 'widgets/sound_picker_sheet.dart';

/// Unified Notifications & Sounds settings hub in classic Theaver design.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen>
    with WidgetsBindingObserver {
  bool _isSendingTest = false;
  bool _canUseFullScreenIntent = true;
  bool _osPermissionGranted = true;
  bool _initialLoadPending = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final provider = context.read<NotificationSettingsProvider>();
    _initialLoadPending = !provider.hasLoadedSettings && !provider.isInitialized;
    _refreshSystemPermissions();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final p = context.read<NotificationSettingsProvider>();
      final Future<void> task =
          p.isInitialized ? p.refreshFromServer() : p.init();
      task.whenComplete(() {
        if (mounted && _initialLoadPending) {
          setState(() => _initialLoadPending = false);
        }
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshSystemPermissions();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _refreshSystemPermissions() async {
    final canFullScreen =
        await NotificationSettingsLauncher.canUseFullScreenIntent();
    bool osGranted = true;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      try {
        final status = await Permission.notification.status;
        osGranted = status.isGranted || status.isProvisional;
      } catch (_) {
        osGranted = true;
      }
    }
    if (!mounted) return;
    if (canFullScreen != _canUseFullScreenIntent ||
        osGranted != _osPermissionGranted) {
      setState(() {
        _canUseFullScreenIntent = canFullScreen;
        _osPermissionGranted = osGranted;
      });
    }
  }

  Future<void> _requestOsPermission() async {
    HapticUtils.tap();
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS)) return;
    try {
      final result = await Permission.notification.request();
      if (result.isGranted || result.isProvisional) {
        await NotificationService().registerCurrentToken();
        if (mounted) setState(() => _osPermissionGranted = true);
      } else {
        await NotificationSettingsLauncher.openAppNotificationSettings();
      }
    } catch (_) {
      await NotificationSettingsLauncher.openAppNotificationSettings();
    }
  }

  void _push(Widget screen) {
    Navigator.of(context).push(SwipeBackPageRoute(builder: (_) => screen));
  }

  Future<void> _handleSendTestNotification() async {
    final l10n = context.l10n;
    HapticUtils.tap();
    setState(() => _isSendingTest = true);

    final res = await NotificationService().sendTestNotification();

    if (!mounted) return;
    setState(() => _isSendingTest = false);

    final success = res['success'] == true;
    final rawMessage = res['message']?.toString();
    final message = (rawMessage != null && rawMessage.isNotEmpty)
        ? rawMessage
        : (success
            ? l10n.translate('notif_test_sent')
            : l10n.translate('notif_test_failed'));

    if (success) {
      GlassToastService().show(
        context,
        message,
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color:
              PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
        ),
      );
    } else {
      GlassToastService().showError(context, message);
    }
  }

  String _pushServiceLabel(AppLocalizations l10n) {
    switch (NotificationService().pushServiceType) {
      case PushServiceType.hms:
        return l10n.translate('notif_push_service_hms');
      case PushServiceType.gms:
        return l10n.translate('notif_push_service_gms');
      case PushServiceType.none:
        return l10n.translate('notif_push_service_local');
    }
  }

  String _pushServiceSubtitle(AppLocalizations l10n) {
    final detector = PushServiceDetector();
    final hasToken = NotificationService().pushToken != null &&
        NotificationService().pushToken!.isNotEmpty;
    final tokenStatus = hasToken
        ? l10n.translate('notif_push_token_active')
        : l10n.translate('notif_push_token_pending');

    if (detector.isHuaweiDevice) {
      return '$tokenStatus • ${detector.hmsStatusDescription}';
    }
    final detail = NotificationService().pushServiceType == PushServiceType.gms
        ? 'Google Play Services'
        : l10n.translate('notif_push_no_cloud');
    return '$tokenStatus • $detail';
  }

  String _categorySubtitle(
    AppLocalizations l10n,
    bool enabled,
    int exceptionsCount,
  ) {
    final status = enabled
        ? l10n.translate('privacy_on')
        : l10n.translate('privacy_off');
    if (exceptionsCount <= 0) return status;
    final exPart = l10n
        .translate('notif_category_exceptions_count')
        .replaceAll('{count}', '$exceptionsCount');
    return '$status • $exPart';
  }

  String _badgeValue(AppLocalizations l10n, GlobalNotificationSettings s) {
    if (!s.badgeEnabled) return l10n.translate('privacy_off');
    return s.badgeMode == BadgeMode.messages
        ? l10n.translate('notif_badge_mode_messages_short')
        : l10n.translate('notif_badge_mode_chats_short');
  }

  String _repeatLabel(AppLocalizations l10n, int minutes) {
    if (minutes <= 0) return l10n.translate('privacy_off');
    if (minutes < 60) {
      return l10n
          .translate('notif_repeat_minutes')
          .replaceAll('{minutes}', '$minutes');
    }
    final hours = minutes ~/ 60;
    return l10n
        .translate('notif_repeat_hours')
        .replaceAll('{hours}', '$hours');
  }

  String _formatMinutesOfDay(int minutes) {
    final normalized = ((minutes % 1440) + 1440) % 1440;
    final h = (normalized ~/ 60).toString().padLeft(2, '0');
    final m = (normalized % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _pickDndTime({
    required int currentMinutes,
    required ValueChanged<int> onPicked,
  }) async {
    HapticUtils.tap();
    final normalized = ((currentMinutes % 1440) + 1440) % 1440;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: normalized ~/ 60, minute: normalized % 60),
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (picked != null && mounted) {
      onPicked(picked.hour * 60 + picked.minute);
    }
  }

  void _showRepeatPicker(
    AppLocalizations l10n,
    int current,
    ValueChanged<int> onChanged,
  ) {
    HapticUtils.tap();
    const options = [0, 5, 10, 30, 60, 120];
    showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('notif_repeat_title'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (ctx) => TheavInsetGroup(
        margin: EdgeInsets.zero,
        dividerIndent: 16,
        children: [
          for (final m in options)
            TheavListRow(
              title: _repeatLabel(l10n, m),
              trailing: TheavCheckCircle(selected: m == current, size: 22),
              onTap: () {
                HapticUtils.selection();
                onChanged(m);
                Navigator.of(ctx).pop();
              },
            ),
        ],
      ),
    );
  }

  Future<void> _showResetDialog(NotificationSettingsProvider provider) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('notif_reset_all_title'),
      message: l10n.translate('notif_reset_all_confirm'),
      actions: [
        TheavDialogAction<bool>(
          label: l10n.translate('common_cancel'),
          result: false,
        ),
        TheavDialogAction<bool>(
          label: l10n.translate('notifications_reset_button'),
          result: true,
          isDestructive: true,
        ),
      ],
    );
    if (confirmed != true || !mounted) return;
    await provider.resetAllSettings();
    if (!mounted) return;
    GlassToastService().show(
      context,
      l10n.translate('notif_reset_all_done'),
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final motionDuration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 240);

    return SettingsFloatingScaffold(
      title: l10n.translate('notifications_title'),
      body: Consumer<NotificationSettingsProvider>(
        builder: (context, provider, _) {
          final showSkeleton = !provider.hasLoadedSettings &&
              (provider.isLoadingSettings || _initialLoadPending);
          final s = provider.globalSettings;
          final exceptions = provider.exceptions;
          final isDndNow = s.isWithinDND();
          final dndEndFormatted = _formatMinutesOfDay(s.dndEndMinute);

          final privateExCount =
              exceptions.where((e) => e.chatType == 'private').length;
          final groupExCount = exceptions
              .where((e) => e.chatType == 'group' || e.chatType == 'supergroup')
              .length;
          final channelExCount =
              exceptions.where((e) => e.chatType == 'channel').length;

          final pushService = NotificationService().pushServiceType;
          final pushTokenReady = NotificationService().pushToken != null &&
              NotificationService().pushToken!.isNotEmpty;
          final showHmsFix = PushServiceDetector().hmsStatusCode != null &&
              PushServiceDetector().hmsStatusCode != 0 &&
              PushServiceDetector().isHuaweiDevice;

          final isGlass = TheavSurfaceStyle.of(context).isGlass;
          Widget switchOrSkeleton(Widget sw) => TheavInlineValueSkeleton(
                loading: showSkeleton,
                width: 46,
                height: 24,
                transitionDuration: isGlass ? Duration.zero : null,
                child: sw,
              );

          return SkeletonScope(
            active: showSkeleton,
            child: ListView(
              physics: TheavScrollBehavior.settingsPhysicsOf(context),
              padding: EdgeInsets.only(top: topClearance, bottom: 36),
              children: [
                TheavSkeleton(
                  loading: showSkeleton,
                  showDelay: Duration.zero,
                  transitionDuration: isGlass ? Duration.zero : null,
                  skeleton: const TheavHeaderBannerSkeleton(showBottomBar: false),
                child: NotificationStatusHeader(
                  notificationsEnabled: s.notificationsEnabled,
                  osPermissionGranted: _osPermissionGranted,
                  isDndActive: isDndNow,
                  dndUntilLabel: dndEndFormatted,
                  pushServiceType: pushService,
                  pushTokenReady: pushTokenReady,
                  onToggleEnabled: (value) {
                    HapticUtils.selection();
                    provider.updateGlobalSettings(notificationsEnabled: value);
                  },
                  onRequestOsPermission:
                      !_osPermissionGranted ? _requestOsPermission : null,
                ),
              ),

              if (!showSkeleton && !s.notificationsEnabled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(28, 28, 28, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      iconoir.BellOff(
                        width: 48,
                        height: 48,
                        color: palette.subtext.withValues(alpha: 0.65),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        l10n.translate('notifications_disabled_hint'),
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: palette.subtext,
                          fontSize: 14,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 18),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 250),
                        child: PrivacyActionButton(
                          label: l10n.translate('notif_perm_enable'),
                          tonal: true,
                          tone: PrivacyTone.primary,
                          onPressed: () {
                            HapticUtils.selection();
                            provider.updateGlobalSettings(
                              notificationsEnabled: true,
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),

              if (showSkeleton || s.notificationsEnabled) ...[
                // 1. Chats
                TheavInsetGroup(
                  header: l10n.translate('notif_section_chats'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.User()),
                      title: l10n.translate('notifications_private_chats'),
                      subtitle: showSkeleton
                          ? null
                          : _categorySubtitle(
                              l10n,
                              s.privateChatNotifications,
                              privateExCount,
                            ),
                      subtitleWidget: showSkeleton
                          ? const TheavInlineValueSkeleton(
                              loading: true,
                              width: 96,
                              height: 12,
                              child: SizedBox.shrink(),
                            )
                          : null,
                      trailing: switchOrSkeleton(
                        TheavSwitch(
                          value: s.privateChatNotifications,
                          onChanged: (val) {
                            provider.updateGlobalSettings(
                              privateChatNotifications: val,
                            );
                          },
                        ),
                      ),
                      showChevron: true,
                      onTap: () => _push(
                        const ChatTypeNotificationsScreen(
                          category: ChatCategory.privateChats,
                        ),
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Group()),
                      title: l10n.translate('notifications_group_chats'),
                      subtitle: showSkeleton
                          ? null
                          : _categorySubtitle(
                              l10n,
                              s.groupChatNotifications,
                              groupExCount,
                            ),
                      subtitleWidget: showSkeleton
                          ? const TheavInlineValueSkeleton(
                              loading: true,
                              width: 88,
                              height: 12,
                              child: SizedBox.shrink(),
                            )
                          : null,
                      trailing: switchOrSkeleton(
                        TheavSwitch(
                          value: s.groupChatNotifications,
                          onChanged: (val) {
                            provider.updateGlobalSettings(
                              groupChatNotifications: val,
                            );
                          },
                        ),
                      ),
                      showChevron: true,
                      onTap: () => _push(
                        const ChatTypeNotificationsScreen(
                          category: ChatCategory.groupChats,
                        ),
                      ),
                    ),
                    TheavListRow(
                      leading:
                          const PrivacyIconBadge(icon: iconoir.Megaphone()),
                      title: l10n.translate('notifications_channels'),
                      subtitle: showSkeleton
                          ? null
                          : _categorySubtitle(
                              l10n,
                              s.channelNotifications,
                              channelExCount,
                            ),
                      subtitleWidget: showSkeleton
                          ? const TheavInlineValueSkeleton(
                              loading: true,
                              width: 92,
                              height: 12,
                              child: SizedBox.shrink(),
                            )
                          : null,
                      trailing: switchOrSkeleton(
                        TheavSwitch(
                          value: s.channelNotifications,
                          onChanged: (val) {
                            provider.updateGlobalSettings(
                              channelNotifications: val,
                            );
                          },
                        ),
                      ),
                      showChevron: true,
                      onTap: () => _push(
                        const ChatTypeNotificationsScreen(
                          category: ChatCategory.channels,
                        ),
                      ),
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Heart()),
                      title: l10n.translate('notifications_reactions'),
                      subtitle: l10n.translate('notifications_reactions_desc'),
                      trailing: switchOrSkeleton(
                        TheavSwitch(
                          value: s.reactionsNotifications,
                          onChanged: (val) {
                            provider.updateGlobalSettings(
                              reactionsNotifications: val,
                            );
                          },
                        ),
                      ),
                    ),
                  ],
                ),

                // 2. Calls
                TheavInsetGroup(
                  header: l10n.translate('notifications_calls'),
                  children: [
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Phone()),
                      title:
                          l10n.translate('notifications_call_notifications'),
                      trailing: switchOrSkeleton(
                        TheavSwitch(
                          value: s.callNotifications,
                          onChanged: (val) {
                            provider.updateGlobalSettings(
                              callNotifications: val,
                            );
                          },
                        ),
                      ),
                    ),
                    if (!showSkeleton && s.callNotifications) ...[
                        TheavListRow(
                          leading: const PrivacyIconBadge(
                            icon: iconoir.MusicDoubleNote(),
                          ),
                          title: l10n.translate('notif_call_ringtone'),
                          valueText: soundOptionLabel(
                            s.callRingtone,
                            isRingtone: true,
                            l10n: l10n,
                          ),
                          showChevron: true,
                          onTap: () {
                            SoundPickerSheet.show(
                              context,
                              title: l10n.translate('notif_call_ringtone'),
                              isRingtone: true,
                              currentSoundId: s.callRingtone,
                              onSelected: (tone) {
                                provider.updateGlobalSettings(
                                  callRingtone: tone,
                                  callSound: tone != kSilentSoundId,
                                );
                              },
                            );
                          },
                        ),
                        TheavListRow(
                          leading: const PrivacyIconBadge(
                            icon: iconoir.SmartphoneDevice(),
                          ),
                          title: l10n.translate('notifications_vibration'),
                          trailing: TheavSwitch(
                            value: s.callVibration,
                            onChanged: (val) {
                              provider.updateGlobalSettings(callVibration: val);
                            },
                          ),
                        ),
                        if (NotificationSettingsLauncher
                                .supportsFullScreenIntent &&
                            !_canUseFullScreenIntent)
                          TheavListRow(
                            leading: const PrivacyIconBadge(
                              icon: iconoir.Expand(),
                            ),
                            title: l10n.translate('notif_fullscreen_calls'),
                            subtitle:
                                l10n.translate('notif_fullscreen_calls_desc'),
                            trailing: iconoir.OpenNewWindow(
                              width: 17,
                              height: 17,
                              color: palette.subtext,
                            ),
                            onTap: () {
                              NotificationSettingsLauncher
                                  .requestFullScreenIntentPermission();
                            },
                          ),
                      ],
                    ],
                  ),

                  // 3. Quiet Hours (DND)
                  TheavInsetGroup(
                    header: l10n.translate('notifications_dnd_section'),
                    footer: l10n.translate('notifications_dnd_desc'),
                    children: [
                      TheavListRow(
                        leading:
                            const PrivacyIconBadge(icon: iconoir.HalfMoon()),
                        title: l10n.translate('notifications_dnd_title'),
                        subtitleWidget: isDndNow
                            ? Text(
                                l10n
                                    .translate('notif_status_dnd_until')
                                    .replaceAll('{time}', dndEndFormatted),
                                style: TextStyle(
                                  color: palette.primary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              )
                            : null,
                        trailing: switchOrSkeleton(
                          TheavSwitch(
                            value: s.dndEnabled,
                            onChanged: (val) {
                              provider.updateGlobalSettings(
                                dndEnabled: val,
                                dndTimezoneOffsetMinutes:
                                    DateTime.now().timeZoneOffset.inMinutes,
                              );
                            },
                          ),
                        ),
                      ),
                      if (!showSkeleton && s.dndEnabled) ...[
                        TheavListRow(
                          leading:
                              const PrivacyIconBadge(icon: iconoir.Clock()),
                          title: l10n.translate('notifications_dnd_start'),
                          trailing: Text(
                            _formatMinutesOfDay(s.dndStartMinute),
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: palette.primary,
                            ),
                          ),
                          onTap: () => _pickDndTime(
                            currentMinutes: s.dndStartMinute,
                            onPicked: (mins) => provider.updateGlobalSettings(
                              dndStartMinute: mins,
                              dndTimezoneOffsetMinutes:
                                  DateTime.now().timeZoneOffset.inMinutes,
                            ),
                          ),
                        ),
                        TheavListRow(
                          leading:
                              const PrivacyIconBadge(icon: iconoir.SunLight()),
                          title: l10n.translate('notifications_dnd_end'),
                          trailing: Text(
                            dndEndFormatted,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: palette.primary,
                            ),
                          ),
                          onTap: () => _pickDndTime(
                            currentMinutes: s.dndEndMinute,
                            onPicked: (mins) => provider.updateGlobalSettings(
                              dndEndMinute: mins,
                              dndTimezoneOffsetMinutes:
                                  DateTime.now().timeZoneOffset.inMinutes,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  // 4. In-App & Display
                  TheavInsetGroup(
                    header: l10n.translate('notif_section_in_app'),
                    children: [
                      TheavListRow(
                        leading: const PrivacyIconBadge(
                          icon: iconoir.AppNotification(),
                        ),
                        title: l10n.translate('notifications_badge'),
                        valueText: showSkeleton ? null : _badgeValue(l10n, s),
                        trailing: showSkeleton
                            ? const TheavInlineValueSkeleton(
                                loading: true,
                                width: 62,
                                child: SizedBox.shrink(),
                              )
                            : null,
                        showChevron: true,
                        onTap: () => _push(const BadgeSettingsScreen()),
                      ),
                      TheavListRow(
                        leading: const PrivacyIconBadge(
                          icon: iconoir.SmartphoneDevice(),
                        ),
                        title: l10n.translate('notif_foreground_title'),
                        subtitle: l10n.translate('notif_foreground_desc'),
                        trailing: switchOrSkeleton(
                          TheavSwitch(
                            value: s.foregroundNotifications,
                            onChanged: (val) {
                              provider.updateGlobalSettings(
                                foregroundNotifications: val,
                              );
                            },
                          ),
                        ),
                      ),
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.Eye()),
                        title: l10n.translate('notifications_preview'),
                        subtitle: l10n.translate(
                          'notifications_content_preview_desc',
                        ),
                        trailing: switchOrSkeleton(
                          TheavSwitch(
                            value: s.contentPreview,
                            onChanged: (val) {
                              provider.updateGlobalSettings(contentPreview: val);
                            },
                          ),
                        ),
                      ),
                      TheavListRow(
                        leading:
                            const PrivacyIconBadge(icon: iconoir.UserSquare()),
                        title: l10n.translate('notifications_other_accounts'),
                        subtitle: l10n.translate(
                          'notifications_other_accounts_desc',
                        ),
                        trailing: switchOrSkeleton(
                          TheavSwitch(
                            value: s.accountNotifications,
                            onChanged: (val) {
                              provider.updateGlobalSettings(
                                accountNotifications: val,
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),

                  // 5. Smart Filters
                  TheavInsetGroup(
                    header: l10n.translate('notif_section_filters'),
                    children: [
                      TheavListRow(
                        leading:
                            const PrivacyIconBadge(icon: iconoir.Bookmark()),
                        title: l10n.translate('notif_keywords_title'),
                        subtitle: l10n.translate('notif_keywords_desc'),
                        trailing: switchOrSkeleton(
                          TheavSwitch(
                            value: s.keywordsNotifications,
                            onChanged: (val) {
                              provider.updateGlobalSettings(
                                keywordsNotifications: val,
                              );
                            },
                          ),
                        ),
                      ),
                      AnimatedSize(
                        duration: motionDuration,
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topCenter,
                        child: (!showSkeleton && s.keywordsNotifications)
                            ? NotificationKeywordsCard(
                                keywords: s.globalKeywords,
                                hintText: l10n.translate(
                                  'notif_keywords_add_hint',
                                ),
                                onAdd: (kw) => provider.updateGlobalSettings(
                                  globalKeywords: [...s.globalKeywords, kw],
                                ),
                                onRemove: (kw) => provider.updateGlobalSettings(
                                  globalKeywords: s.globalKeywords
                                      .where((e) => e != kw)
                                      .toList(),
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                      TheavListRow(
                        leading: const PrivacyIconBadge(
                          icon: iconoir.RefreshDouble(),
                        ),
                        title: l10n.translate('notif_repeat_title'),
                        valueText: showSkeleton
                            ? null
                            : _repeatLabel(l10n, s.repeatNotifications),
                        trailing: showSkeleton
                            ? const TheavInlineValueSkeleton(
                                loading: true,
                                width: 54,
                                child: SizedBox.shrink(),
                              )
                            : null,
                        showChevron: true,
                        onTap: () => _showRepeatPicker(
                          l10n,
                          s.repeatNotifications,
                          (m) => provider.updateGlobalSettings(
                            repeatNotifications: m,
                          ),
                        ),
                      ),
                      TheavListRow(
                        leading:
                            const PrivacyIconBadge(icon: iconoir.Archive()),
                        title: l10n.translate(
                          'notifications_keep_archived_unmuted',
                        ),
                        subtitle: l10n.translate('archive_keep_unmuted_desc'),
                        trailing: switchOrSkeleton(
                          TheavSwitch(
                            value: s.keepArchivedUnmuted,
                            onChanged: (val) {
                              provider.updateGlobalSettings(
                                keepArchivedUnmuted: val,
                              );
                            },
                          ),
                        ),
                      ),
                      TheavListRow(
                        leading:
                            const PrivacyIconBadge(icon: iconoir.FilterList()),
                        title: l10n.translate('notif_exceptions_short'),
                        valueText: showSkeleton
                            ? null
                            : (exceptions.isEmpty
                                ? l10n.translate('privacy_none')
                                : '${exceptions.length}'),
                        trailing: showSkeleton
                            ? const TheavInlineValueSkeleton(
                                loading: true,
                                width: 36,
                                child: SizedBox.shrink(),
                              )
                            : null,
                        showChevron: true,
                        onTap: () => _push(const NotificationExceptionsScreen()),
                      ),
                    ],
                  ),

                  // 6. Delivery & Diagnostics
                  TheavInsetGroup(
                    header: l10n.translate('notif_section_delivery'),
                    children: [
                      TheavListRow(
                        leading: PrivacyIconBadge(
                          icon: pushService != PushServiceType.none
                              ? const iconoir.CloudCheck()
                              : const iconoir.CloudXmark(),
                        ),
                        title: _pushServiceLabel(l10n),
                        subtitle: _pushServiceSubtitle(l10n),
                        trailing: showHmsFix
                            ? TextButton(
                                onPressed: () =>
                                    PushServiceDetector().resolveHmsError(),
                                child: Text(l10n.translate('notif_hms_fix')),
                              )
                            : null,
                      ),
                      TheavListRow(
                        leading: const PrivacyIconBadge(
                          icon: iconoir.SendDiagonal(),
                        ),
                        title: l10n.translate('notif_send_test'),
                        subtitle: l10n.translate('notif_send_test_desc'),
                        trailing: _isSendingTest
                            ? SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: palette.primary,
                                ),
                              )
                            : null,
                        showChevron: !_isSendingTest,
                        onTap:
                            _isSendingTest ? null : _handleSendTestNotification,
                      ),
                      if (!kIsWeb &&
                          defaultTargetPlatform == TargetPlatform.android)
                        TheavListRow(
                          leading:
                              const PrivacyIconBadge(icon: iconoir.Wifi()),
                          title: l10n.translate('notif_bg_connection_title'),
                          subtitle: l10n.translate('notif_bg_connection_desc'),
                          trailing: TheavSwitch(
                            value: provider.backgroundConnection,
                            onChanged: (val) {
                              provider.updateBackgroundConnection(val);
                            },
                          ),
                        ),
                      if (NotificationSettingsLauncher
                          .supportsSystemNotificationSettings)
                        TheavListRow(
                          leading:
                              const PrivacyIconBadge(icon: iconoir.Settings()),
                          title: l10n.translate('notif_system_settings'),
                          trailing: iconoir.OpenNewWindow(
                            width: 17,
                            height: 17,
                            color: palette.subtext,
                          ),
                          onTap: () => NotificationSettingsLauncher
                              .openAppNotificationSettings(),
                        ),
                      if (HuaweiAutoStartPrompt.isRelevant)
                        TheavListRow(
                          leading:
                              const PrivacyIconBadge(icon: iconoir.Flash()),
                          title: l10n.translate('notif_huawei_autostart'),
                          subtitle:
                              l10n.translate('notif_huawei_autostart_desc'),
                          trailing: iconoir.OpenNewWindow(
                            width: 17,
                            height: 17,
                            color: palette.subtext,
                          ),
                          onTap: () => HuaweiAutoStartPrompt.openSettings(),
                        ),
                    ],
                  ),

                  // 7. Reset
                  TheavInsetGroup(
                    children: [
                      TheavListRow(
                        leading: const PrivacyIconBadge(
                          icon: iconoir.Undo(),
                          isDestructive: true,
                        ),
                        title: l10n.translate('notif_reset_all_title'),
                        subtitle: l10n.translate('notif_reset_all_desc'),
                        isDestructive: true,
                        onTap: () => _showResetDialog(provider),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
