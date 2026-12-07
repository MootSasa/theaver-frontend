import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';

import '../../l10n/app_localizations.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/notifications/chat_exception_picker_sheet.dart';
import '../../widgets/notifications/notification_exception_tile.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'chat_notification_settings_screen.dart';
import 'widgets/sound_picker_sheet.dart';

enum ChatCategory {
  privateChats,
  groupChats,
  channels,
}

class ChatTypeNotificationsScreen extends StatefulWidget {
  final ChatCategory category;

  const ChatTypeNotificationsScreen({
    super.key,
    required this.category,
  });

  @override
  State<ChatTypeNotificationsScreen> createState() =>
      _ChatTypeNotificationsScreenState();
}

class _ChatTypeNotificationsScreenState
    extends State<ChatTypeNotificationsScreen> {
  Map<String, DbChat> _dbChatsById = const {};

  @override
  void initState() {
    super.initState();
    ContactsService.revisionNotifier.addListener(_onContactsRevisionChanged);
    _loadDbChats();
  }

  void _onContactsRevisionChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadDbChats() async {
    try {
      final chats = await AppDatabase().getChats();
      if (!mounted) return;
      setState(() {
        _dbChatsById = {for (final c in chats) c.chatId: c};
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    ContactsService.revisionNotifier.removeListener(_onContactsRevisionChanged);
    super.dispose();
  }

  String _getTitle(AppLocalizations l10n) {
    switch (widget.category) {
      case ChatCategory.privateChats:
        return l10n.translate('notifications_private_chats');
      case ChatCategory.groupChats:
        return l10n.translate('notifications_group_chats');
      case ChatCategory.channels:
        return l10n.translate('notifications_channels');
    }
  }

  Widget _categoryIcon() {
    switch (widget.category) {
      case ChatCategory.privateChats:
        return const iconoir.User();
      case ChatCategory.groupChats:
        return const iconoir.Group();
      case ChatCategory.channels:
        return const iconoir.Megaphone();
    }
  }

  Set<String> _allowedChatTypes() {
    switch (widget.category) {
      case ChatCategory.privateChats:
        return const {'private'};
      case ChatCategory.groupChats:
        return const {'group', 'supergroup'};
      case ChatCategory.channels:
        return const {'channel'};
    }
  }

  String _vibrationLabel(VibrationPattern pattern, AppLocalizations l10n) {
    switch (pattern) {
      case VibrationPattern.default_:
        return l10n.translate('vibration_default');
      case VibrationPattern.none:
        return l10n.translate('vibration_none');
      case VibrationPattern.short:
        return l10n.translate('vibration_short');
      case VibrationPattern.long:
        return l10n.translate('vibration_long');
      case VibrationPattern.doubleShort:
        return l10n.translate('vibration_double_short');
      case VibrationPattern.tripleShort:
        return l10n.translate('vibration_triple_short');
    }
  }

  void _triggerVibrationFeedback(VibrationPattern pattern) {
    switch (pattern) {
      case VibrationPattern.none:
        return;
      case VibrationPattern.short:
      case VibrationPattern.default_:
        HapticUtils.selection();
        break;
      case VibrationPattern.long:
        HapticFeedback.heavyImpact();
        break;
      case VibrationPattern.doubleShort:
      case VibrationPattern.tripleShort:
        HapticFeedback.mediumImpact();
        break;
    }
  }

  void _showVibrationPicker(
    VibrationPattern current,
    ValueChanged<VibrationPattern> onChanged,
  ) {
    final l10n = context.l10n;
    HapticUtils.tap();
    showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('notifications_vibration'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (ctx) => TheavInsetGroup(
        margin: EdgeInsets.zero,
        dividerIndent: 16,
        children: [
          for (final pattern in VibrationPattern.values)
            TheavListRow(
              title: _vibrationLabel(pattern, l10n),
              trailing: TheavCheckCircle(selected: pattern == current, size: 22),
              onTap: () {
                _triggerVibrationFeedback(pattern);
                onChanged(pattern);
                Navigator.of(ctx).pop();
              },
            ),
        ],
      ),
    );
  }

  Future<void> _addException(NotificationSettingsProvider provider) async {
    final l10n = context.l10n;
    final picked = await showChatExceptionPickerSheet(
      context,
      title: l10n.translate('notif_add_exception'),
      allowedChatTypes: _allowedChatTypes(),
      excludeChatIds:
          provider.exceptions.map((e) => e.settings.chatId).toSet(),
    );
    if (picked == null || !mounted) return;
    await Navigator.of(context).push(
      SwipeBackPageRoute(
        builder: (_) => ChatNotificationSettingsScreen(
          chatId: picked.chatId,
          chatName: picked.title,
          isGroup: picked.isGroup,
          isChannel: picked.isChannel,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;

    return SettingsFloatingScaffold(
      title: _getTitle(l10n),
      body: Consumer<NotificationSettingsProvider>(
        builder: (context, provider, _) {
          final s = provider.globalSettings;

          final bool isEnabled;
          final bool isPreview;
          final bool isSound;
          final String? soundUri;
          final VibrationPattern vibration;

          switch (widget.category) {
            case ChatCategory.privateChats:
              isEnabled = s.privateChatNotifications;
              isPreview = s.privateChatPreview;
              isSound = s.privateChatSound;
              soundUri = s.privateChatSoundUri;
              vibration = s.privateChatVibration;
              break;
            case ChatCategory.groupChats:
              isEnabled = s.groupChatNotifications;
              isPreview = s.groupChatPreview;
              isSound = s.groupChatSound;
              soundUri = s.groupChatSoundUri;
              vibration = s.groupChatVibration;
              break;
            case ChatCategory.channels:
              isEnabled = s.channelNotifications;
              isPreview = s.channelPreview;
              isSound = s.channelSound;
              soundUri = s.channelSoundUri;
              vibration = s.channelVibration;
              break;
          }

          final allowedTypes = _allowedChatTypes();
          final categoryExceptions = provider.exceptions
              .where((ex) => allowedTypes.contains(ex.chatType))
              .toList();
          final loadingExceptions =
              provider.isLoadingExceptions && !provider.hasLoadedExceptions;
          final globalPreviewOffHint = isEnabled && !s.contentPreview
              ? l10n.translate('notif_global_preview_off_hint')
              : null;

          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(top: topClearance, bottom: 32),
            children: [
              TheavInsetGroup(
                header: l10n.translate('notifications_main_section'),
                footer: globalPreviewOffHint,
                children: [
                  TheavListRow(
                    leading: PrivacyIconBadge(icon: _categoryIcon()),
                    title: l10n.translate('notif_category_alerts_title'),
                    subtitle: l10n.translate('notif_category_alerts_desc'),
                    trailing: TheavSwitch(
                      value: isEnabled,
                      onChanged: (val) {
                        if (widget.category == ChatCategory.privateChats) {
                          provider.updateGlobalSettings(
                            privateChatNotifications: val,
                          );
                        } else if (widget.category == ChatCategory.groupChats) {
                          provider.updateGlobalSettings(
                            groupChatNotifications: val,
                          );
                        } else {
                          provider.updateGlobalSettings(
                            channelNotifications: val,
                          );
                        }
                      },
                    ),
                  ),
                  if (isEnabled) ...[
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.Eye()),
                      title: l10n.translate('notifications_preview'),
                      subtitle: l10n.translate('notifications_preview_desc'),
                      trailing: TheavSwitch(
                        value: isPreview && s.contentPreview,
                        onChanged: (val) {
                          if (val && !s.contentPreview) {
                            provider.updateGlobalSettings(
                              contentPreview: true,
                              privateChatPreview:
                                  widget.category == ChatCategory.privateChats
                                      ? true
                                      : null,
                              groupChatPreview:
                                  widget.category == ChatCategory.groupChats
                                      ? true
                                      : null,
                              channelPreview:
                                  widget.category == ChatCategory.channels
                                      ? true
                                      : null,
                            );
                            return;
                          }
                          if (widget.category == ChatCategory.privateChats) {
                            provider.updateGlobalSettings(
                              privateChatPreview: val,
                            );
                          } else if (widget.category ==
                              ChatCategory.groupChats) {
                            provider.updateGlobalSettings(
                              groupChatPreview: val,
                            );
                          } else {
                            provider.updateGlobalSettings(channelPreview: val);
                          }
                        },
                      ),
                    ),
                    TheavListRow(
                      leading: PrivacyIconBadge(
                        icon: isSound
                            ? const iconoir.SoundHigh()
                            : const iconoir.SoundOff(),
                      ),
                      title: l10n.translate('notifications_sound'),
                      subtitle: soundOptionLabel(
                        isSound ? soundUri : kSilentSoundId,
                        l10n: l10n,
                      ),
                      trailing: TheavSwitch(
                        value: isSound,
                        onChanged: (val) {
                          if (widget.category == ChatCategory.privateChats) {
                            provider.updateGlobalSettings(
                              privateChatSound: val,
                            );
                          } else if (widget.category ==
                              ChatCategory.groupChats) {
                            provider.updateGlobalSettings(groupChatSound: val);
                          } else {
                            provider.updateGlobalSettings(channelSound: val);
                          }
                        },
                      ),
                      showChevron: true,
                      onTap: () {
                        SoundPickerSheet.show(
                          context,
                          currentSoundId: isSound
                              ? normalizeSoundId(soundUri)
                              : kSilentSoundId,
                          onSelected: (newSound) {
                            final enabled = newSound != kSilentSoundId;
                            final savedUri =
                                enabled ? newSound : (soundUri ?? '');
                            if (widget.category == ChatCategory.privateChats) {
                              provider.updateGlobalSettings(
                                privateChatSoundUri: savedUri,
                                privateChatSound: enabled,
                              );
                            } else if (widget.category ==
                                ChatCategory.groupChats) {
                              provider.updateGlobalSettings(
                                groupChatSoundUri: savedUri,
                                groupChatSound: enabled,
                              );
                            } else {
                              provider.updateGlobalSettings(
                                channelSoundUri: savedUri,
                                channelSound: enabled,
                              );
                            }
                          },
                        );
                      },
                    ),
                    TheavListRow(
                      leading: const PrivacyIconBadge(
                        icon: iconoir.SmartphoneDevice(),
                      ),
                      title: l10n.translate('notifications_vibration'),
                      valueText: _vibrationLabel(vibration, l10n),
                      showChevron: true,
                      onTap: () => _showVibrationPicker(vibration, (pat) {
                        if (widget.category == ChatCategory.privateChats) {
                          provider.updateGlobalSettings(
                            privateChatVibration: pat,
                          );
                        } else if (widget.category == ChatCategory.groupChats) {
                          provider.updateGlobalSettings(
                            groupChatVibration: pat,
                          );
                        } else {
                          provider.updateGlobalSettings(channelVibration: pat);
                        }
                      }),
                    ),
                  ],
                  if (widget.category == ChatCategory.groupChats)
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.AtSign()),
                      title: l10n.translate('notifications_mentions'),
                      subtitle: l10n.translate('notifications_mentions_desc'),
                      trailing: TheavSwitch(
                        value: s.mentionsNotifications,
                        onChanged: (val) {
                          provider.updateGlobalSettings(
                            mentionsNotifications: val,
                          );
                        },
                      ),
                    ),
                ],
              ),

              TheavInsetGroup(
                header: categoryExceptions.isEmpty
                    ? l10n.translate('notif_exceptions_short')
                    : '${l10n.translate('notif_exceptions_short')} (${categoryExceptions.length})',
                footer: categoryExceptions.isEmpty && !loadingExceptions
                    ? l10n.translate('notif_exceptions_empty_hint')
                    : null,
                dividerIndent: 68,
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.PlusCircle()),
                    title: l10n.translate('notif_add_exception'),
                    showChevron: true,
                    onTap: () => _addException(provider),
                  ),
                  if (loadingExceptions)
                    const TheavSkeleton(
                      loading: true,
                      skeleton: Padding(
                        padding: EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        child: TheavUserListSkeleton(
                          itemCount: 3,
                          inInsetGroup: false,
                          avatarSize: 36,
                        ),
                      ),
                      child: SizedBox.shrink(),
                    )
                  else
                    for (final ex in categoryExceptions)
                      NotificationExceptionTile(
                        exception: ex,
                        dbChat: _dbChatsById[ex.settings.chatId],
                        onRemove: () =>
                            provider.removeChatSettings(ex.settings.chatId),
                        onTap: () {
                          final peer = ResolvedExceptionPeer.resolve(
                            ex,
                            dbChat: _dbChatsById[ex.settings.chatId],
                          );
                          Navigator.of(context).push(
                            SwipeBackPageRoute(
                              builder: (_) => ChatNotificationSettingsScreen(
                                chatId: ex.settings.chatId,
                                chatName: peer.title,
                                isGroup: ex.chatType != 'private',
                                isChannel: ex.chatType == 'channel',
                              ),
                            ),
                          );
                        },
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
