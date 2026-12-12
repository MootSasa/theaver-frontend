import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/app_localizations.dart';
import '../../services/community_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/notification_service.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../utils/haptic_utils.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/notifications/notification_keywords_card.dart';
import '../../widgets/privacy/privacy_visual_tokens.dart';
import '../../widgets/settings/settings_floating_header.dart';
import 'widgets/sound_picker_sheet.dart';

/// Per-chat notification settings screen accessible from chat profiles and
/// exception lists. On Android, custom sound & vibration apply via a dedicated
/// notification channel `chat_<id>_v<n>` stored locally on the device.
class ChatNotificationSettingsScreen extends StatefulWidget {
  final String chatId;
  final String chatName;
  final bool isGroup;
  final bool isChannel;
  final bool isSystem;

  const ChatNotificationSettingsScreen({
    super.key,
    required this.chatId,
    required this.chatName,
    this.isGroup = false,
    this.isChannel = false,
    this.isSystem = false,
  });

  @override
  State<ChatNotificationSettingsScreen> createState() =>
      _ChatNotificationSettingsScreenState();
}

class _ChatNotificationSettingsScreenState
    extends State<ChatNotificationSettingsScreen> {
  static const String _soundTitlePrefsPrefix = 'notif_chat_sound_title_';

  final FocusNode _keywordFocusNode = FocusNode();
  String? _androidSoundTitle;
  bool _hasCustomChannel = false;
  bool _keywordsExpanded = false;

  bool get _supportsChannels => NotificationService().supportsChatChannels;
  String get _soundTitleKey => '$_soundTitlePrefsPrefix${widget.chatId}';

  @override
  void initState() {
    super.initState();
    final existing = context
        .read<NotificationSettingsProvider>()
        .getChatSettings(widget.chatId);
    _keywordsExpanded = existing?.keywords.isNotEmpty ?? false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      context.read<NotificationSettingsProvider>().init();
    });
    _loadChannelState();
  }

  @override
  void dispose() {
    _keywordFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final palette = context.theav;
    final topClearance = SettingsFloatingHeader.topClearanceOf(context) + 4;
    final motionDuration =
        PrivacyPastelPalette.motionDuration(context, milliseconds: 240);

    return SettingsFloatingScaffold(
      title: widget.chatName,
      body: Consumer<NotificationSettingsProvider>(
        builder: (context, provider, _) {
          final chatType = widget.isSystem
              ? 'system'
              : (widget.isChannel
                  ? 'channel'
                  : (widget.isGroup ? 'group' : 'private'));
          final chatSettings = provider.getChatSettings(widget.chatId);
          final effective = provider.getEffectiveSettings(
            widget.chatId,
            chatType: chatType,
          );
          final muteState = chatSettings?.muteState ?? MuteState.default_;
          final muteUntil = chatSettings?.muteUntil;
          final previewEnabled =
              chatSettings?.previewEnabled ?? effective.previewEnabled;
          final soundEnabled = chatSettings?.soundEnabled;
          final vibration = chatSettings?.vibration;
          final mentionsOnly = chatSettings?.mentionsOnly ?? false;
          final keywords = chatSettings?.keywords ?? const <String>[];
          final keywordsOn = _keywordsExpanded || keywords.isNotEmpty;
          final supportsMentions = (widget.isGroup && !widget.isChannel) ||
              CommunityService.isCommunityChannelId(widget.chatId);

          final String soundSummary;
          if (_supportsChannels && _androidSoundTitle != null) {
            soundSummary = _androidSoundTitle!;
          } else if (soundEnabled == null) {
            soundSummary = l10n.translate('chat_notif_use_global');
          } else if (soundEnabled) {
            soundSummary = soundOptionLabel(chatSettings?.soundUri, l10n: l10n);
          } else {
            soundSummary = l10n.translate('notif_sound_none');
          }

          return ListView(
            physics: TheavScrollBehavior.settingsPhysicsOf(context),
            padding: EdgeInsets.only(top: topClearance, bottom: 48),
            children: [
              // 1. Alerts & Preview
              TheavInsetGroup(
                header: l10n.translate('notif_category_alerts_title'),
                children: [
                  TheavListRow(
                    leading: PrivacyIconBadge(
                      icon: effective.isMuted
                          ? const iconoir.BellOff()
                          : const iconoir.Bell(),
                    ),
                    title: l10n.translate('chat_notif_mute'),
                    subtitle: _muteLabel(
                      muteState,
                      muteUntil,
                      effective.isMuted,
                      l10n,
                    ),
                    showChevron: true,
                    onTap: () => _showMutePicker(
                      provider,
                      muteState,
                      muteUntil,
                      l10n,
                    ),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.Eye()),
                    title: l10n.translate('chat_notif_preview'),
                    subtitle: l10n.translate('chat_notif_preview_desc'),
                    trailing: TheavSwitch(
                      value: previewEnabled,
                      onChanged: (value) {
                        _updateChatSetting(
                          provider,
                          (existing) => existing.copyWith(previewEnabled: value),
                        );
                      },
                    ),
                  ),
                ],
              ),

              // 2. Sound & Vibration (+ Android per-chat channel)
              TheavInsetGroup(
                header: l10n.translate('notif_section_sound_vibration'),
                children: [
                  TheavListRow(
                    leading: PrivacyIconBadge(
                      icon: soundEnabled == false
                          ? const iconoir.SoundOff()
                          : const iconoir.SoundHigh(),
                    ),
                    title: l10n.translate('chat_notif_sound'),
                    valueText: soundSummary,
                    showChevron: true,
                    onTap: () => _supportsChannels
                        ? _pickAndroidSound(provider)
                        : _showSoundOptions(provider, soundEnabled, l10n),
                  ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.SmartphoneDevice(),
                    ),
                    title: l10n.translate('chat_notif_vibration'),
                    valueText: vibration == null
                        ? l10n.translate('chat_notif_use_global')
                        : _vibrationLabel(vibration, l10n),
                    showChevron: true,
                    onTap: () => _showVibrationPicker(
                      vibration,
                      (pattern) => _setVibration(provider, pattern),
                      l10n: l10n,
                    ),
                  ),
                  if (_supportsChannels) ...[
                    TheavListRow(
                      leading:
                          const PrivacyIconBadge(icon: iconoir.Settings()),
                      title: l10n.translate('notif_android_channel_settings'),
                      trailing: iconoir.OpenNewWindow(
                        width: 17,
                        height: 17,
                        color: palette.subtext,
                      ),
                      onTap: () => NotificationService()
                          .openChatChannelSettings(widget.chatId),
                    ),
                    if (_hasCustomChannel)
                      TheavListRow(
                        leading: const PrivacyIconBadge(icon: iconoir.Undo()),
                        title: l10n.translate('notif_android_channel_reset'),
                        onTap: () => _resetChatChannel(provider),
                      ),
                  ],
                ],
              ),

              // 3. Mentions & Keywords
              TheavInsetGroup(
                header: l10n.translate('notif_section_filters'),
                footer: keywords.isNotEmpty &&
                        !provider.globalSettings.keywordsNotifications
                    ? l10n.translate('chat_notif_keywords_independent_hint')
                    : null,
                children: [
                  if (supportsMentions)
                    TheavListRow(
                      leading: const PrivacyIconBadge(icon: iconoir.AtSign()),
                      title: l10n.translate('chat_notif_mentions_only'),
                      subtitle:
                          l10n.translate('chat_notif_mentions_only_desc'),
                      trailing: TheavSwitch(
                        value: mentionsOnly,
                        onChanged: (value) {
                          _updateChatSetting(
                            provider,
                            (existing) => existing.copyWith(mentionsOnly: value),
                          );
                        },
                      ),
                    ),
                  TheavListRow(
                    leading: const PrivacyIconBadge(icon: iconoir.Bookmark()),
                    title: l10n.translate('chat_notif_keywords'),
                    subtitle: l10n.translate('chat_notif_keywords_desc'),
                    trailing: TheavSwitch(
                      value: keywordsOn,
                      onChanged: (value) {
                        if (value) {
                          setState(() => _keywordsExpanded = true);
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) _keywordFocusNode.requestFocus();
                          });
                        } else {
                          setState(() => _keywordsExpanded = false);
                          _keywordFocusNode.unfocus();
                          if (keywords.isNotEmpty) {
                            _updateChatSetting(
                              provider,
                              (existing) => existing.copyWith(keywords: []),
                            );
                          }
                        }
                      },
                    ),
                  ),
                  AnimatedSize(
                    duration: motionDuration,
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: keywordsOn
                        ? NotificationKeywordsCard(
                            keywords: keywords,
                            focusNode: _keywordFocusNode,
                            hintText: l10n.translate('chat_notif_keyword_hint'),
                            onAdd: (kw) => _updateChatSetting(
                              provider,
                              (existing) => existing.copyWith(
                                keywords: [...existing.keywords, kw],
                              ),
                            ),
                            onRemove: (kw) {
                              final updated =
                                  keywords.where((k) => k != kw).toList();
                              _updateChatSetting(
                                provider,
                                (existing) =>
                                    existing.copyWith(keywords: updated),
                              );
                            },
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),

              // 4. Reset to global
              TheavInsetGroup(
                children: [
                  TheavListRow(
                    leading: const PrivacyIconBadge(
                      icon: iconoir.Undo(),
                      isDestructive: true,
                    ),
                    title: l10n.translate('chat_notif_reset'),
                    subtitle: l10n.translate('chat_notif_reset_desc'),
                    isDestructive: true,
                    onTap: () => _confirmResetChat(provider),
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  // ======================= Android: per-chat channel =======================

  Future<void> _loadChannelState() async {
    if (!_supportsChannels) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final title = prefs.getString(_soundTitleKey);
      final uri = await NotificationService().chatSoundUri(widget.chatId);
      if (!mounted) return;
      setState(() {
        _androidSoundTitle = title;
        _hasCustomChannel = title != null || uri != null;
      });
    } catch (e) {
      debugPrint('ChatNotificationSettings: failed to load channel state: $e');
    }
  }

  Future<void> _storeSoundTitle(String? title) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (title == null) {
        await prefs.remove(_soundTitleKey);
      } else {
        await prefs.setString(_soundTitleKey, title);
      }
    } catch (_) {}
  }

  VibrationPattern _effectiveVibration(NotificationSettingsProvider provider) {
    final perChat = provider.getChatSettings(widget.chatId)?.vibration;
    if (perChat != null) return perChat;
    final global = provider.globalSettings;
    if (widget.isChannel) return global.channelVibration;
    return widget.isGroup
        ? global.groupChatVibration
        : global.privateChatVibration;
  }

  Future<void> _applyChannel(
    NotificationSettingsProvider provider, {
    required String? soundUri,
  }) {
    return NotificationService().applyChatChannelSettings(
      chatId: widget.chatId,
      chatTitle: widget.chatName,
      isGroup: widget.isGroup,
      useCustomChannel: true,
      soundUri: soundUri,
      vibration: _effectiveVibration(provider),
    );
  }

  Future<void> _pickAndroidSound(NotificationSettingsProvider provider) async {
    final l10n = context.l10n;
    HapticUtils.tap();
    final service = NotificationService();
    final currentUri = await service.chatSoundUri(widget.chatId);
    final pick = await service.pickChatSound(currentUri: currentUri);
    if (pick == null || !mounted) return;

    final silent = pick.uri == '';
    _updateChatSetting(
      provider,
      (existing) => existing.copyWith(soundEnabled: !silent, soundUri: ''),
    );

    final title = pick.title.isNotEmpty
        ? pick.title
        : (silent
            ? l10n.translate('notif_sound_none')
            : l10n.translate('notif_sound_default'));
    await _storeSoundTitle(title);
    await _applyChannel(provider, soundUri: pick.uri);
    if (!mounted) return;
    setState(() {
      _androidSoundTitle = title;
      _hasCustomChannel = true;
    });
  }

  void _setVibration(
    NotificationSettingsProvider provider,
    VibrationPattern? pattern,
  ) {
    _updateChatSetting(
      provider,
      (existing) => pattern == null
          ? existing.copyWith(clearVibration: true)
          : existing.copyWith(vibration: pattern),
    );
    if (!_supportsChannels) return;
    if (pattern == null && !_hasCustomChannel) return;
    _applyVibrationToChannel(provider);
  }

  Future<void> _applyVibrationToChannel(
    NotificationSettingsProvider provider,
  ) async {
    final l10n = context.l10n;
    final service = NotificationService();
    String? soundUri;
    String? title = _androidSoundTitle;
    if (_hasCustomChannel) {
      soundUri = await service.chatSoundUri(widget.chatId);
    } else {
      final soundOff =
          provider.getChatSettings(widget.chatId)?.soundEnabled == false;
      soundUri = soundOff ? '' : null;
      title = soundOff
          ? l10n.translate('notif_sound_none')
          : l10n.translate('notif_sound_default');
    }
    if (title != null) await _storeSoundTitle(title);
    await _applyChannel(provider, soundUri: soundUri);
    if (!mounted) return;
    setState(() {
      _androidSoundTitle = title;
      _hasCustomChannel = true;
    });
  }

  Future<void> _resetChatChannel(NotificationSettingsProvider provider) async {
    _updateChatSetting(
      provider,
      (existing) => existing.copyWith(
        clearSoundEnabled: true,
        clearSoundUri: true,
        clearVibration: true,
      ),
    );
    await _removeChatChannel();
  }

  Future<void> _removeChatChannel() async {
    await NotificationService().applyChatChannelSettings(
      chatId: widget.chatId,
      chatTitle: widget.chatName,
      isGroup: widget.isGroup,
      useCustomChannel: false,
    );
    await _storeSoundTitle(null);
    if (!mounted) return;
    setState(() {
      _androidSoundTitle = null;
      _hasCustomChannel = false;
    });
  }

  Future<void> _confirmResetChat(NotificationSettingsProvider provider) async {
    final l10n = context.l10n;
    final confirmed = await showTheavDialog<bool>(
      context: context,
      title: l10n.translate('chat_notif_reset'),
      message: l10n.translate('chat_notif_reset_desc'),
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
    if (_supportsChannels) {
      await _removeChatChannel();
    }
    await provider.removeChatSettings(widget.chatId);
    if (!mounted) return;
    GlassToastService().show(
      context,
      l10n.translate('notif_chat_reset_done'),
      iconWidget: iconoir.Check(
        width: 16,
        height: 16,
        color:
            PrivacyPastelPalette.resolve(context, PrivacyTone.mint).foreground,
      ),
    );
    Navigator.of(context).pop();
  }

  void _updateChatSetting(
    NotificationSettingsProvider provider,
    ChatNotificationSettings Function(ChatNotificationSettings) updater,
  ) {
    final existing = provider.getChatSettings(widget.chatId) ??
        ChatNotificationSettings(chatId: widget.chatId);
    final updated = updater(existing);
    provider.saveChatSettings(widget.chatId, updated);
  }

  String _muteLabel(
    MuteState state,
    DateTime? until,
    bool effectiveMuted,
    AppLocalizations l10n,
  ) {
    switch (state) {
      case MuteState.default_:
        final base = l10n.translate('chat_notif_use_global');
        return effectiveMuted
            ? '$base (${l10n.translate('notif_ex_muted')})'
            : base;
      case MuteState.notMuted:
        return l10n.translate('chat_notif_mute_off');
      case MuteState.muted:
        return l10n.translate('chat_notif_mute_forever');
      case MuteState.mutedUntil:
        if (until != null) {
          final duration = until.difference(DateTime.now());
          if (duration.isNegative) {
            return l10n.translate('chat_notif_mute_expired');
          }
          final hours = duration.inHours;
          final minutes = duration.inMinutes.remainder(60);
          if (hours >= 24) {
            final days = hours ~/ 24;
            return l10n
                .translate('chat_notif_mute_for_days')
                .replaceAll('{days}', days.toString());
          }
          return l10n
              .translate('chat_notif_mute_for_hours')
              .replaceAll('{hours}', hours.toString())
              .replaceAll('{minutes}', minutes.toString().padLeft(2, '0'));
        }
        return l10n.translate('chat_notif_mute_forever');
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

  void _triggerVibrationFeedback(VibrationPattern? pattern) {
    if (pattern == null || pattern == VibrationPattern.none) return;
    if (pattern == VibrationPattern.long) {
      HapticFeedback.heavyImpact();
    } else if (pattern == VibrationPattern.doubleShort ||
        pattern == VibrationPattern.tripleShort) {
      HapticFeedback.mediumImpact();
    } else {
      HapticUtils.selection();
    }
  }

  void _showMutePicker(
    NotificationSettingsProvider provider,
    MuteState current,
    DateTime? currentUntil,
    AppLocalizations l10n,
  ) {
    HapticUtils.tap();
    final hasActiveTimer = current == MuteState.mutedUntil &&
        currentUntil != null &&
        currentUntil.isAfter(DateTime.now());

    showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('chat_notif_mute'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (ctx) => SingleChildScrollView(
        child: TheavInsetGroup(
          margin: EdgeInsets.zero,
          dividerIndent: 52,
          children: [
            if (hasActiveTimer)
              TheavListRow(
                leading: const PrivacyIconBadge(icon: iconoir.Clock()),
                title: _muteLabel(current, currentUntil, true, l10n),
                trailing: const TheavCheckCircle(selected: true, size: 22),
              ),
            TheavListRow(
              leading: const PrivacyIconBadge(icon: iconoir.Bell()),
              title: l10n.translate('chat_notif_use_global'),
              trailing: TheavCheckCircle(
                selected: current == MuteState.default_,
                size: 22,
              ),
              onTap: () {
                provider.setMuteState(widget.chatId, MuteState.default_);
                Navigator.of(ctx).pop();
              },
            ),
            TheavListRow(
              leading:
                  const PrivacyIconBadge(icon: iconoir.BellNotification()),
              title: l10n.translate('chat_notif_mute_off'),
              trailing: TheavCheckCircle(
                selected: current == MuteState.notMuted,
                size: 22,
              ),
              onTap: () {
                provider.setMuteState(widget.chatId, MuteState.notMuted);
                Navigator.of(ctx).pop();
              },
            ),
            TheavListRow(
              leading: const PrivacyIconBadge(icon: iconoir.BellOff()),
              title: l10n.translate('chat_notif_mute_1h'),
              onTap: () {
                provider.setMuteState(
                  widget.chatId,
                  MuteState.mutedUntil,
                  until: DateTime.now().add(const Duration(hours: 1)),
                );
                Navigator.of(ctx).pop();
              },
            ),
            TheavListRow(
              leading: const PrivacyIconBadge(icon: iconoir.BellOff()),
              title: l10n.translate('chat_notif_mute_8h'),
              onTap: () {
                provider.setMuteState(
                  widget.chatId,
                  MuteState.mutedUntil,
                  until: DateTime.now().add(const Duration(hours: 8)),
                );
                Navigator.of(ctx).pop();
              },
            ),
            TheavListRow(
              leading: const PrivacyIconBadge(icon: iconoir.BellOff()),
              title: l10n.translate('chat_notif_mute_2d'),
              onTap: () {
                provider.setMuteState(
                  widget.chatId,
                  MuteState.mutedUntil,
                  until: DateTime.now().add(const Duration(days: 2)),
                );
                Navigator.of(ctx).pop();
              },
            ),
            TheavListRow(
              leading: const PrivacyIconBadge(icon: iconoir.BellOff()),
              title: l10n.translate('chat_notif_mute_forever'),
              trailing: TheavCheckCircle(
                selected: current == MuteState.muted,
                size: 22,
              ),
              onTap: () {
                provider.setMuteState(widget.chatId, MuteState.muted);
                Navigator.of(ctx).pop();
              },
            ),
            TheavListRow(
              leading: const PrivacyIconBadge(icon: iconoir.Calendar()),
              title: l10n.translate('chat_notif_mute_custom'),
              showChevron: true,
              onTap: () async {
                Navigator.of(ctx).pop();
                final now = DateTime.now();
                final picked = await showDatePicker(
                  context: context,
                  initialDate: now.add(const Duration(days: 1)),
                  firstDate: now,
                  lastDate: now.add(const Duration(days: 365)),
                );
                if (picked == null || !mounted) return;
                final time = await showTimePicker(
                  context: context,
                  initialTime: TimeOfDay.now(),
                  builder: (tCtx, child) => MediaQuery(
                    data: MediaQuery.of(tCtx)
                        .copyWith(alwaysUse24HourFormat: true),
                    child: child ?? const SizedBox.shrink(),
                  ),
                );
                if (time == null || !mounted) return;
                final until = DateTime(
                  picked.year,
                  picked.month,
                  picked.day,
                  time.hour,
                  time.minute,
                );
                if (until.isAfter(DateTime.now())) {
                  provider.setMuteState(
                    widget.chatId,
                    MuteState.mutedUntil,
                    until: until,
                  );
                } else {
                  final isEn =
                      l10n.locale.languageCode.toLowerCase().startsWith('en');
                  GlassToastService().showError(
                    context,
                    isEn
                        ? 'Please choose a future time'
                        : 'Выберите время в будущем',
                  );
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSoundOptions(
    NotificationSettingsProvider provider,
    bool? currentSound,
    AppLocalizations l10n,
  ) {
    final currentUri = provider.getChatSettings(widget.chatId)?.soundUri;
    final currentId = currentSound == false
        ? kSilentSoundId
        : normalizeSoundId(currentUri);

    SoundPickerSheet.show(
      context,
      title: l10n.translate('chat_notif_sound'),
      currentSoundId: currentId,
      allowUseGlobal: true,
      useGlobalInitially: currentSound == null,
      onSelectUseGlobal: () {
        _updateChatSetting(
          provider,
          (existing) => existing.copyWith(
            clearSoundEnabled: true,
            clearSoundUri: true,
          ),
        );
      },
      onSelected: (soundId) {
        final enabled = soundId != kSilentSoundId;
        _updateChatSetting(
          provider,
          (existing) => existing.copyWith(
            soundEnabled: enabled,
            soundUri: enabled ? soundId : '',
          ),
        );
      },
    );
  }

  void _showVibrationPicker(
    VibrationPattern? current,
    ValueChanged<VibrationPattern?> onChanged, {
    required AppLocalizations l10n,
  }) {
    HapticUtils.tap();
    showTheavModalSheet<void>(
      context: context,
      title: l10n.translate('chat_notif_vibration'),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      builder: (ctx) => SingleChildScrollView(
        child: TheavInsetGroup(
          margin: EdgeInsets.zero,
          dividerIndent: 16,
          children: [
            TheavListRow(
              title: l10n.translate('chat_notif_use_global'),
              trailing: TheavCheckCircle(selected: current == null, size: 22),
              onTap: () {
                HapticUtils.selection();
                onChanged(null);
                Navigator.of(ctx).pop();
              },
            ),
            for (final pattern in VibrationPattern.values)
              TheavListRow(
                title: _vibrationLabel(pattern, l10n),
                trailing:
                    TheavCheckCircle(selected: pattern == current, size: 22),
                onTap: () {
                  _triggerVibrationFeedback(pattern);
                  onChanged(pattern);
                  Navigator.of(ctx).pop();
                },
              ),
          ],
        ),
      ),
    );
  }
}
