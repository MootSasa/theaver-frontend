import 'dart:convert';
import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter/widgets.dart' show WidgetsFlutterBinding;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:huawei_push/huawei_push.dart' as hms;
import 'package:uuid/uuid.dart';

import '../../config/app_config.dart';
import '../account_manager.dart';
import '../contacts_service.dart';
import '../settings_service.dart';
import '../update_service.dart';
import '../websocket_service.dart';
import 'call_notifications.dart';
import 'message_notification_presenter.dart';
import 'notification_channels.dart';
import 'notification_dedup_store.dart';
import 'notification_history_store.dart';
import 'notification_payload.dart';

/// Initializes flutter_local_notifications in a background isolate.
Future<FlutterLocalNotificationsPlugin> initBackgroundNotificationsPlugin() async {
  final plugin = FlutterLocalNotificationsPlugin();
  await plugin.initialize(
    const InitializationSettings(
      android: AndroidInitializationSettings('@drawable/ic_notification'),
      iOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
        // On iOS AppDelegate registers localized categories; passing [] avoids overwriting them.
        notificationCategories: <DarwinNotificationCategory>[],
      ),
      macOS: DarwinInitializationSettings(
        requestAlertPermission: false,
        requestBadgePermission: false,
        requestSoundPermission: false,
      ),
      linux: LinuxInitializationSettings(
        defaultActionName: 'Open',
      ),
    ),
  );
  await NotificationChannels.ensureBaseChannels(plugin);
  return plugin;
}

/// FCM background handler (must be a top-level function).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (kIsWeb) return;
  final data = Map<String, dynamic>.from(message.data);
  final msgType = data['type']?.toString() ?? '';

  // Chat messages with a notification block are rendered by the OS itself.
  if (message.notification != null && msgType != 'incoming_call' && msgType != 'call_ended') {
    return;
  }

  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
  } catch (_) {}
  await processBackgroundPushData(data);
}

/// HMS background handler for data messages (calls, sync). Chat messages are
/// notification messages rendered by the Huawei notification center.
@pragma('vm:entry-point')
void hmsMessagingBackgroundHandler(hms.RemoteMessage message) async {
  if (kIsWeb) return;
  WidgetsFlutterBinding.ensureInitialized();
  Map<String, dynamic> data = <String, dynamic>{};
  if (message.dataOfMap != null && message.dataOfMap!.isNotEmpty) {
    data = Map<String, dynamic>.from(message.dataOfMap!);
  } else if (message.data != null && message.data!.isNotEmpty) {
    data = normalizePushPayload(message.data);
  }
  if (data.isEmpty) return;
  await processBackgroundPushData(data);
}

