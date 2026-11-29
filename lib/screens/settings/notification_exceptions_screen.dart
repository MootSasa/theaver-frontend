import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/notification_settings_provider.dart';
import '../../services/settings_service.dart';
import '../../widgets/settings/settings_floating_header.dart';
import '../../widgets/settings/settings_group.dart';
import '../../widgets/user/avatar_with_status.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/image_utils.dart';
import 'chat_notification_settings_screen.dart';

class NotificationExceptionsScreen extends StatefulWidget {
  const NotificationExceptionsScreen({Key? key}) : super(key: key);

  @override
  State<NotificationExceptionsScreen> createState() =>
      _NotificationExceptionsScreenState();
}

class _NotificationExceptionsScreenState
    extends State<NotificationExceptionsScreen> {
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

  String _formatExceptionDescription(ChatNotificationSettings s) {
    final parts = <String>[];
    if (s.muteState == MuteState.muted) {
      parts.add('Без звука');
    } else if (s.muteState == MuteState.notMuted) {
      parts.add('Звук включён');
    } else if (s.muteState == MuteState.mutedUntil && s.muteUntil != null) {
      final hours = s.muteUntil!.difference(DateTime.now()).inHours;
      if (hours > 0) {
        parts.add('Без звука на $hoursч');
      } else {
        parts.add('Без звука');
      }
    }
    if (s.previewEnabled == false) {
      parts.add('Без предпросмотра');
    } else if (s.previewEnabled == true) {
      parts.add('Предпросмотр включён');
    }
    if (s.soundEnabled == false) {
      parts.add('Звук выкл');
    }
    if (s.mentionsOnly) {
      parts.add('Только упоминания');
    }
    if (s.keywords.isNotEmpty) {
      parts.add('Ключевые слова (${s.keywords.length})');
    }
    return parts.isEmpty ? 'Особые настройки' : parts.join(' • ');
  }

  void _showClearAllDialog(BuildContext context, NotificationSettingsProvider provider) {
    HapticUtils.tap();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Сбросить исключения'),
        content: const Text(
          'Удалить все индивидуальные настройки уведомлений для чатов? '
          'Ко всем чатам будут применяться общие настройки.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              provider.resetAllChatSettings();
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Все исключения сброшены')),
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
  Widget build(BuildContext context) {
    const title = 'Исключения';

    return SettingsFloatingScaffold(
      title: title,
      body: Consumer<NotificationSettingsProvider>(
          builder: (context, provider, _) {
            final exceptions = provider.exceptions;

            if (exceptions.isEmpty) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(32.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.tune_rounded, size: 72, color: Colors.grey[400]),
                      const SizedBox(height: 16),
                      Text(
                        'Нет исключений',
                        style: Theme.of(context).textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: Colors.grey[700],
                            ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Вы можете настроить персональные параметры уведомлений в профиле любого чата или группы.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey[600], fontSize: 14),
                      ),
                    ],
                  ),
                ),
              );
            }

            final privateList = exceptions.where((e) => e.chatType == 'private').toList();
            final groupList = exceptions
                .where((e) => e.chatType == 'group' || e.chatType == 'supergroup')
                .toList();
            final channelList = exceptions.where((e) => e.chatType == 'channel').toList();

            return ListView(
              physics: const ClampingScrollPhysics(),
              padding: EdgeInsets.only(
                top: SettingsFloatingHeader.topClearanceOf(context) + 8,
                bottom: 24,
              ),
              children: [
                if (privateList.isNotEmpty)
                  SettingsGroup(
                    title: 'Личные чаты (${privateList.length})',
                    children: privateList.map((ex) => _buildExceptionTile(context, provider, ex)).toList(),
                  ),
                if (groupList.isNotEmpty)
                  SettingsGroup(
                    title: 'Группы (${groupList.length})',
                    children: groupList.map((ex) => _buildExceptionTile(context, provider, ex)).toList(),
                  ),
                if (channelList.isNotEmpty)
                  SettingsGroup(
                    title: 'Каналы (${channelList.length})',
                    children: channelList.map((ex) => _buildExceptionTile(context, provider, ex)).toList(),
                  ),
                const SizedBox(height: 16),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.delete_sweep_outlined, color: Colors.redAccent),
                    label: const Text(
                      'Сбросить все исключения',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: const BorderSide(color: Colors.redAccent),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () => _showClearAllDialog(context, provider),
                  ),
                ),
                const SizedBox(height: 24),
              ],
            );
          },
        ),
      );
  }

  Widget _buildExceptionTile(
    BuildContext context,
    NotificationSettingsProvider provider,
    ChatNotificationException ex,
  ) {
    final isMuted = ex.settings.muteState == MuteState.muted;
    final cachedChat = ChatInstantCache.instance.getSync(ex.settings.chatId)?.chat;
    final dbChat = _dbChatsById[ex.settings.chatId];
    final isPrivate = ex.chatType == 'private';
    final isBot = cachedChat?.isBot ?? dbChat?.isBot ?? false;
    final rawPeerId = (ex.otherUserId != null && ex.otherUserId!.isNotEmpty)
        ? ex.otherUserId
        : (cachedChat?.otherUserId ?? dbChat?.otherUserId);
    final canResolvePrivate = isPrivate &&
        !isBot &&
        ContactsService.shouldResolveUserIdentity(rawPeerId);
    final resolvedTitle = canResolvePrivate
        ? ContactsService.resolvePeerName(
            rawPeerId,
            ex.chatTitle,
            isBot: isBot,
          )
        : ex.chatTitle;
    final baseAvatar = ex.avatarUrl ?? cachedChat?.avatarUrl ?? dbChat?.avatarUrl;
    final resolvedAvatar = canResolvePrivate
        ? ContactsService.resolvePeerAvatarUrl(
            rawPeerId,
            baseAvatar,
            isBot: isBot,
          )
        : baseAvatar;
    final avatarProvider = !isPrivate ? avatarImageProvider(resolvedAvatar) : null;

    return ListTile(
      leading: isPrivate
          ? AvatarWithStatus(
              userId: rawPeerId,
              avatarUrl: resolvedAvatar,
              name: resolvedTitle,
              radius: 20,
              resolveContactOverride: canResolvePrivate,
            )
          : CircleAvatar(
              backgroundColor:
                  const Color(0xFF0088CC).withValues(alpha: 0.15),
              backgroundImage: avatarProvider,
              onBackgroundImageError:
                  avatarProvider != null ? (_, __) {} : null,
              child: avatarProvider == null
                  ? Text(
                      resolvedTitle.isNotEmpty
                          ? resolvedTitle[0].toUpperCase()
                          : '?',
                      style: const TextStyle(
                        color: Color(0xFF0088CC),
                        fontWeight: FontWeight.bold,
                      ),
                    )
                  : null,
            ),
      title: Text(resolvedTitle),
      subtitle: Text(
        _formatExceptionDescription(ex.settings),
        style: TextStyle(
          color: isMuted ? Colors.orange : Colors.grey[600],
          fontSize: 13,
        ),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.close, size: 20, color: Colors.grey),
        tooltip: 'Удалить исключение',
        onPressed: () {
          HapticUtils.tap();
          provider.removeChatSettings(ex.settings.chatId);
        },
      ),
      onTap: () {
        HapticUtils.tap();
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatNotificationSettingsScreen(
              chatId: ex.settings.chatId,
              chatName: resolvedTitle,
              isGroup: ex.chatType != 'private',
              isChannel: ex.chatType == 'channel',
            ),
          ),
        );
      },
    );
  }
}
