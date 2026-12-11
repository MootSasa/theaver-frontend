import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show Color;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../l10n/app_localizations.dart';
import 'notification_channels.dart';
import 'notification_history_store.dart';
import 'notification_images.dart';
import 'notification_payload.dart';

/// Per-notification display options resolved from user settings.
class MessagePresentationOptions {
  const MessagePresentationOptions({
    this.showPreview = true,
    this.soundEnabled = true,
    this.darwinSound,
    this.vibrationPattern,
    this.vibrationEnabled = true,
  });

  final bool showPreview;
  final bool soundEnabled;
  final String? darwinSound;
  final Int64List? vibrationPattern;
  final bool vibrationEnabled;
}

/// Renders chat-message notifications through flutter_local_notifications on
/// Android, iOS and macOS.
///
/// * One notification per chat. On Android it uses `id 0 + tag chat_<id>` — the
///   same key the backend uses for FCM/HMS notification messages — so a
///   foreground notification replaces the background push notification and vice versa.
/// * Android: MessagingStyle with recent history, avatars, "Ответить" (inline
///   reply) and "Прочитано" actions, a group summary.
/// * iOS/macOS: thread per chat, category with reply/read actions.
///
/// Usable from the main isolate and from background isolates.
class MessageNotificationPresenter {
  MessageNotificationPresenter(this.plugin);

  final FlutterLocalNotificationsPlugin plugin;
  final Map<String, Set<int>> _darwinIdsByChat = <String, Set<int>>{};

  static const String groupKey = 'app.theaver.messenger.MESSAGES';
  static const String actionReply = 'reply';
  static const String actionMarkRead = 'mark_read';
  static const String darwinMessageCategory = 'message';
  static const String darwinChannelMessageCategory = 'channel_message';
  static const String darwinCallCategory = 'incoming_call';
  static const int _summaryId = 1;
  static const String _summaryTag = 'messages_summary';
  static const Color _accent = Color(0xFFD97E1A);

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get _isDarwin => !kIsWeb && (Platform.isIOS || Platform.isMacOS);
  static bool get _isEn {
    final code = AppLocalizations.current?.locale.languageCode;
    if (code != null && code.isNotEmpty) return code.toLowerCase().startsWith('en');
    return !kIsWeb && Platform.localeName.toLowerCase().startsWith('en');
  }

  /// Android tag of a chat notification (shared with the backend).
  static String tagFor(String chatId) => 'chat_$chatId';

  /// Notification ID of a chat. Android uses 0 + tag (matches FCM/HMS); Darwin
  /// has no tags, so a stable per-chat ID is used as fallback.
  static int idFor(String chatId) {
    if (_isAndroid) return 0;
    return _stableId('chat_$chatId');
  }

  /// Per-message notification ID on Darwin so foreground local notifications
  /// stack under the chat's `threadIdentifier` instead of overwriting each other.
  static int idForMessage(ChatMessageNotification m) {
    if (_isAndroid) return 0;
    final msgId = m.messageId?.trim() ?? '';
    if (msgId.isNotEmpty) {
      return _stableId('chat_${m.chatId}_m_$msgId');
    }
    return _stableId('chat_${m.chatId}_${DateTime.now().microsecondsSinceEpoch}');
  }

  /// Scoped Darwin `threadIdentifier` separating topics, comment threads, and reactions.
  static String threadIdFor(ChatMessageNotification m) {
    if (m.isReaction || m.notificationType == 'reaction') {
      return 'chat_${m.chatId}_react';
    }
    final topic = m.topicId?.trim() ?? '';
    if (topic.isNotEmpty && topic != '0') {
      return 'chat_${m.chatId}_t_$topic';
    }
    final thread = m.threadRootMessageId?.trim() ?? '';
    if (thread.isNotEmpty && thread != '0') {
      return 'chat_${m.chatId}_th_$thread';
    }
    return tagFor(m.chatId);
  }