/// Handles data-only pushes while the app UI is not running.
Future<void> processBackgroundPushData(Map<String, dynamic> data) async {
  final msgType = data['type']?.toString() ?? '';

  // On Android chat messages, reactions, alerts, read receipts, and app updates are
  // rendered/cancelled natively by TheaverFirebaseMessagingService / TheaverHmsMessageService.
  if (!kIsWeb &&
      Platform.isAndroid &&
      (msgType == 'new_message' ||
          msgType == 'reaction' ||
          msgType == 'channel_live_started' ||
          msgType == 'scheduled_reminder' ||
          msgType == 'join_request' ||
          msgType == 'security_alert' ||
          msgType == 'chat_invite' ||
          msgType == 'contact_added' ||
          msgType == 'read_status_updated' ||
          msgType == 'message_deleted' ||
          msgType == 'message_edited' ||
          msgType == 'app_update' ||
          msgType == 'incoming_call' ||
          msgType == 'call_ended')) {
    return;
  }

  final plugin = await initBackgroundNotificationsPlugin();
  final targetUserId = payloadString(data, const ['target_user_id']).trim();
  final effectiveUserId = await _resolveEffectiveBackgroundUserId(
    targetUserId: targetUserId,
  );
  try {
    await SettingsService().init();
    if (effectiveUserId != null && effectiveUserId.isNotEmpty) {
      await SettingsService().reloadForUser(effectiveUserId);
    }
  } catch (_) {}
  final gs = SettingsService().notificationSettings;
  final isEnBg = Platform.localeName.toLowerCase().startsWith('en');

  switch (msgType) {
    case 'call_ended':
      await CallNotifications.cancelIncoming(
        plugin,
        callId: data['call_id']?.toString(),
        chatId: data['chat_id']?.toString(),
      );
      return;
    case 'channel_live_started':
      if (!gs.notificationsEnabled || !gs.channelNotifications) return;
      final liveChatId = payloadString(data, const ['chat_id']);
      if (liveChatId.isEmpty) return;
      final liveTitle = payloadString(
        data,
        const ['chat_title', 'chat_name', 'caller_name'],
        isEnBg ? 'Channel' : 'Канал',
      );
      final liveAvatar =
          payloadString(data, const ['caller_avatar', 'avatar_url']);
      final liveNotif = ChatMessageNotification(
        chatId: liveChatId,
        chatName: liveTitle,
        senderName: '',
        text: isEnBg ? 'Live stream started' : 'Прямой эфир начался',
        senderId: payloadString(data, const ['caller_id']),
        avatarUrl: liveAvatar.isNotEmpty ? liveAvatar : null,
        isChannel: true,
        messageType: 'system',
        notificationType: 'channel_live_started',
        targetUserId:
            (effectiveUserId != null && effectiveUserId.isNotEmpty)
                ? effectiveUserId
                : null,
      );
      final liveKey = NotificationDedupStore.keyFor(
        kind: 'live',
        chatId: liveNotif.chatId,
        messageId: data['call_id']?.toString(),
        fallbackText: liveNotif.text,
        userId: effectiveUserId,
      );
      if (await NotificationDedupStore().checkAndMark(liveKey)) return;
      final liveToken = await _authToken(targetUserId: effectiveUserId ?? '');
      await MessageNotificationPresenter(plugin).present(
        liveNotif,
        authToken: liveToken,
      );
      return;
    case 'incoming_call':
      if (!gs.notificationsEnabled || !gs.callNotifications) return;
      final callId = data['call_id']?.toString() ?? '';
      if (!await CallNotifications.markCallShown(callId)) return;
      await _initContactsForBackground(targetUserId: effectiveUserId ?? '');
      final callerId = payloadString(data, const ['caller_id']).trim();
      final rawCallerName = payloadString(
        data,
        const ['caller_name', 'chat_name'],
        isEnBg ? 'Incoming call' : 'Входящий звонок',
      );
      final rawCallerAvatar =
          payloadString(data, const ['caller_avatar', 'avatar_url']);
      final isVideo =
          payloadBool(data['is_video']) ||
          data['call_type'] == 'video' ||
          payloadBool(data['video_enabled']);
      final isGroup =
          data['chat_type'] == 'group' ||
          data['chat_type'] == 'supergroup' ||
          payloadBool(data['is_group']);
      final canResolveCaller = ContactsService.shouldResolveUserIdentity(callerId);
      final callerName = canResolveCaller
          ? ContactsService.resolvePeerName(callerId, rawCallerName)
          : rawCallerName;
      final resolvedCallerAvatar = canResolveCaller
          ? ContactsService.resolvePeerAvatarUrl(
              callerId,
              rawCallerAvatar.isNotEmpty ? rawCallerAvatar : null,
            )
          : (rawCallerAvatar.isNotEmpty ? rawCallerAvatar : null);
      final rawChatTitle = data['chat_title']?.toString();
      final resolvedChatTitle =
          (!isGroup && canResolveCaller && rawChatTitle != null)
              ? ContactsService.resolvePeerName(callerId, rawChatTitle)
              : rawChatTitle;
      await CallNotifications.showIncoming(
        plugin,
        payload: <String, dynamic>{
          ...data,
          'type': 'incoming_call',
          'call_id': callId,
          'caller_name': callerName,
          if (resolvedCallerAvatar != null)
            'caller_avatar': resolvedCallerAvatar,
          if (resolvedChatTitle != null) 'chat_title': resolvedChatTitle,
          'is_video': isVideo,
        },
        callerName: callerName,
        callerAvatar: resolvedCallerAvatar,
        isVideo: isVideo,
        isGroup: isGroup,
        soundEnabled: gs.callSound && gs.callRingtone != 'none',
      );
      return;
    case 'read_status_updated':
      final chatId = data['chat_id']?.toString() ?? '';
      if (chatId.isEmpty) return;
      final badgeOnlyRaw =
          data['badge_only']?.toString().trim().toLowerCase();
      final badgeOnly = badgeOnlyRaw == 'true' || badgeOnlyRaw == '1';
      final badgeCountRaw = data['badge_count']?.toString();
      final badgeCount = int.tryParse(badgeCountRaw ?? '');
      if (!badgeOnly) {
        await MessageNotificationPresenter(plugin).cancelChat(
          chatId,
          userId: effectiveUserId,
        );
        if (Platform.isAndroid) {
          try {
            await const MethodChannel('app.theaver.messenger/native_notifications')
                .invokeMethod('cancelChat', <String, dynamic>{'chat_id': chatId});
          } catch (_) {}
          try {
            await const MethodChannel('app.theaver.messenger/push_detector')
                .invokeMethod('cancelChatNotifications', {'chat_id': chatId});
          } catch (_) {}
        } else if (Platform.isIOS) {
          try {
            await const MethodChannel('app.theaver.messenger/native_notifications')
                .invokeMethod('cancelChat', <String, dynamic>{
              'chat_id': chatId,
            });
          } catch (_) {}
          if (badgeCount != null) {
            try {
              await const MethodChannel(
                      'app.theaver.messenger/native_notifications')
                  .invokeMethod('setBadgeCount', <String, dynamic>{
                'count': badgeCount,
              });
            } catch (_) {}
          }
        }
      } else if (Platform.isIOS && badgeCount != null) {
        try {
          await const MethodChannel('app.theaver.messenger/native_notifications')
              .invokeMethod('setBadgeCount', <String, dynamic>{
            'count': badgeCount,
          });
        } catch (_) {}
      }
      return;
    case 'message_deleted':
      final delChatId = payloadString(data, const ['chat_id']);
      if (delChatId.isEmpty) return;
      final ids = parseNotificationMessageIds(data);
      if (ids.isEmpty) return;
      if (Platform.isIOS) {
        try {
          await const MethodChannel('app.theaver.messenger/native_notifications')
              .invokeMethod('onMessageDeleted', <String, dynamic>{
            'chat_id': delChatId,
            'message_ids': ids.toList(),
          });
        } catch (_) {}
      }
      final remaining = await NotificationHistoryStore.removeMessages(
        delChatId,
        ids,
        userId: effectiveUserId,
      );
      if (remaining != null && remaining.isEmpty) {
        await MessageNotificationPresenter(plugin).cancelChat(
          delChatId,
          userId: effectiveUserId,
        );
      }
      return;
    case 'message_edited':
      final editChatId = payloadString(data, const ['chat_id']);
      final editMsgId = payloadString(data, const ['message_id', 'id']);
      if (editChatId.isEmpty || editMsgId.isEmpty) return;
      final isEn = Platform.localeName.toLowerCase().startsWith('en');
      final previewHidden = payloadBool(data['preview_hidden']);
      final rawText = payloadString(data, const ['message_text', 'content']).trim();
      final editText = previewHidden
          ? (isEn ? 'New message' : 'Новое сообщение')
          : (rawText.isNotEmpty
              ? rawText
              : (isEn ? 'Message edited' : 'Сообщение изменено'));
      if (Platform.isIOS) {
        try {
          await const MethodChannel('app.theaver.messenger/native_notifications')
              .invokeMethod('onMessageEdited', <String, dynamic>{
            'chat_id': editChatId,
            'message_id': editMsgId,
            'message_text': editText,
            'preview_hidden': previewHidden,
          });
        } catch (_) {}
      }
      await NotificationHistoryStore.editMessage(
        editChatId,
        editMsgId,
        editText,
        userId: effectiveUserId,
      );
      return;
    case 'new_message':
    case 'reaction':
    case 'security_alert':
    case 'scheduled_reminder':
    case 'join_request':
    case 'chat_invite':
    case 'contact_added':
      if (msgType != 'security_alert' && !gs.notificationsEnabled) return;
      if (msgType == 'reaction' && !gs.reactionsNotifications) return;
      // Legacy data-only chat push (no notification block): render it ourselves.
      final rawMsg = ChatMessageNotification.fromPush(data);
      if (rawMsg == null) return;
      final eff = SettingsService().getEffectiveChatSettings(
        rawMsg.chatId,
        chatType: rawMsg.resolvedChatType,
      );
      if (msgType != 'security_alert' &&
          msgType != 'scheduled_reminder' &&
          eff.isMuted &&
          !(rawMsg.isMention && gs.mentionsNotifications)) {
        return;
      }
      await _initContactsForBackground(targetUserId: effectiveUserId ?? '');
      final overridden = _applyBackgroundContactOverrides(rawMsg, rawData: data);
      final m = (effectiveUserId != null &&
              effectiveUserId.isNotEmpty &&
              (overridden.targetUserId == null ||
                  overridden.targetUserId!.isEmpty))
          ? overridden.copyWith(targetUserId: effectiveUserId)
          : overridden;
      final key = NotificationDedupStore.keyFor(
        kind: msgType == 'reaction' ? 'react' : 'msg',
        chatId: m.chatId,
        messageId: m.messageId,
        fallbackText: m.text,
        userId: effectiveUserId,
      );
      if (await NotificationDedupStore().checkAndMark(key)) return;
      final bgToken = await _authToken(targetUserId: effectiveUserId ?? '');
      await MessageNotificationPresenter(plugin).present(
        m,
        options: MessagePresentationOptions(
          showPreview: eff.previewEnabled && !payloadBool(data['preview_hidden']),
          soundEnabled: !m.isSilent && !m.soundDisabled && eff.soundEnabled,
          vibrationEnabled: !m.isSilent && eff.vibration != VibrationPattern.none,
        ),
        authToken: bgToken,
      );
      return;
    case 'app_update':
      final latestVersion = data['latest_version']?.toString().trim() ?? '';
      final latestBuild = data['latest_build']?.toString().trim() ?? '';
      final dedupKey = 'app_update_${latestBuild.isNotEmpty ? latestBuild : latestVersion}';
      if (await NotificationDedupStore().checkAndMark(dedupKey)) return;
      final title = isEnBg
          ? (latestVersion.isNotEmpty
              ? 'Version $latestVersion available'
              : 'Theaver update available')
          : (latestVersion.isNotEmpty
              ? 'Доступна версия $latestVersion'
              : 'Доступно обновление Theaver');
      final langCode = isEnBg ? 'en' : 'ru';
      final rawNotes = data['release_notes']?.toString().trim() ?? '';
      final cleanNotes = AppUpdateInfo.extractPlainSummary(
        rawNotes,
        languageCode: langCode,
        maxChars: 160,
      );
      final body = cleanNotes.isNotEmpty
          ? cleanNotes
          : (isEnBg
              ? 'Tap to download and install the update'
              : 'Нажмите, чтобы загрузить и установить обновление');
      await plugin.show(
        9402,
        title,
        body,
        const NotificationDetails(
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
            categoryIdentifier: 'app_update',
          ),
          macOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: jsonEncode(<String, dynamic>{...data, 'type': 'app_update'}),
      );
      return;
    default:
      return;
  }
}

