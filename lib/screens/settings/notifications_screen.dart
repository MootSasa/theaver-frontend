import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/notification_service.dart';
import '../../services/push_service_detector.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/notification_settings_launcher.dart';
import '../../services/settings_service.dart';
import '../../l10n/app_localizations.dart';
import '../../widgets/design_system/theav_design_system.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/settings/settings_group.dart';
import '../../widgets/common/adaptive_switch.dart';
import '../../widgets/notifications/huawei_autostart_prompt.dart';
import '../../utils/haptic_utils.dart';
import 'chat_type_notifications_screen.dart';
import 'badge_settings_screen.dart';
import 'notification_exceptions_screen.dart';
import 'widgets/sound_picker_sheet.dart';

/// Экран настроек уведомлений — полная реализация в фирменном стиле.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({Key? key}) : super(key: key);

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen>
    with WidgetsBindingObserver {
  bool _isSendingTest = false;
  bool _canUseFullScreenIntent = true;
  final TextEditingController _globalKeywordController = TextEditingController();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkFullScreenIntentPermission();
    }
  }

  Future<void> _checkFullScreenIntentPermission() async {
    final canUse = await NotificationSettingsLauncher.canUseFullScreenIntent();
    if (mounted && canUse != _canUseFullScreenIntent) {
      setState(() => _canUseFullScreenIntent = canUse);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _globalKeywordController.dispose();
    super.dispose();
  }

  void _addGlobalKeyword(
    NotificationSettingsProvider provider,
    List<String> current,
  ) {
    final kw = _globalKeywordController.text.trim();
    if (kw.isEmpty) return;
    final lower = kw.toLowerCase();
    if (current.any((e) => e.trim().toLowerCase() == lower)) {
      _globalKeywordController.clear();
      return;
    }
    provider.updateGlobalSettings(globalKeywords: [...current, kw]);
    _globalKeywordController.clear();
  }

  Future<void> _handleSendTestNotification() async {
    HapticUtils.tap();
    setState(() => _isSendingTest = true);

    final res = await NotificationService().sendTestNotification();

    if (!mounted) return;
    setState(() => _isSendingTest = false);

    final success = res['success'] == true;
    final message = res['message'] ?? (success ? 'Тестовое уведомление отправлено' : 'Ошибка отправки');

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: success ? const Color(0xFF2E7D32) : Colors.redAccent,
        duration: const Duration(seconds: 4),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String _getPushServiceTitle() {
    switch (NotificationService().pushServiceType) {
      case PushServiceType.hms:
        return 'Служба Push: Huawei Push Kit';
      case PushServiceType.gms:
        return 'Служба Push: Google FCM';
      case PushServiceType.none:
        return 'Служба Push: Только локальные';
    }
  }

  String _getPushServiceSubtitle() {
    final detector = PushServiceDetector();
    final hasToken = NotificationService().pushToken != null &&
        NotificationService().pushToken!.isNotEmpty;
    final tokenStatus = hasToken ? 'Токен активен' : 'Токен ожидается';

    if (detector.isHuaweiDevice) {
      return '$tokenStatus • ${detector.hmsStatusDescription}';
    }
    final serviceName = NotificationService().pushServiceType == PushServiceType.gms
        ? 'Google Play Services'
        : 'Без cloud push';
    return '$tokenStatus • $serviceName';
  }

  String _repeatLabel(int minutes) {
    if (minutes <= 0) return 'Выключен';
    if (minutes < 60) return 'Через $minutes мин';
    final hours = minutes ~/ 60;
    return 'Через $hours ч';
  }

  String _formatMinutesOfDay(int minutes) {
    final normalized = ((minutes % 1440) + 1440) % 1440;
    final h = (normalized ~/ 60).toString().padLeft(2, '0');
    final m = (normalized % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _pickDndTime({
    required BuildContext context,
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
    if (picked != null) {
      onPicked(picked.hour * 60 + picked.minute);
    }
  }

  void _showRepeatPicker(BuildContext context, int current, ValueChanged<int> onChanged) {
    HapticUtils.tap();
    final options = [0, 5, 10, 30, 60, 120];

    showTheavModalSheet<void>(
      context: context,
      title: 'Повтор уведомлений',
      padding: const EdgeInsets.fromLTRB(0, 8, 0, 14),
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ...options.map((m) => ListTile(
                title: Text(_repeatLabel(m)),
                trailing: m == current
                    ? const Icon(Icons.check, color: Color(0xFF0088CC))
                    : null,
                onTap: () {
                  HapticUtils.selection();
                  onChanged(m);
                  Navigator.pop(ctx);
                },
              )),
        ],
      ),
    );
  }

  void _showResetDialog(BuildContext context, NotificationSettingsProvider provider) {
    HapticUtils.tap();

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Сбросить все настройки'),
        content: const Text(
          'Сбросить все параметры уведомлений к исходным значениям '
          'и удалить все персональные настройки для чатов? Действие необратимо.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              provider.resetAllSettings();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Все настройки уведомлений сброшены')),
              );
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.redAccent,
              foregroundColor: Colors.white,
            ),
            child: const Text('Сбросить'),
          ),
        ],
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkFullScreenIntentPermission();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final provider = context.read<NotificationSettingsProvider>();
      if (provider.isInitialized) {
        provider.refreshFromServer();
      } else {
        provider.init();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;

    return SettingsFloatingScaffold(
      title: l10n.translate('notifications_title'),
      body: Consumer<NotificationSettingsProvider>(
          builder: (context, provider, _) {
            final s = provider.globalSettings;
            final exceptions = provider.exceptions;

            final privateExCount = exceptions.where((e) => e.chatType == 'private').length;
            final groupExCount = exceptions
                .where((e) => e.chatType == 'group' || e.chatType == 'supergroup')
                .length;
            final channelExCount = exceptions.where((e) => e.chatType == 'channel').length;

            return ListView(
              physics: const ClampingScrollPhysics(),
              padding: EdgeInsets.only(
                top: SettingsFloatingHeader.topClearanceOf(context) + 8,
                bottom: 24,
              ),
              children: [
                // === Главный переключатель и статус доставки ===
                SettingsGroup(
                  title: 'Служба уведомлений',
                  children: [
                    AdaptiveSwitchListTile(
                      secondary: const Icon(Icons.notifications_active, color: Color(0xFF0088CC)),
                      title: Text(l10n.translate('notifications_enabled')),
                      subtitle: Text(l10n.translate('notifications_enabled_desc')),
                      value: s.notificationsEnabled,
                      onChanged: (value) {
                        HapticUtils.selection();
                        provider.updateGlobalSettings(notificationsEnabled: value);
                      },
                    ),
                    ListTile(
                      leading: const Icon(Icons.notifications_active_outlined, color: Color(0xFF0088CC)),
                      title: const Text('Отправить тестовое уведомление'),
                      subtitle: const Text('Проверить локальные и Push-уведомления'),
                      trailing: _isSendingTest
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.send_rounded, size: 20, color: Color(0xFF0088CC)),
                      onTap: _isSendingTest ? null : _handleSendTestNotification,
                    ),
                    ListTile(
                      leading: Icon(
                        NotificationService().pushServiceType == PushServiceType.hms
                            ? Icons.cloud_done_rounded
                            : (NotificationService().pushServiceType == PushServiceType.gms
                                ? Icons.cloud_done_rounded
                                : Icons.cloud_off_rounded),
                        color: NotificationService().pushServiceType != PushServiceType.none
                            ? const Color(0xFF2E7D32)
                            : Colors.orange,
                      ),
                      title: Text(_getPushServiceTitle()),
                      subtitle: Text(_getPushServiceSubtitle()),
                      trailing: (PushServiceDetector().hmsStatusCode != null &&
                              PushServiceDetector().hmsStatusCode != 0 &&
                              PushServiceDetector().isHuaweiDevice)
                          ? TextButton(
                              onPressed: () {
                                PushServiceDetector().resolveHmsError();
                              },
                              child: const Text('Исправить'),
                            )
                          : null,
                    ),
                  ],
                ),

                if (!s.notificationsEnabled) ...[
                  const SizedBox(height: 32),
                  Center(
                    child: Icon(Icons.notifications_off, size: 64, color: Colors.grey[400]),
                  ),
                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      l10n.translate('notifications_disabled_hint'),
                      style: TextStyle(color: Colors.grey[600], fontSize: 14),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],

                if (s.notificationsEnabled) ...[
                  // === Оповещения для чатов ===
                  SettingsGroup(
                    title: 'Оповещения для чатов',
                    children: [
                      ListTile(
                        leading: const Icon(Icons.person, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_private_chats')),
                        subtitle: Text(
                          '${s.privateChatNotifications ? "Включены" : "Отключены"}'
                          '${privateExCount > 0 ? " • $privateExCount исключений" : ""}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AdaptiveSwitch(
                              value: s.privateChatNotifications,
                              onChanged: (val) {
                                HapticUtils.selection();
                                provider.updateGlobalSettings(privateChatNotifications: val);
                              },
                            ),
                            const Icon(Icons.chevron_right, color: Colors.grey),
                          ],
                        ),
                        onTap: () {
                          HapticUtils.tap();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ChatTypeNotificationsScreen(
                                category: ChatCategory.privateChats,
                              ),
                            ),
                          );
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.group, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_group_chats')),
                        subtitle: Text(
                          '${s.groupChatNotifications ? "Включены" : "Отключены"}'
                          '${groupExCount > 0 ? " • $groupExCount исключений" : ""}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AdaptiveSwitch(
                              value: s.groupChatNotifications,
                              onChanged: (val) {
                                HapticUtils.selection();
                                provider.updateGlobalSettings(groupChatNotifications: val);
                              },
                            ),
                            const Icon(Icons.chevron_right, color: Colors.grey),
                          ],
                        ),
                        onTap: () {
                          HapticUtils.tap();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ChatTypeNotificationsScreen(
                                category: ChatCategory.groupChats,
                              ),
                            ),
                          );
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.campaign, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_channels')),
                        subtitle: Text(
                          '${s.channelNotifications ? "Включены" : "Отключены"}'
                          '${channelExCount > 0 ? " • $channelExCount исключений" : ""}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AdaptiveSwitch(
                              value: s.channelNotifications,
                              onChanged: (val) {
                                HapticUtils.selection();
                                provider.updateGlobalSettings(channelNotifications: val);
                              },
                            ),
                            const Icon(Icons.chevron_right, color: Colors.grey),
                          ],
                        ),
                        onTap: () {
                          HapticUtils.tap();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ChatTypeNotificationsScreen(
                                category: ChatCategory.channels,
                              ),
                            ),
                          );
                        },
                      ),
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.favorite_outline, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_reactions')),
                        subtitle: Text(l10n.translate('notifications_reactions_desc')),
                        value: s.reactionsNotifications,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(reactionsNotifications: val);
                        },
                      ),
                    ],
                  ),

                  // === Звонки ===
                  SettingsGroup(
                    title: l10n.translate('notifications_calls'),
                    children: [
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.call, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_call_notifications')),
                        value: s.callNotifications,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(callNotifications: val);
                        },
                      ),
                      if (s.callNotifications) ...[
                        ListTile(
                          title: const Text('Мелодия звонка'),
                          subtitle: Text(soundOptionLabel(s.callRingtone, isRingtone: true)),
                          trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                          onTap: () {
                            SoundPickerSheet.show(
                              context,
                              title: 'Мелодия звонка',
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
                        AdaptiveSwitchListTile(
                          title: Text(l10n.translate('notifications_vibration')),
                          value: s.callVibration,
                          onChanged: (val) {
                            HapticUtils.selection();
                            provider.updateGlobalSettings(callVibration: val);
                          },
                        ),
                        if (!_canUseFullScreenIntent)
                          ListTile(
                            leading: const Icon(Icons.fullscreen, color: Colors.orange),
                            title: const Text('Полноэкранный показ звонков'),
                            subtitle: const Text(
                              'Разрешите показ входящих звонков поверх экрана блокировки',
                            ),
                            trailing: const Icon(Icons.open_in_new, color: Colors.grey),
                            onTap: () async {
                              HapticUtils.tap();
                              await NotificationSettingsLauncher
                                  .requestFullScreenIntentPermission();
                            },
                          ),
                      ],
                    ],
                  ),

                  // === Значок и в приложении ===
                  SettingsGroup(
                    title: 'Поведение',
                    children: [
                      ListTile(
                        leading: const Icon(Icons.badge, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_badge')),
                        subtitle: Text(s.badgeEnabled
                            ? (s.badgeMode == BadgeMode.messages
                                ? 'Включен • Количество сообщений'
                                : 'Включен • Количество чатов')
                            : 'Отключен'),
                        trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                        onTap: () {
                          HapticUtils.tap();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const BadgeSettingsScreen(),
                            ),
                          );
                        },
                      ),
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.phone_android, color: Color(0xFF0088CC)),
                        title: const Text('Уведомления при открытом приложении'),
                        subtitle: const Text(
                          'Показывать системные уведомления, пока Theaver открыт',
                        ),
                        value: s.foregroundNotifications,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(foregroundNotifications: val);
                        },
                      ),
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.chat_bubble_outline, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_popup')),
                        subtitle: Text(l10n.translate('notifications_popup_desc')),
                        value: s.popupEnabled,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(popupEnabled: val);
                        },
                      ),
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.visibility_outlined, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_preview')),
                        subtitle: Text(l10n.translate('notifications_content_preview_desc')),
                        value: s.contentPreview,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(contentPreview: val);
                        },
                      ),
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.switch_account_outlined, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_other_accounts')),
                        subtitle: Text(l10n.translate('notifications_other_accounts_desc')),
                        value: s.accountNotifications,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(accountNotifications: val);
                        },
                      ),
                      ListTile(
                        leading: const Icon(Icons.settings_applications_outlined, color: Color(0xFF0088CC)),
                        title: const Text('Системные настройки уведомлений'),
                        trailing: const Icon(Icons.open_in_new, color: Colors.grey),
                        onTap: () {
                          HapticUtils.tap();
                          NotificationSettingsLauncher.openAppNotificationSettings();
                        },
                      ),
                      if (HuaweiAutoStartPrompt.isRelevant)
                        ListTile(
                          leading: const Icon(Icons.rocket_launch_outlined, color: Color(0xFF0088CC)),
                          title: const Text('Автозапуск (Huawei)'),
                          subtitle: const Text('Нужен, чтобы уведомления приходили, когда Theaver закрыт'),
                          trailing: const Icon(Icons.open_in_new, color: Colors.grey),
                          onTap: () {
                            HapticUtils.tap();
                            HuaweiAutoStartPrompt.openSettings();
                          },
                        ),
                      ListTile(
                        leading: const Icon(Icons.update, color: Color(0xFF0088CC)),
                        title: const Text('Повторять уведомления'),
                        subtitle: Text(_repeatLabel(s.repeatNotifications)),
                        onTap: () => _showRepeatPicker(
                          context,
                          s.repeatNotifications,
                          (m) => provider.updateGlobalSettings(repeatNotifications: m),
                        ),
                      ),
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.archive_outlined, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_keep_archived_unmuted')),
                        subtitle: Text(l10n.translate('archive_keep_unmuted_desc')),
                        value: s.keepArchivedUnmuted,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(keepArchivedUnmuted: val);
                        },
                      ),
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.label_important_outline, color: Color(0xFF0088CC)),
                        title: const Text('Ключевые слова'),
                        subtitle: const Text(
                          'Уведомлять при совпадении слов даже в беззвучных чатах',
                        ),
                        value: s.keywordsNotifications,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(keywordsNotifications: val);
                        },
                      ),
                      if (s.keywordsNotifications) ...[
                        if (s.globalKeywords.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                            child: Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              children: s.globalKeywords
                                  .map(
                                    (kw) => Chip(
                                      label: Text(kw),
                                      deleteIcon: const Icon(Icons.close, size: 16),
                                      onDeleted: () {
                                        final next = s.globalKeywords
                                            .where((e) => e != kw)
                                            .toList();
                                        provider.updateGlobalSettings(
                                          globalKeywords: next,
                                        );
                                      },
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                          child: TextField(
                            controller: _globalKeywordController,
                            decoration: InputDecoration(
                              hintText: 'Добавить ключевое слово...',
                              isDense: true,
                              border: const OutlineInputBorder(),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              suffixIcon: IconButton(
                                icon: const Icon(Icons.add),
                                onPressed: () => _addGlobalKeyword(
                                  provider,
                                  s.globalKeywords,
                                ),
                              ),
                            ),
                            onSubmitted: (_) => _addGlobalKeyword(
                              provider,
                              s.globalKeywords,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),

                  // === Тихие часы (Не беспокоить) ===
                  SettingsGroup(
                    title: l10n.translate('notifications_dnd_section'),
                    children: [
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.bedtime_outlined, color: Color(0xFF0088CC)),
                        title: Text(l10n.translate('notifications_dnd_title')),
                        subtitle: Text(l10n.translate('notifications_dnd_desc')),
                        value: s.dndEnabled,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateGlobalSettings(
                            dndEnabled: val,
                            dndTimezoneOffsetMinutes:
                                DateTime.now().timeZoneOffset.inMinutes,
                          );
                        },
                      ),
                      if (s.dndEnabled) ...[
                        ListTile(
                          leading: const Icon(Icons.schedule, color: Color(0xFF0088CC)),
                          title: Text(l10n.translate('notifications_dnd_start')),
                          trailing: Text(
                            _formatMinutesOfDay(s.dndStartMinute),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0088CC),
                            ),
                          ),
                          onTap: () => _pickDndTime(
                            context: context,
                            currentMinutes: s.dndStartMinute,
                            onPicked: (mins) => provider.updateGlobalSettings(
                              dndStartMinute: mins,
                              dndTimezoneOffsetMinutes:
                                  DateTime.now().timeZoneOffset.inMinutes,
                            ),
                          ),
                        ),
                        ListTile(
                          leading: const Icon(Icons.wb_sunny_outlined, color: Color(0xFF0088CC)),
                          title: Text(l10n.translate('notifications_dnd_end')),
                          trailing: Text(
                            _formatMinutesOfDay(s.dndEndMinute),
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF0088CC),
                            ),
                          ),
                          onTap: () => _pickDndTime(
                            context: context,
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

                  // === Фоновое подключение (для VPN и надежности) ===
                  SettingsGroup(
                    title: 'Фоновые службы',
                    children: [
                      AdaptiveSwitchListTile(
                        secondary: const Icon(Icons.wifi_tethering, color: Color(0xFF0088CC)),
                        title: const Text('Фоновое подключение'),
                        subtitle: const Text(
                          'Постоянное соединение в фоне для надежной доставки сообщений и работы через VPN',
                        ),
                        value: provider.backgroundConnection,
                        onChanged: (val) {
                          HapticUtils.selection();
                          provider.updateBackgroundConnection(val);
                        },
                      ),
                    ],
                  ),

                  // === Исключения ===
                  SettingsGroup(
                    title: 'Исключения',
                    children: [
                      ListTile(
                        leading: const Icon(Icons.tune, color: Color(0xFF0088CC)),
                        title: const Text('Исключения'),
                        subtitle: Text(
                          exceptions.isEmpty
                              ? 'Нет исключений'
                              : '${exceptions.length} чатов с особыми настройками',
                        ),
                        trailing: const Icon(Icons.chevron_right, color: Colors.grey),
                        onTap: () {
                          HapticUtils.tap();
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const NotificationExceptionsScreen(),
                            ),
                          );
                        },
                      ),
                    ],
                  ),

                  // === Сброс ===
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8.0),
                    child: Divider(height: 1),
                  ),
                  ListTile(
                    leading: const Icon(Icons.restore, color: Colors.redAccent),
                    title: const Text(
                      'Сбросить все настройки',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                    subtitle: const Text(
                      'Сбросить все настройки уведомлений и удалить исключения',
                    ),
                    onTap: () => _showResetDialog(context, provider),
                  ),
                ],
              ],
            );
          },
        ),
      );
  }
}