  static int _stableId(String key) {
    // FNV-1a 31-bit: stable across isolates and app restarts (String.hashCode is not guaranteed).
    var hash = 0x811c9dc5;
    for (final unit in key.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash == 0 || hash == 1 ? hash + 2 : hash;
  }

  /// Darwin notification categories (reply/read for messages, read-only for channels,
  /// accept/decline for calls). On iOS, AppDelegate registers localized categories itself.
  static List<DarwinNotificationCategory> darwinCategories() {
    final isEn = _isEn;
    return <DarwinNotificationCategory>[
      DarwinNotificationCategory(
        darwinMessageCategory,
        actions: <DarwinNotificationAction>[
          DarwinNotificationAction.text(
            actionReply,
            isEn ? 'Reply' : 'Ответить',
            buttonTitle: isEn ? 'Send' : 'Отправить',
            placeholder: isEn ? 'Message' : 'Сообщение',
          ),
          DarwinNotificationAction.plain(
            actionMarkRead,
            isEn ? 'Mark as read' : 'Прочитано',
          ),
        ],
      ),
      DarwinNotificationCategory(
        darwinChannelMessageCategory,
        actions: <DarwinNotificationAction>[
          DarwinNotificationAction.plain(
            actionMarkRead,
            isEn ? 'Mark as read' : 'Прочитано',
          ),
        ],
      ),
      DarwinNotificationCategory(
        darwinCallCategory,
        actions: <DarwinNotificationAction>[
          DarwinNotificationAction.plain(
            'accept_call',
            isEn ? 'Accept' : 'Принять',
            options: <DarwinNotificationActionOption>{
              DarwinNotificationActionOption.foreground,
            },
          ),
          DarwinNotificationAction.plain(
            'decline_call',
            isEn ? 'Decline' : 'Отклонить',
            options: <DarwinNotificationActionOption>{
              DarwinNotificationActionOption.destructive,
            },
          ),
        ],
      ),
    ];
  }

  /// Shows (or updates) the conversation notification for [m].
  Future<void> present(
    ChatMessageNotification m, {
    MessagePresentationOptions options = const MessagePresentationOptions(),
    String? authToken,
  }) async {
    final hiddenText = _isEn ? 'New message' : 'Новое сообщение';
    final text = options.showPreview ? m.text : hiddenText;
    final history = await NotificationHistoryStore.append(
      m.chatId,
      NotificationHistoryEntry(
        text: text,
        senderName: options.showPreview
            ? (m.isGroup ? m.senderName : m.chatName)
            : '',
        senderKey: options.showPreview
            ? (m.senderId.isNotEmpty ? m.senderId : m.senderName)
            : 'hidden',
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        messageId: m.messageId,
      ),
      userId: m.targetUserId,
    );

    try {
      await _show(m, history, options, authToken: authToken);
    } catch (e, st) {
      debugPrint('MessageNotificationPresenter: rich notification failed: $e\n$st');
      // Fallback: plain notification without images/styles so the user still gets it.
      try {
        await _showPlain(m, text, options);
      } catch (e2) {
        debugPrint('MessageNotificationPresenter: plain notification failed: $e2');
      }
    }
  }

  /// Re-renders a chat notification from stored history after an own reply
  /// (inline reply from the notification shade).
  Future<void> appendOwnReply({
    required Map<String, dynamic> tapPayload,
    required String text,
    String? authToken,
    String? userId,
  }) async {
    final m = ChatMessageNotification.fromPush(tapPayload);
    if (m == null) return;
    final explicitUserId = userId?.trim();
    final effectiveUserId =
        (explicitUserId != null && explicitUserId.isNotEmpty)
            ? explicitUserId
            : m.targetUserId;
    final resolvedMessage = (effectiveUserId != null &&
            effectiveUserId.isNotEmpty &&
            (m.targetUserId == null || m.targetUserId!.isEmpty))
        ? m.copyWith(targetUserId: effectiveUserId)
        : m;
    final history = await NotificationHistoryStore.append(
      resolvedMessage.chatId,
      NotificationHistoryEntry(
        text: text,
        senderName: _isEn ? 'You' : 'Вы',
        senderKey: 'me',
        timestampMs: DateTime.now().millisecondsSinceEpoch,
        isOwn: true,
      ),
      userId: resolvedMessage.targetUserId,
    );
    try {
      await _show(
        resolvedMessage,
        history,
        const MessagePresentationOptions(),
        silentUpdate: true,
        authToken: authToken,
      );
    } catch (e) {
      debugPrint('MessageNotificationPresenter: reply update failed: $e');
    }
  }

  Future<void> _show(
    ChatMessageNotification m,
    List<NotificationHistoryEntry> history,
    MessagePresentationOptions options, {
    bool silentUpdate = false,
    String? authToken,
  }) async {
    final payload = jsonEncode(m.toTapPayload());
    final last = history.isNotEmpty
        ? history.last.text
        : (options.showPreview ? m.text : (_isEn ? 'New message' : 'Новое сообщение'));
    final title =
        options.showPreview && m.chatName.isNotEmpty ? m.chatName : 'Theaver';
    final body = (options.showPreview &&
            m.isGroup &&
            history.isNotEmpty &&
            history.last.senderName.isNotEmpty &&
            !history.last.isOwn)
        ? '${history.last.senderName}: $last'
        : last;

    AndroidNotificationDetails? android;
    if (_isAndroid) {
      android = await _androidDetails(
        m,
        history,
        options,
        silentUpdate: silentUpdate,
        authToken: authToken,
      );
    }
    DarwinNotificationDetails? darwin;
    if (_isDarwin) {
      final isReadOnly = m.isChannel ||
          m.isReaction ||
          m.chatType == 'system' ||
          m.notificationType == 'reaction' ||
          m.notificationType == 'security_alert' ||
          m.notificationType == 'join_request' ||
          m.notificationType == 'scheduled_reminder' ||
          m.notificationType == 'chat_invite' ||
          m.notificationType == 'contact_added';
      darwin = DarwinNotificationDetails(
        presentAlert: !silentUpdate,
        presentBanner: !silentUpdate,
        presentList: true,
        presentBadge: true,
        presentSound: options.soundEnabled && !silentUpdate,
        sound: (options.soundEnabled && !silentUpdate)
            ? options.darwinSound
            : null,
        threadIdentifier: threadIdFor(m),
        categoryIdentifier:
            isReadOnly ? darwinChannelMessageCategory : darwinMessageCategory,
        subtitle: null,
      );
    }

    final notifId = (_isDarwin && !silentUpdate) ? idForMessage(m) : idFor(m.chatId);
    if (_isDarwin) {
      (_darwinIdsByChat[m.chatId] ??= <int>{}).add(notifId);
    }
    await plugin.show(
      notifId,
      title,
      body,
      NotificationDetails(android: android, iOS: darwin, macOS: darwin),
      payload: payload,
    );

    if (_isAndroid) {
      await _updateAndroidSummary(
        hideNames: !options.showPreview,
        userId: m.targetUserId,
      );
    }
  }

  Future<AndroidNotificationDetails> _androidDetails(
    ChatMessageNotification m,
    List<NotificationHistoryEntry> history,
    MessagePresentationOptions options, {
    bool silentUpdate = false,
    String? authToken,
  }) async {
    final customChannel =
        m.isSilent ? null : await NotificationChannels.customChannelFor(m.chatId);
    final channelId = m.isSilent
        ? NotificationChannels.silent
        : (customChannel ??
            NotificationChannels.forChat(
              isGroup: m.isGroup,
              isChannel: m.isChannel,
              isMention: m.isMention,
              isReaction: m.isReaction,
              soundEnabled: options.soundEnabled,
            ));

    final chatAvatarPath = options.showPreview
        ? await downloadOrGetCachedAvatar(m.avatarUrl, authToken: authToken)
        : null;
    final senderAvatarPath = options.showPreview
        ? (m.isGroup
            ? await downloadOrGetCachedAvatar(
                m.senderAvatarUrl,
                authToken: authToken,
              )
            : chatAvatarPath)
        : null;

    final isEn = _isEn;
    final me = Person(name: isEn ? 'You' : 'Вы', key: 'me');
    final people = <String, Person>{};
    Person personFor(NotificationHistoryEntry e) {
      if (e.isOwn) return me;
      if (!options.showPreview) {
        return const Person(name: 'Theaver', key: 'hidden');
      }
      final key = e.senderKey.isNotEmpty ? e.senderKey : e.senderName;
      return people.putIfAbsent(key, () {
        final isLatestSender = key == (m.senderId.isNotEmpty ? m.senderId : m.senderName);
        final iconPath = isLatestSender ? senderAvatarPath : null;
        return Person(
          name: e.senderName.isNotEmpty ? e.senderName : m.chatName,
          key: key,
          icon: iconPath != null ? BitmapFilePathAndroidIcon(iconPath) : null,
        );
      });
    }

    final messages = history
        .map((e) => Message(e.text, DateTime.fromMillisecondsSinceEpoch(e.timestampMs), personFor(e)))
        .toList();

    final style = MessagingStyleInformation(
      me,
      conversationTitle:
          options.showPreview && (m.isGroup || m.isChannel) ? m.chatName : null,
      groupConversation: options.showPreview && (m.isGroup || m.isChannel),
      messages: messages,
    );

    final isReadOnly = m.isChannel ||
        m.chatType == 'system' ||
        m.notificationType == 'security_alert' ||
        m.notificationType == 'join_request' ||
        m.notificationType == 'scheduled_reminder' ||
        m.notificationType == 'chat_invite' ||
        m.notificationType == 'contact_added';

    return AndroidNotificationDetails(
      channelId,
      (customChannel != null && options.showPreview)
          ? m.chatName
          : NotificationChannels.label(channelId),
      channelDescription: NotificationChannels.description(channelId),
      importance: Importance.high,
      priority: Priority.high,
      icon: '@drawable/ic_notification',
      color: _accent,
      largeIcon: options.showPreview && (m.isGroup || m.isChannel) && chatAvatarPath != null
          ? FilePathAndroidBitmap(chatAvatarPath)
          : null,
      category: AndroidNotificationCategory.message,
      styleInformation: style,
      groupKey: groupKey,
      tag: tagFor(m.chatId),
      autoCancel: true,
      onlyAlertOnce: silentUpdate,
      playSound: options.soundEnabled,
      enableVibration: options.vibrationEnabled,
      vibrationPattern: options.vibrationPattern,
      when: DateTime.now().millisecondsSinceEpoch,
      showWhen: true,
      visibility: NotificationVisibility.private,
      actions: isReadOnly
          ? <AndroidNotificationAction>[
              AndroidNotificationAction(
                actionMarkRead,
                isEn ? 'Mark as read' : 'Прочитано',
                cancelNotification: true,
              ),
            ]
          : <AndroidNotificationAction>[
              AndroidNotificationAction(
                actionReply,
                isEn ? 'Reply' : 'Ответить',
                inputs: <AndroidNotificationActionInput>[
                  AndroidNotificationActionInput(label: isEn ? 'Message' : 'Сообщение'),
                ],
                cancelNotification: false,
                allowGeneratedReplies: true,
              ),
              AndroidNotificationAction(
                actionMarkRead,
                isEn ? 'Mark as read' : 'Прочитано',
                cancelNotification: true,
              ),
            ],
    );
  }

  Future<void> _showPlain(
    ChatMessageNotification m,
    String text,
    MessagePresentationOptions options,
  ) async {
    final channelId = NotificationChannels.forChat(
      isGroup: m.isGroup,
      isChannel: m.isChannel,
      soundEnabled: options.soundEnabled,
    );
    final title =
        options.showPreview && m.chatName.isNotEmpty ? m.chatName : 'Theaver';
    final body = (options.showPreview && m.isGroup && m.senderName.isNotEmpty)
        ? '${m.senderName}: $text'
        : text;
    final notifId = _isDarwin ? idForMessage(m) : idFor(m.chatId);
    if (_isDarwin) {
      (_darwinIdsByChat[m.chatId] ??= <int>{}).add(notifId);
    }
    final darwinThread = threadIdFor(m);
    await plugin.show(
      notifId,
      title,
      body,
      NotificationDetails(
        android: _isAndroid
            ? AndroidNotificationDetails(
                channelId,
                NotificationChannels.label(channelId),
                channelDescription: NotificationChannels.description(channelId),
                importance: Importance.high,
                priority: Priority.high,
                icon: '@drawable/ic_notification',
                color: _accent,
                tag: tagFor(m.chatId),
                groupKey: groupKey,
              )
            : null,
        iOS: _isDarwin
            ? DarwinNotificationDetails(
                presentSound: options.soundEnabled,
                sound: options.soundEnabled ? options.darwinSound : null,
                threadIdentifier: darwinThread,
              )
            : null,
        macOS: _isDarwin
            ? DarwinNotificationDetails(
                presentSound: options.soundEnabled,
                sound: options.soundEnabled ? options.darwinSound : null,
                threadIdentifier: darwinThread,
              )
            : null,
      ),
      payload: jsonEncode(m.toTapPayload()),
    );
  }

  Future<void> _updateAndroidSummary({
    bool hideNames = false,
    String? userId,
  }) async {
    final chats = await NotificationHistoryStore.activeChats(userId: userId);
    if (chats.length < 2) {
      try {
        await plugin.cancel(_summaryId, tag: _summaryTag);
      } catch (_) {}
      return;
    }
    final lines = <String>[];
    for (final chatId in chats.reversed.take(6)) {
      final h = await NotificationHistoryStore.read(chatId, userId: userId);
      if (h.isEmpty) continue;
      final e = h.last;
      if (hideNames || e.senderName.isEmpty) {
        lines.add(e.text);
      } else {
        lines.add('${e.senderName}: ${e.text}');
      }
    }
    final summary = _isEn
        ? 'New messages in ${chats.length} chats'
        : 'Новые сообщения в ${chats.length} чатах';
    await plugin.show(
      _summaryId,
      'Theaver',
      summary,
      NotificationDetails(
        android: AndroidNotificationDetails(
          NotificationChannels.privateChats,
          NotificationChannels.label(NotificationChannels.privateChats),
          channelDescription: NotificationChannels.description(NotificationChannels.privateChats),
          icon: '@drawable/ic_notification',
          color: _accent,
          groupKey: groupKey,
          setAsGroupSummary: true,
          onlyAlertOnce: true,
          playSound: false,
          enableVibration: false,
          tag: _summaryTag,
          styleInformation: InboxStyleInformation(lines, summaryText: summary),
        ),
      ),
    );
  }

  /// Cancels individual Darwin notifications corresponding to deleted [messageIds].
  Future<void> cancelMessagesOnDarwin(
    String chatId,
    Iterable<String> messageIds,
  ) async {
    if (!_isDarwin || chatId.isEmpty) return;
    final tracked = _darwinIdsByChat[chatId];
    for (final rawId in messageIds) {
      final mid = rawId.trim();
      if (mid.isEmpty) continue;
      final nid = _stableId('chat_${chatId}_m_$mid');
      tracked?.remove(nid);
      try {
        await plugin.cancel(nid);
      } catch (e) {
        debugPrint('MessageNotificationPresenter: darwin cancel msg $mid failed: $e');
      }
    }
    if (tracked != null && tracked.isEmpty) {
      _darwinIdsByChat.remove(chatId);
    }
  }

  /// Removes the chat notification (any source: local, FCM-rendered) and its history.
  Future<void> cancelChat(String chatId, {String? userId}) async {
    final darwinIds = <int>{
      idFor(chatId),
      ...?_darwinIdsByChat.remove(chatId),
    };
    if (_isDarwin) {
      final stored = await NotificationHistoryStore.read(
        chatId,
        userId: userId,
      );
      for (final entry in stored) {
        final mid = entry.messageId?.trim() ?? '';
        if (mid.isNotEmpty) {
          darwinIds.add(_stableId('chat_${chatId}_m_$mid'));
        }
      }
    }
    await NotificationHistoryStore.clear(chatId, userId: userId);
    try {
      if (_isAndroid) {
        await plugin.cancel(0, tag: tagFor(chatId));
        await _updateAndroidSummary(userId: userId);
      } else {
        for (final nid in darwinIds) {
          await plugin.cancel(nid);
        }
      }
    } catch (e) {
      debugPrint('MessageNotificationPresenter: cancel failed: $e');
    }
  }

  Future<void> cancelAll({String? userId}) async {
    _darwinIdsByChat.clear();
    await NotificationHistoryStore.clearAll(userId: userId);
    try {
      await plugin.cancelAll();
    } catch (_) {}
  }
}