/// Handles notification actions that do not open the UI ("Ответить", "Прочитано").
/// flutter_local_notifications runs this in a dedicated background isolate even
/// while the app is alive, so it must be self-contained.
@pragma('vm:entry-point')
Future<void> notificationActionBackgroundHandler(NotificationResponse response) async {
  WidgetsFlutterBinding.ensureInitialized();
  await handleMessageNotificationAction(response);
}

/// Returns true if the response was a message action and was handled.
Future<bool> handleMessageNotificationAction(
  NotificationResponse response, {
  bool isBackgroundIsolate = true,
  FlutterLocalNotificationsPlugin? plugin,
}) async {
  final actionId = response.actionId;
  if (actionId != MessageNotificationPresenter.actionReply &&
      actionId != MessageNotificationPresenter.actionMarkRead) {
    return false;
  }
  final payload = normalizePushPayload(response.payload);
  final chatId = payload['chat_id']?.toString() ?? '';
  if (chatId.isEmpty) return true;

  // In the live foreground isolate, NEVER re-initialize the singleton plugin
  // via initBackgroundNotificationsPlugin(), which would wipe the foreground
  // onDidReceiveNotificationResponse callback to null.
  final resolvedPlugin = isBackgroundIsolate
      ? (plugin ?? await initBackgroundNotificationsPlugin())
      : (plugin ?? FlutterLocalNotificationsPlugin());
  final presenter = MessageNotificationPresenter(resolvedPlugin);
  final targetUserId = payload['target_user_id']?.toString().trim() ?? '';
  final effectiveUserId = await _resolveEffectiveBackgroundUserId(
    targetUserId: targetUserId,
  );
  // When executing inside the live foreground isolate for a non-active saved
  // account, NEVER reload global foreground singletons (SettingsService /
  // ContactsService) for that other account — use its token directly for HTTP.
  final isCrossAccountForeground = !isBackgroundIsolate &&
      effectiveUserId != AccountManager().currentAccount?.userId;
  if (!isCrossAccountForeground) {
    try {
      await SettingsService().init();
      if (effectiveUserId != null && effectiveUserId.isNotEmpty) {
        await SettingsService().reloadForUser(effectiveUserId);
      }
    } catch (_) {}
    await _initContactsForBackground(targetUserId: effectiveUserId ?? '');
  }
  final token = await _authToken(targetUserId: effectiveUserId ?? '');
  if (token == null) {
    debugPrint('NotificationActions: not logged in, ignoring $actionId');
    return true;
  }

  final topicIdStr = payload['topic_id']?.toString().trim() ?? '';
  final topicId = int.tryParse(topicIdStr);
  final threadRootStr = payload['thread_root_message_id']?.toString().trim() ?? '';
  final threadRootId = int.tryParse(threadRootStr);
  final queryParams = <String>[
    if (topicId != null && topicId > 0) 'topic_id=$topicId',
    if (threadRootId != null && threadRootId > 0) 'thread_root_message_id=$threadRootId',
  ];
  final readQuery = queryParams.isNotEmpty ? '?${queryParams.join('&')}' : '';
  final deviceId = WebSocketService.extractDeviceIdFromJwt(token) ??
      AccountManager().currentDeviceId ??
      '';

  if (actionId == MessageNotificationPresenter.actionReply) {
    final text = (response.input ?? '').trim();
    if (text.isEmpty) return true;
    final ok = await _post(
      '${AppConfig.baseUrl}/api/chats/$chatId/messages',
      token,
      <String, dynamic>{
        'content': text,
        'message_type': 'text',
        'local_id': const Uuid().v4(),
        if (topicId != null && topicId > 0) 'topic_id': topicId,
        if (threadRootId != null && threadRootId > 0)
          'thread_root_message_id': threadRootId,
      },
      deviceId: deviceId,
    );
    if (ok) {
      // Sending a message marks the chat as read on the server as well.
      await _post(
        '${AppConfig.baseUrl}/api/chats/$chatId/messages/read$readQuery',
        token,
        null,
        deviceId: deviceId,
      );
      await presenter.appendOwnReply(
        tapPayload: payload,
        text: text,
        authToken: token,
        userId: effectiveUserId,
      );
    }
    return true;
  }

  // mark_read
  final marked = await _post(
    '${AppConfig.baseUrl}/api/chats/$chatId/messages/read$readQuery',
    token,
    null,
    deviceId: deviceId,
  );
  if (marked) {
    await presenter.cancelChat(chatId, userId: effectiveUserId);
  }
  return true;
}

Future<String?> _resolveEffectiveBackgroundUserId({
  String targetUserId = '',
}) async {
  final trimmed = targetUserId.trim();
  try {
    final manager = AccountManager();
    if (manager.accounts.isEmpty && manager.currentAccount == null) {
      await manager.init();
    }
    if (trimmed.isNotEmpty) {
      return trimmed;
    }
    final currentId = manager.currentAccount?.userId;
    return (currentId != null && currentId.isNotEmpty) ? currentId : null;
  } catch (e) {
    debugPrint('BackgroundPush: account init failed: $e');
    return trimmed.isNotEmpty ? trimmed : null;
  }
}

Future<void> _initContactsForBackground({String targetUserId = ''}) async {
  try {
    final manager = AccountManager();
    if (manager.accounts.isEmpty && manager.currentAccount == null) {
      await manager.init();
    }
    final resolvedUserId = targetUserId.trim().isNotEmpty
        ? targetUserId.trim()
        : manager.currentAccount?.userId;
    await ContactsService.init(userId: resolvedUserId);
  } catch (e) {
    debugPrint('BackgroundPush: ContactsService init failed: $e');
  }
}

ChatMessageNotification _applyBackgroundContactOverrides(
  ChatMessageNotification m, {
  required Map<String, dynamic> rawData,
}) {
  if (m.isChannel) return m;
  final msgMap = rawData['message'] is Map
      ? Map<String, dynamic>.from(rawData['message'] as Map)
      : rawData;
  final senderChatId =
      (msgMap['sender_chat_id'] ?? rawData['sender_chat_id'])
              ?.toString()
              .trim() ??
          '';
  final isAnon = payloadBool(msgMap['is_from_anonymous_admin']) ||
      payloadBool(rawData['is_from_anonymous_admin']);
  final isMirrored =
      ((msgMap['channel_post_id'] ?? rawData['channel_post_id'])
                  ?.toString()
                  .trim() ??
              '')
          .isNotEmpty;
  final isBot = payloadBool(msgMap['sender_is_bot']) ||
      payloadBool(rawData['sender_is_bot']) ||
      payloadBool(rawData['is_bot']);

  if (m.isGroup) {
    final sid = m.senderId.trim();
    if (!ContactsService.shouldResolveUserIdentity(
      sid,
      senderChatId: senderChatId,
      isAnonymousAdmin: isAnon,
      isMirroredChannelPost: isMirrored,
      isBot: isBot,
    )) {
      return m;
    }
    return m.copyWith(
      senderName: ContactsService.resolvePeerName(
        sid,
        m.senderName,
        senderChatId: senderChatId,
        isAnonymousAdmin: isAnon,
        isMirroredChannelPost: isMirrored,
        isBot: isBot,
      ),
      senderAvatarUrl: ContactsService.resolvePeerAvatarUrl(
        sid,
        m.senderAvatarUrl,
        senderChatId: senderChatId,
        isAnonymousAdmin: isAnon,
        isMirroredChannelPost: isMirrored,
        isBot: isBot,
      ),
    );
  }

  if (m.isOwn) return m;
  final peerId = m.senderId.trim();
  if (!ContactsService.shouldResolveUserIdentity(
    peerId,
    senderChatId: senderChatId,
    isAnonymousAdmin: isAnon,
    isMirroredChannelPost: isMirrored,
    isBot: isBot,
  )) {
    return m;
  }
  return m.copyWith(
    chatName: ContactsService.resolvePeerName(
      peerId,
      m.chatName,
      senderChatId: senderChatId,
      isAnonymousAdmin: isAnon,
      isMirroredChannelPost: isMirrored,
      isBot: isBot,
    ),
    senderName: ContactsService.resolvePeerName(
      peerId,
      m.senderName,
      senderChatId: senderChatId,
      isAnonymousAdmin: isAnon,
      isMirroredChannelPost: isMirrored,
      isBot: isBot,
    ),
    avatarUrl: ContactsService.resolvePeerAvatarUrl(
      peerId,
      m.avatarUrl,
      senderChatId: senderChatId,
      isAnonymousAdmin: isAnon,
      isMirroredChannelPost: isMirrored,
      isBot: isBot,
    ),
    senderAvatarUrl: ContactsService.resolvePeerAvatarUrl(
      peerId,
      m.senderAvatarUrl,
      senderChatId: senderChatId,
      isAnonymousAdmin: isAnon,
      isMirroredChannelPost: isMirrored,
      isBot: isBot,
    ),
  );
}

Future<String?> _authToken({String targetUserId = ''}) async {
  try {
    final manager = AccountManager();
    if (manager.accounts.isEmpty && manager.currentAccount == null) {
      await manager.init();
    }
    if (targetUserId.isNotEmpty) {
      for (final acct in manager.accounts) {
        if (acct.userId == targetUserId && acct.token.isNotEmpty) {
          return acct.token;
        }
      }
      // Never fall back to another account's token when a specific targetUserId was requested.
      return null;
    }
    final token = manager.currentAccount?.token;
    return (token == null || token.isEmpty) ? null : token;
  } catch (e) {
    debugPrint('NotificationActions: token load failed: $e');
    return null;
  }
}

Future<bool> _post(
  String url,
  String token,
  Map<String, dynamic>? body, {
  String deviceId = '',
}) async {
  try {
    final response = await http
        .post(
          Uri.parse(url),
          headers: <String, String>{
            'Content-Type': 'application/json',
            'Authorization': 'Bearer $token',
            if (deviceId.isNotEmpty) 'X-Device-ID': deviceId,
          },
          body: body != null ? jsonEncode(body) : null,
        )
        .timeout(const Duration(seconds: 15));
    return response.statusCode >= 200 && response.statusCode < 300;
  } catch (e) {
    debugPrint('NotificationActions: POST $url failed: $e');
    return false;
  }
}
