import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:iconoir_flutter/iconoir_flutter.dart' as iconoir;
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';
import 'package:share_plus/share_plus.dart';

import '../../l10n/app_localizations.dart';
import '../../models/theav_media_item.dart';
import '../../screens/chat/channel_screen.dart';
import '../../screens/chat/group_chat_screen.dart';
import '../../screens/chat/private_chat_screen.dart';
import '../../services/cache_service.dart';
import '../../services/chat_instant_cache.dart';
import '../../services/chat_service.dart';
import '../../services/contacts_service.dart';
import '../../services/database/app_database.dart';
import '../../services/file_service.dart';
import '../../services/glass_toast_service.dart';
import '../../services/media_cache_manager.dart';
import '../../services/tiling_layout_controller.dart';
import '../../services/voice_playback_service.dart';
import '../../utils/date_time_utils.dart';
import '../../utils/haptic_utils.dart';
import '../../utils/swipe_back_route.dart';
import '../chat/forward_chat_picker_sheet.dart';
import '../design_system/theav_design_system.dart';
import '../media_viewer/theav_media_viewer.dart';
import '../message/blurred_media_placeholder.dart';
import '../privacy/privacy_visual_tokens.dart';
import '../tiling/tile_viewport_scope.dart';
import 'storage_visual_tokens.dart';

/// Sort ordering for cached file explorers (mirrors Telegram's Size / Date toggle).
enum StorageFileSort { largest, newest }

/// Actions available in the floating context menu for cached storage files/media.
enum StorageMediaMenuAction {
  showInChat,
  open,
  save,
  showInFolder,
  forward,
  share,
  toggleSelect,
  delete,
}

/// Shared actions to preview, play, navigate to chat, save, share, forward,
/// or delete locally cached files directly from Storage screens.
class StorageMediaActions {
  StorageMediaActions._();

  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static bool get isMobilePlatform =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static bool canShowInChat(CachedFileEntry entry) =>
      entry.chatId != null && entry.chatId!.trim().isNotEmpty;

  static bool isEntryProtected(
    CachedFileEntry entry, {
    Map<String, DbChat>? dbChatsById,
  }) {
    final chatId = entry.chatId?.trim() ?? '';
    if (chatId.isEmpty) return false;
    if (dbChatsById?[chatId]?.hasProtectedContent == true) {
      return true;
    }
    final instant = ChatInstantCache.instance.getSync(chatId)?.chat;
    if (instant?.hasProtectedContent == true) {
      return true;
    }
    return false;
  }

  static void _showProtectedContentToast(BuildContext context) {
    if (!context.mounted) return;
    GlassToastService().show(
      context,
      'Сохранение и пересылка запрещены в этом чате',
      icon: Icons.lock_outline_rounded,
    );
  }

  static bool canForward(
    CachedFileEntry entry, {
    Map<String, DbChat>? dbChatsById,
  }) {
    if (!canShowInChat(entry)) return false;
    if (isEntryProtected(entry, dbChatsById: dbChatsById)) return false;
    final mid = entry.messageId?.trim() ?? '';
    return mid.isNotEmpty && !mid.startsWith('local_');
  }

  static TheavMediaKind _kindForEntry(CachedFileEntry entry) {
    final mt = (entry.messageType ?? '').toLowerCase();
    final lowerPath = entry.path.toLowerCase();
    if (mt == 'gif' || mt == 'animation' || lowerPath.endsWith('.gif')) {
      return TheavMediaKind.gif;
    }
    if (entry.category == 'videos' ||
        mt == 'video' ||
        mt == 'video_note' ||
        mt == 'round') {
      return TheavMediaKind.video;
    }
    return TheavMediaKind.photo;
  }

  static String heroTagForEntry(CachedFileEntry entry) =>
      'storage_cached_media_${entry.path}';

  /// Opens the originating chat (and highlights [messageId] when available),
  /// handling both desktop tiling workspaces and mobile push navigation.
  static Future<void> openChatOrMessage(
    BuildContext context, {
    required String chatId,
    String? messageId,
    String? fallbackChatName,
    Map<String, DbChat>? dbChatsById,
  }) async {
    final cleanChatId = chatId.trim();
    if (cleanChatId.isEmpty) return;
    String? cleanMsgId =
        (messageId != null && messageId.trim().isNotEmpty)
            ? messageId.trim()
            : null;
    if (cleanMsgId != null && cleanMsgId.startsWith('local_')) {
      try {
        final dbMsg = await AppDatabase().getMessageByLocalId(cleanMsgId);
        final resolvedServerId = dbMsg?.serverId?.trim();
        if (resolvedServerId != null && resolvedServerId.isNotEmpty) {
          cleanMsgId = resolvedServerId;
        }
      } catch (_) {}
      if (!context.mounted) return;
    }

    final l10n = context.l10n;
    final instantChat = ChatInstantCache.instance.getSync(cleanChatId)?.chat;
    DbChat? dbChat = dbChatsById?[cleanChatId];
    if (instantChat == null && dbChat == null) {
      try {
        final chats = await AppDatabase().getChats();
        for (final c in chats) {
          if (c.chatId == cleanChatId) {
            dbChat = c;
            break;
          }
        }
      } catch (_) {}
    }

    String chatType = instantChat?.chatType ?? dbChat?.chatType ?? '';
    String rawName =
        instantChat?.name ?? dbChat?.name ?? fallbackChatName ?? '';
    String? rawAvatar = instantChat?.avatarUrl ?? dbChat?.avatarUrl;
    String? otherUserId = instantChat?.otherUserId ?? dbChat?.otherUserId;
    bool isBot = instantChat?.isBot ?? dbChat?.isBot ?? false;
    bool isOnline = instantChat?.isOnline ?? false;
    DateTime? lastSeen = DateTimeUtils.parseUtcDateTime(instantChat?.lastSeen);

    if (chatType.isEmpty) {
      try {
        final res = await ChatService.getChat(cleanChatId);
        if (res['success'] == true && res['chat'] is ChatDetails) {
          final details = res['chat'] as ChatDetails;
          chatType = details.chatType;
          if (rawName.isEmpty) rawName = details.name;
          rawAvatar ??= details.avatarUrl;
        }
      } catch (_) {}
    }
    if (!context.mounted) return;
    if (chatType.isEmpty) {
      chatType = 'private';
    }

    final bool isPrivateHuman = chatType == 'private' &&
        !isBot &&
        ContactsService.shouldResolveUserIdentity(otherUserId);
    final String displayName = chatType == 'saved'
        ? l10n.translate('chat_saved_messages')
        : (chatType == 'system'
            ? PrivateChatScreen.resolveSystemChatTitle(context, rawName)
            : (isPrivateHuman
                ? ContactsService.resolvePeerName(
                    otherUserId,
                    rawName,
                    isBot: isBot,
                  )
                : rawName));
    final String? resolvedAvatar = isPrivateHuman
        ? ContactsService.resolvePeerAvatarUrl(
            otherUserId,
            rawAvatar,
            isBot: isBot,
          )
        : rawAvatar;

    final tiling = TilingLayoutController.instance;
    final tileId = TileViewportScope.maybeTileIdOf(context);
    if (tiling.isWorkspaceMounted &&
        (tileId == null || tileId == TilingLayoutController.kLeftTileId)) {
      tiling.openChatInActiveTile(
        chatId: cleanChatId,
        chatType: chatType,
        chatName: displayName,
        avatarUrl: resolvedAvatar,
        otherUserId: otherUserId,
        otherUserOnline: isOnline,
        otherUserLastSeen: lastSeen,
        initialMessageId: cleanMsgId,
      );
      return;
    }

    final Widget screen = switch (chatType) {
      'group' || 'supergroup' => GroupChatScreen(
          chatId: cleanChatId,
          groupName: displayName.isNotEmpty ? displayName : null,
          groupAvatar: resolvedAvatar,
          initialMessageId: cleanMsgId,
        ),
      'channel' => ChannelScreen(
          channelId: cleanChatId,
          channelName: displayName.isNotEmpty ? displayName : null,
          channelAvatar: resolvedAvatar,
          highlightMessageId: cleanMsgId,
        ),
      'system' => PrivateChatScreen(
          chatId: cleanChatId,
          otherUserName: displayName,
          otherUserAvatar: resolvedAvatar,
          otherUserOnline: isOnline,
          otherUserLastSeen: lastSeen,
          otherUserId: otherUserId,
          initialChatType: 'system',
          initialMessageId: cleanMsgId,
        ),
      _ => PrivateChatScreen(
          chatId: cleanChatId,
          otherUserName: displayName,
          otherUserAvatar: resolvedAvatar,
          otherUserOnline: isOnline,
          otherUserLastSeen: lastSeen,
          otherUserId: otherUserId,
          initialMessageId: cleanMsgId,
        ),
    };

    await Navigator.of(context).push(
      SwipeBackPageRoute(builder: (_) => screen),
    );
  }

  /// Saves a cached file to the mobile gallery (for photos/videos) or to the
  /// configured downloads directory.
  static Future<void> saveEntryToDevice(
    BuildContext context,
    CachedFileEntry entry, {
    Map<String, DbChat>? dbChatsById,
  }) async {
    if (kIsWeb) return;
    if (isEntryProtected(entry, dbChatsById: dbChatsById)) {
      _showProtectedContentToast(context);
      return;
    }
    final l10n = context.l10n;
    final file = File(entry.path);
    if (!await file.exists()) {
      if (!context.mounted) return;
      GlassToastService().show(
        context,
        l10n.trOr('storage_file_not_found', 'Файл уже удалён'),
      );
      return;
    }

    try {
      final isMedia = entry.category == 'photos' || entry.category == 'videos';
      final fileName = entry.effectiveName.trim().isNotEmpty
          ? entry.effectiveName.trim()
          : p.basename(entry.path);
      bool savedToGallery = false;

      if (isMobilePlatform && isMedia) {
        try {
          final permission = await PhotoManager.requestPermissionExtend();
          if (permission.hasAccess) {
            if (entry.category == 'videos') {
              await PhotoManager.editor.saveVideo(file, title: fileName);
            } else {
              await PhotoManager.editor.saveImageWithPath(
                file.path,
                title: fileName,
              );
            }
            savedToGallery = true;
          }
        } catch (e) {
          debugPrint('[StorageMediaActions] PhotoManager save fallback: $e');
        }
      }

      if (!savedToGallery) {
        final dirPath = await FileService().getDefaultDownloadDirectory();
        final dir = Directory(dirPath);
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        String targetPath = p.join(dir.path, fileName);
        if (await File(targetPath).exists()) {
          final ext = p.extension(fileName);
          final stem = p.basenameWithoutExtension(fileName);
          targetPath = p.join(
            dir.path,
            '${stem}_${DateTime.now().millisecondsSinceEpoch}$ext',
          );
        }
        await file.copy(targetPath);
      }

      HapticUtils.impact();
      if (!context.mounted) return;
      GlassToastService().show(
        context,
        savedToGallery
            ? l10n.trOr('media_viewer_saved_to_gallery', 'Сохранено в галерею')
            : l10n.trOr(
                'media_viewer_saved_to_downloads',
                'Сохранено в загрузки',
              ),
        iconWidget: iconoir.Check(
          width: 16,
          height: 16,
          color: PrivacyPastelPalette.resolve(context, PrivacyTone.mint)
              .foreground,
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      GlassToastService().showError(
        context,
        l10n
            .trOr('profile_save_error', 'Ошибка сохранения: {error}')
            .replaceAll('{error}', e.toString()),
      );
    }
  }

  /// Reveals a cached file inside the desktop OS file manager.
  static Future<void> revealEntryInFolder(
    BuildContext context,
    CachedFileEntry entry, {
    Map<String, DbChat>? dbChatsById,
  }) async {
    if (!isDesktopPlatform) return;
    if (isEntryProtected(entry, dbChatsById: dbChatsById)) {
      _showProtectedContentToast(context);
      return;
    }
    final file = File(entry.path);
    if (!await file.exists()) {
      if (!context.mounted) return;
      GlassToastService().show(
        context,
        context.l10n.trOr('storage_file_not_found', 'Файл уже удалён'),
      );
      return;
    }
    try {
      if (Platform.isWindows) {
        await Process.run('explorer', ['/select,${file.path}']);
      } else if (Platform.isMacOS) {
        await Process.run('open', ['-R', file.path]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [file.parent.path]);
      }
    } catch (_) {
      if (!context.mounted) return;
      GlassToastService().show(
        context,
        context.l10n.trOr(
          'storage_open_folder_error',
          'Не удалось открыть папку',
        ),
      );
    }
  }

  /// Opens the native share sheet for a cached file.
  static Future<void> shareEntry(
    BuildContext context,
    CachedFileEntry entry, {
    Map<String, DbChat>? dbChatsById,
  }) async {
    if (kIsWeb) return;
    if (isEntryProtected(entry, dbChatsById: dbChatsById)) {
      _showProtectedContentToast(context);
      return;
    }
    final file = File(entry.path);
    if (!await file.exists()) {
      if (!context.mounted) return;
      GlassToastService().show(
        context,
        context.l10n.trOr('storage_file_not_found', 'Файл уже удалён'),
      );
      return;
    }
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: <XFile>[XFile(file.path)],
          text: entry.effectiveName,
        ),
      );
    } catch (_) {}
  }

  /// Opens the in-app forward chat picker for a cached message file.
  static Future<void> forwardEntry(
    BuildContext context,
    CachedFileEntry entry, {
    Map<String, DbChat>? dbChatsById,
  }) async {
    if (isEntryProtected(entry, dbChatsById: dbChatsById)) {
      _showProtectedContentToast(context);
      return;
    }
    if (!canForward(entry, dbChatsById: dbChatsById)) return;
    await ForwardChatPickerSheet.show(
      context,
      fromChatId: entry.chatId!,
      messageIds: <String>[entry.messageId!],
    );
  }

  /// Shows the compact anchored context menu for a cached media tile or file row.
  static Future<void> showEntryContextMenu(
    BuildContext context, {
    required CachedFileEntry entry,
    required Offset anchorPosition,
    required bool isSelected,
    required VoidCallback onToggleSelect,
    required VoidCallback onOpen,
    Future<bool> Function(CachedFileEntry entry)? onDeleteEntry,
    Map<String, DbChat>? dbChatsById,
    String? fallbackChatTitle,
  }) async {
    final l10n = context.l10n;
    final isProtected = isEntryProtected(entry, dbChatsById: dbChatsById);
    final isMedia = entry.category == 'photos' || entry.category == 'videos';
    final isAudio = entry.category == 'audio';
    final voiceSvc = VoicePlaybackService();
    final isPlayingAudio = isAudio &&
        voiceSvc.activeMessageId == audioKeyForEntry(entry) &&
        voiceSvc.isPlaying;

    final openLabel = isAudio
        ? (isPlayingAudio
            ? l10n.trOr('storage_menu_pause', 'Пауза')
            : l10n.trOr('storage_menu_play', 'Воспроизвести'))
        : l10n.trOr('storage_menu_open', 'Открыть');

    final saveLabel = (isMobilePlatform && isMedia)
        ? l10n.trOr('media_viewer_save_to_gallery', 'Сохранить в галерею')
        : l10n.trOr('media_viewer_save_to_downloads', 'Сохранить в загрузки');

    final subtitleParts = <String>[
      entry.sizeHuman,
      if (entry.chatName != null && entry.chatName!.trim().isNotEmpty)
        entry.chatName!.trim()
      else if (fallbackChatTitle != null && fallbackChatTitle.trim().isNotEmpty)
        fallbackChatTitle.trim(),
    ];

    final items = <TheavContextMenuItem<StorageMediaMenuAction>>[
      if (canShowInChat(entry))
        TheavContextMenuItem(
          value: StorageMediaMenuAction.showInChat,
          label: l10n.trOr('storage_menu_show_in_chat', 'Показать в чате'),
          icon: const iconoir.ChatLines(width: 18, height: 18),
        ),
      if (!isProtected || isMedia || isAudio)
        TheavContextMenuItem(
          value: StorageMediaMenuAction.open,
          label: openLabel,
          icon: isAudio
              ? (isPlayingAudio
                  ? const iconoir.Pause(width: 18, height: 18)
                  : const iconoir.Play(width: 18, height: 18))
              : const iconoir.Eye(width: 18, height: 18),
        ),
      if (!kIsWeb && !isProtected)
        TheavContextMenuItem(
          value: StorageMediaMenuAction.save,
          label: saveLabel,
          icon: const iconoir.Download(width: 18, height: 18),
        ),
      if (isDesktopPlatform && !isProtected)
        TheavContextMenuItem(
          value: StorageMediaMenuAction.showInFolder,
          label: l10n.trOr('storage_menu_show_in_folder', 'Показать в папке'),
          icon: const iconoir.Folder(width: 18, height: 18),
        ),
      if (!isProtected && canForward(entry, dbChatsById: dbChatsById))
        TheavContextMenuItem(
          value: StorageMediaMenuAction.forward,
          label: l10n.trOr('forward', 'Переслать'),
          icon: const iconoir.ForwardMessage(width: 18, height: 18),
        ),
      if (!kIsWeb && !isProtected)
        TheavContextMenuItem(
          value: StorageMediaMenuAction.share,
          label: l10n.trOr('share', 'Поделиться'),
          icon: const iconoir.ShareIos(width: 18, height: 18),
        ),
      TheavContextMenuItem(
        value: StorageMediaMenuAction.toggleSelect,
        label: isSelected
            ? l10n.trOr('storage_menu_deselect', 'Снять выбор')
            : l10n.trOr('storage_menu_select', 'Выбрать'),
        icon: const iconoir.CheckCircle(width: 18, height: 18),
        dividerBefore: true,
      ),
      if (onDeleteEntry != null)
        TheavContextMenuItem(
          value: StorageMediaMenuAction.delete,
          label: l10n.trOr('storage_menu_delete_from_cache', 'Удалить из кэша'),
          icon: const iconoir.Trash(width: 18, height: 18),
          isDestructive: true,
          dividerBefore: true,
        ),
    ];

    HapticUtils.selection();
    final choice = await showTheavContextMenu<StorageMediaMenuAction>(
      context: context,
      anchorPosition: anchorPosition,
      headerTitle: entry.effectiveName,
      headerSubtitle: subtitleParts.join(' • '),
      items: items,
    );
    if (choice == null || !context.mounted) return;

    switch (choice) {
      case StorageMediaMenuAction.showInChat:
        await openChatOrMessage(
          context,
          chatId: entry.chatId!,
          messageId: entry.messageId,
          fallbackChatName: entry.chatName ?? fallbackChatTitle,
          dbChatsById: dbChatsById,
        );
      case StorageMediaMenuAction.open:
        onOpen();
      case StorageMediaMenuAction.save:
        await saveEntryToDevice(context, entry, dbChatsById: dbChatsById);
      case StorageMediaMenuAction.showInFolder:
        await revealEntryInFolder(context, entry, dbChatsById: dbChatsById);
      case StorageMediaMenuAction.forward:
        await forwardEntry(context, entry, dbChatsById: dbChatsById);
      case StorageMediaMenuAction.share:
        await shareEntry(context, entry, dbChatsById: dbChatsById);
      case StorageMediaMenuAction.toggleSelect:
        onToggleSelect();
      case StorageMediaMenuAction.delete:
        if (onDeleteEntry != null) {
          await onDeleteEntry(entry);
        }
    }
  }

  /// Opens full-screen swipeable [TheavMediaViewer] directly from local disk paths
  /// with Storage actions ("Показать в чате", "Переслать", "Удалить из кэша").
  static Future<void> openCachedMediaGallery(
    BuildContext context, {
    required List<CachedFileEntry> mediaEntries,
    required int initialIndex,
    String? fallbackTitle,
    Map<String, DbChat>? dbChatsById,
    Future<bool> Function(CachedFileEntry entry)? onDeleteEntry,
  }) async {
    if (mediaEntries.isEmpty) return;
    final safeIndex = initialIndex.clamp(0, mediaEntries.length - 1);
    final entriesByPath = <String, CachedFileEntry>{
      for (final e in mediaEntries) e.path: e,
    };
    final items = mediaEntries
        .map(
          (entry) => TheavMediaItem(
            id: entry.messageId ?? entry.path,
            kind: _kindForEntry(entry),
            url: entry.mediaUrl ?? entry.path,
            localFilePath: kIsWeb ? null : entry.path,
            thumbBase64: entry.thumbBase64,
            heroTag: heroTagForEntry(entry),
            durationSeconds: entry.durationSeconds,
            fileSize: entry.sizeBytes,
            fileName: entry.effectiveName,
            senderName: entry.senderName ?? entry.chatName ?? fallbackTitle,
            timestamp: entry.modifiedAt,
            messageId: entry.messageId,
            chatId: entry.chatId,
            hasProtectedContent: isEntryProtected(
              entry,
              dbChatsById: dbChatsById,
            ),
          ),
        )
        .toList(growable: false);

    final allProtected = items.every((item) => item.hasProtectedContent);
    final l10n = context.l10n;
    final config = TheavMediaViewerConfig(
      onJumpToMessage: (viewerCtx, item) async {
        final chatId = item.chatId?.trim() ?? '';
        if (chatId.isEmpty) return;
        final entry =
            item.localFilePath != null ? entriesByPath[item.localFilePath!] : null;
        Navigator.of(viewerCtx).pop();
        if (!context.mounted) return;
        await openChatOrMessage(
          context,
          chatId: chatId,
          messageId: item.messageId,
          fallbackChatName: entry?.chatName ?? fallbackTitle,
          dbChatsById: dbChatsById,
        );
      },
      onForwardItem: allProtected
          ? null
          : (viewerCtx, item) async {
              if (item.hasProtectedContent) return;
              final chatId = item.chatId?.trim() ?? '';
              final msgId = item.messageId?.trim() ?? '';
              if (chatId.isEmpty ||
                  msgId.isEmpty ||
                  msgId.startsWith('local_')) {
                return;
              }
              await ForwardChatPickerSheet.show(
                viewerCtx,
                fromChatId: chatId,
                messageIds: <String>[msgId],
              );
            },
      extraActionsBuilder: (item, _) {
        final chatId = item.chatId?.trim() ?? '';
        final hasMsgId =
            item.messageId != null && item.messageId!.trim().isNotEmpty;
        if (chatId.isNotEmpty && !hasMsgId) {
          final entry = item.localFilePath != null
              ? entriesByPath[item.localFilePath!]
              : null;
          return <TheavMediaAction>[
            TheavMediaAction(
              id: 'show_in_chat',
              label: l10n.trOr('storage_menu_show_in_chat', 'Показать в чате'),
              icon: Icons.chat_bubble_outline_rounded,
              onSelected: (viewerCtx, _, __) async {
                Navigator.of(viewerCtx).pop();
                if (!context.mounted) return;
                await openChatOrMessage(
                  context,
                  chatId: chatId,
                  fallbackChatName: entry?.chatName ?? fallbackTitle,
                  dbChatsById: dbChatsById,
                );
              },
            ),
          ];
        }
        return const <TheavMediaAction>[];
      },
      onDeleteItem: onDeleteEntry == null
          ? null
          : (_, item, __) async {
              final entry = item.localFilePath != null
                  ? entriesByPath[item.localFilePath!]
                  : null;
              if (entry == null) return false;
              return onDeleteEntry(entry);
            },
    );

    HapticUtils.tap();
    await TheavMediaViewer.open<void>(
      context,
      items: items,
      initialIndex: safeIndex,
      config: config,
    );
  }

  /// Opens a cached document/file natively via [FileService.openFile].
  static Future<void> openCachedDocument(
    BuildContext context,
    CachedFileEntry entry, {
    Map<String, DbChat>? dbChatsById,
  }) async {
    HapticUtils.tap();
    if (kIsWeb) return;
    if (isEntryProtected(entry, dbChatsById: dbChatsById)) {
      _showProtectedContentToast(context);
      return;
    }
    try {
      final file = File(entry.path);
      if (!file.existsSync()) {
        if (!context.mounted) return;
        GlassToastService().show(
          context,
          context.l10n.trOr('storage_file_not_found', 'Файл уже удалён'),
        );
        return;
      }
      await FileService().openFile(entry.path);
    } catch (_) {
      if (!context.mounted) return;
      GlassToastService().show(
        context,
        context.l10n.trOr(
          'storage_open_file_error',
          'Не удалось открыть файл',
        ),
      );
    }
  }

  /// Plays or pauses a cached audio/voice file inline via [VoicePlaybackService].
  static Future<void> toggleCachedAudio(
    CachedFileEntry entry, {
    String? fallbackChatTitle,
  }) async {
    HapticUtils.tap();
    if (kIsWeb) return;
    final svc = VoicePlaybackService();
    final key = audioKeyForEntry(entry);
    if (svc.activeMessageId == key && svc.isPlaying) {
      await svc.pauseVoice();
      return;
    }
    if (svc.activeMessageId == key && !svc.isPlaying) {
      await svc.resumeVoice();
      return;
    }
    await svc.playVoice(
      messageId: key,
      audioUrl: entry.path,
      senderName: entry.senderName ?? entry.effectiveName,
      chatId: entry.chatId,
      chatTitle: fallbackChatTitle ?? entry.chatName,
      initialDuration: entry.durationSeconds != null
          ? Duration(seconds: entry.durationSeconds!)
          : null,
    );
  }

  static String audioKeyForEntry(CachedFileEntry entry) =>
      'storage_audio_${entry.path}';

  static String formatDuration(int seconds) {
    final clamped = seconds < 0 ? 0 : seconds;
    final m = clamped ~/ 60;
    final s = clamped % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  static String formatShortDate(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final now = DateTime.now();
    if (dt.year == now.year) {
      return '$d.$m';
    }
    return '$d.$m.${dt.year % 100}';
  }

  static List<CachedFileEntry> sortEntries(
    List<CachedFileEntry> files,
    StorageFileSort sort,
  ) {
    final copy = List<CachedFileEntry>.of(files);
    if (sort == StorageFileSort.newest) {
      copy.sort((a, b) => b.modifiedAt.compareTo(a.modifiedAt));
    } else {
      copy.sort((a, b) => b.sizeBytes.compareTo(a.sizeBytes));
    }
    return copy;
  }
}

/// Compact sort & select-all bar shown above cached media/file lists.
class StorageExplorerToolbar extends StatelessWidget {
  final int itemCount;
  final int totalBytes;
  final StorageFileSort sort;
  final ValueChanged<StorageFileSort> onSortChanged;
  final bool allSelected;
  final VoidCallback? onToggleSelectAll;

  const StorageExplorerToolbar({
    super.key,
    required this.itemCount,
    required this.totalBytes,
    required this.sort,
    required this.onSortChanged,
    this.allSelected = false,
    this.onToggleSelectAll,
  });

  @override
  Widget build(BuildContext context) {
    if (itemCount == 0) return const SizedBox.shrink();
    final palette = context.theav;
    final l10n = context.l10n;
    final sortLabel = sort == StorageFileSort.largest
        ? l10n.trOr('storage_sort_by_size', 'По размеру')
        : l10n.trOr('storage_sort_by_date', 'По дате');

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 2, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '$itemCount ${l10n.translate('storage_files_count')} • ${CacheService.formatBytes(totalBytes)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w500,
                color: palette.textSecondary,
              ),
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticUtils.selection();
              onSortChanged(
                sort == StorageFileSort.largest
                    ? StorageFileSort.newest
                    : StorageFileSort.largest,
              );
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: palette.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  iconoir.SortDown(
                    width: 14,
                    height: 14,
                    color: palette.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    sortLabel,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: palette.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (onToggleSelectAll != null) ...[
            const SizedBox(width: 8),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                HapticUtils.selection();
                onToggleSelectAll!();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: Text(
                  allSelected
                      ? l10n.trOr('storage_deselect_all', 'Снять')
                      : l10n.trOr('storage_select_all', 'Выбрать все'),
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: palette.primary,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Telegram-style 3-column cached photo & video grid:
/// - Real image thumbnails and extracted native video first-frames.
/// - Tap a tile to open full-screen [TheavMediaViewer] gallery (when not selecting).
/// - Tap the animated [TheavCheckCircle] badge or long-press an unselected tile to select;
///   long-pressing an already-selected tile (or desktop right-click) opens the context menu.
class CachedMediaThumbnailGrid extends StatelessWidget {
  final List<CachedFileEntry> files;
  final Set<String> selectedPaths;
  final ValueChanged<CachedFileEntry> onToggleSelect;
  final Future<bool> Function(CachedFileEntry entry)? onDeleteEntry;
  final Map<String, DbChat>? dbChatsById;
  final String? fallbackChatTitle;
  final String emptyMessage;

  const CachedMediaThumbnailGrid({
    super.key,
    required this.files,
    required this.selectedPaths,
    required this.onToggleSelect,
    this.onDeleteEntry,
    this.dbChatsById,
    this.fallbackChatTitle,
    required this.emptyMessage,
  });

  @override
  Widget build(BuildContext context) {
    if (files.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Text(
          emptyMessage,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            color: context.theav.textSecondary,
          ),
        ),
      );
    }

    final palette = context.theav;
    final inSelectionMode = selectedPaths.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: GridView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: files.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 6,
          mainAxisSpacing: 6,
        ),
        itemBuilder: (ctx, index) {
          final entry = files[index];
          final selected = selectedPaths.contains(entry.path);
          final isVideo = entry.category == 'videos';
          final color = StorageVisualTokens.categoryColor(ctx, entry.category);

          void openGallery() {
            StorageMediaActions.openCachedMediaGallery(
              context,
              mediaEntries: files,
              initialIndex: index,
              fallbackTitle: fallbackChatTitle,
              dbChatsById: dbChatsById,
              onDeleteEntry: onDeleteEntry,
            );
          }

          void openContextMenu(Offset globalPos) {
            StorageMediaActions.showEntryContextMenu(
              context,
              entry: entry,
              anchorPosition: globalPos,
              isSelected: selected,
              onToggleSelect: () => onToggleSelect(entry),
              onOpen: openGallery,
              onDeleteEntry: onDeleteEntry,
              dbChatsById: dbChatsById,
              fallbackChatTitle: fallbackChatTitle,
            );
          }

          return GestureDetector(
            onTap: () {
              if (inSelectionMode) {
                HapticUtils.selection();
                onToggleSelect(entry);
              } else {
                openGallery();
              }
            },
            onLongPressStart: (details) {
              if (!selected) {
                HapticUtils.selection();
                onToggleSelect(entry);
              } else {
                openContextMenu(details.globalPosition);
              }
            },
            onSecondaryTapUp: (details) =>
                openContextMenu(details.globalPosition),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                color: palette.onSurface.withValues(alpha: 0.06),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedScale(
                      scale: selected ? 0.88 : 1.0,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(selected ? 10 : 12),
                        child: Hero(
                          tag: StorageMediaActions.heroTagForEntry(entry),
                          child: _CachedMediaTileVisual(
                            entry: entry,
                            isVideo: isVideo,
                            accentColor: color,
                          ),
                        ),
                      ),
                    ),
                    // Subtle bottom vignette for readable size & duration badges
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 36,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Colors.black.withValues(alpha: 0.56),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (selected)
                      IgnorePointer(
                        child: Container(
                          color: palette.primary.withValues(alpha: 0.18),
                        ),
                      ),
                    // Video duration or play badge in bottom-left
                    if (isVideo)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.62),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const iconoir.PlaySolid(
                                width: 10,
                                height: 10,
                                color: Colors.white,
                              ),
                              if (entry.durationSeconds != null &&
                                  entry.durationSeconds! > 0) ...[
                                const SizedBox(width: 3),
                                Text(
                                  StorageMediaActions.formatDuration(
                                    entry.durationSeconds!,
                                  ),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    // File size badge
                    Positioned(
                      right: 6,
                      bottom: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.62),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          entry.sizeHuman,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    // Top-right dedicated tap target for animated selection circle
                    Positioned(
                      top: 2,
                      right: 2,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          HapticUtils.selection();
                          onToggleSelect(entry);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(4),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selected
                                  ? Colors.transparent
                                  : Colors.black.withValues(alpha: 0.34),
                            ),
                            child: TheavCheckCircle(
                              selected: selected,
                              size: 22,
                              inactiveBorderColor:
                                  Colors.white.withValues(alpha: 0.90),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Telegram-style list for cached documents, audio/voice notes, large files, or other.
/// - Photos/videos show real thumbnails and tap opens [TheavMediaViewer].
/// - Audio/voice rows feature inline Play/Pause + live progress via [VoicePlaybackService].
/// - Documents show extension badges, original filenames, and open natively on tap.
/// - Tapping the animated [TheavCheckCircle] or long-pressing toggles multi-select.
class CachedFilesListSection extends StatelessWidget {
  final List<CachedFileEntry> files;
  final Set<String> selectedPaths;
  final ValueChanged<CachedFileEntry> onToggleSelect;
  final Future<bool> Function(CachedFileEntry entry)? onDeleteEntry;
  final Map<String, DbChat>? dbChatsById;
  final bool showChatNameInSubtitle;
  final String? fallbackChatTitle;
  final String emptyMessage;

  const CachedFilesListSection({
    super.key,
    required this.files,
    required this.selectedPaths,
    required this.onToggleSelect,
    this.onDeleteEntry,
    this.dbChatsById,
    this.showChatNameInSubtitle = false,
    this.fallbackChatTitle,
    required this.emptyMessage,
  });

  @override
  Widget build(BuildContext context) {
    if (files.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        child: Text(
          emptyMessage,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13.5,
            color: context.theav.textSecondary,
          ),
        ),
      );
    }

    final l10n = context.l10n;
    final inSelectionMode = selectedPaths.isNotEmpty;
    final mediaPool = files
        .where((f) => f.category == 'photos' || f.category == 'videos')
        .toList(growable: false);

    return TheavInsetGroup(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      dividerIndent: 70,
      children: [
        for (final entry in files)
          _CachedFileRow(
            entry: entry,
            selected: selectedPaths.contains(entry.path),
            inSelectionMode: inSelectionMode,
            showChatName: showChatNameInSubtitle,
            fallbackChatTitle: fallbackChatTitle,
            l10n: l10n,
            onToggleSelect: () => onToggleSelect(entry),
            onOpen: () {
              if (entry.category == 'photos' || entry.category == 'videos') {
                final idx = mediaPool.indexWhere((e) => e.path == entry.path);
                StorageMediaActions.openCachedMediaGallery(
                  context,
                  mediaEntries: mediaPool.isEmpty ? [entry] : mediaPool,
                  initialIndex: idx < 0 ? 0 : idx,
                  fallbackTitle: fallbackChatTitle,
                  dbChatsById: dbChatsById,
                  onDeleteEntry: onDeleteEntry,
                );
              } else if (entry.category == 'audio') {
                StorageMediaActions.toggleCachedAudio(
                  entry,
                  fallbackChatTitle: fallbackChatTitle,
                );
              } else {
                StorageMediaActions.openCachedDocument(
                  context,
                  entry,
                  dbChatsById: dbChatsById,
                );
              }
            },
            onShowContextMenu: (anchorPos) {
              void doOpen() {
                if (entry.category == 'photos' || entry.category == 'videos') {
                  final idx = mediaPool.indexWhere((e) => e.path == entry.path);
                  StorageMediaActions.openCachedMediaGallery(
                    context,
                    mediaEntries: mediaPool.isEmpty ? [entry] : mediaPool,
                    initialIndex: idx < 0 ? 0 : idx,
                    fallbackTitle: fallbackChatTitle,
                    dbChatsById: dbChatsById,
                    onDeleteEntry: onDeleteEntry,
                  );
                } else if (entry.category == 'audio') {
                  StorageMediaActions.toggleCachedAudio(
                    entry,
                    fallbackChatTitle: fallbackChatTitle,
                  );
                } else {
                  StorageMediaActions.openCachedDocument(
                    context,
                    entry,
                    dbChatsById: dbChatsById,
                  );
                }
              }

              StorageMediaActions.showEntryContextMenu(
                context,
                entry: entry,
                anchorPosition: anchorPos,
                isSelected: selectedPaths.contains(entry.path),
                onToggleSelect: () => onToggleSelect(entry),
                onOpen: doOpen,
                onDeleteEntry: onDeleteEntry,
                dbChatsById: dbChatsById,
                fallbackChatTitle: fallbackChatTitle,
              );
            },
          ),
      ],
    );
  }
}

class _CachedFileRow extends StatelessWidget {
  final CachedFileEntry entry;
  final bool selected;
  final bool inSelectionMode;
  final bool showChatName;
  final String? fallbackChatTitle;
  final AppLocalizations l10n;
  final VoidCallback onToggleSelect;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onShowContextMenu;

  const _CachedFileRow({
    required this.entry,
    required this.selected,
    required this.inSelectionMode,
    required this.showChatName,
    required this.fallbackChatTitle,
    required this.l10n,
    required this.onToggleSelect,
    required this.onOpen,
    required this.onShowContextMenu,
  });

  String _displayTitle() {
    if (entry.category == 'audio' &&
        (entry.displayName == null || entry.displayName!.trim().isEmpty)) {
      if ((entry.messageType ?? '').toLowerCase() == 'voice') {
        return l10n.trOr('storage_voice_message', 'Голосовое сообщение');
      }
    }
    return entry.effectiveName;
  }

  String _baseSubtitle() {
    final parts = <String>[];
    if (entry.durationSeconds != null && entry.durationSeconds! > 0) {
      parts.add(StorageMediaActions.formatDuration(entry.durationSeconds!));
    } else {
      parts.add(StorageVisualTokens.categoryLabel(l10n, entry.category));
    }
    parts.add(StorageMediaActions.formatShortDate(entry.modifiedAt));
    if (showChatName && entry.chatName != null && entry.chatName!.isNotEmpty) {
      parts.add(entry.chatName!);
    }
    return parts.join(' • ');
  }

  @override
  Widget build(BuildContext context) {
    final color = StorageVisualTokens.categoryColor(context, entry.category);
    final isAudio = entry.category == 'audio';
    final isMedia = entry.category == 'photos' || entry.category == 'videos';

    if (isAudio) {
      final voiceSvc = VoicePlaybackService();
      final audioKey = StorageMediaActions.audioKeyForEntry(entry);
      return ListenableBuilder(
        listenable: voiceSvc,
        builder: (ctx, _) {
          final isCurrent = voiceSvc.activeMessageId == audioKey;
          final isPlaying = isCurrent && voiceSvc.isPlaying;
          final durMs = voiceSvc.duration.inMilliseconds;
          final progress = isCurrent && durMs > 0
              ? (voiceSvc.position.inMilliseconds / durMs).clamp(0.0, 1.0)
              : 0.0;
          final subtitle = isCurrent && durMs > 0
              ? '${StorageMediaActions.formatDuration(voiceSvc.position.inSeconds)} / ${StorageMediaActions.formatDuration(voiceSvc.duration.inSeconds)} • ${entry.sizeHuman}'
              : _baseSubtitle();

          return TheavListRow(
            leading: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onOpen,
              child: SizedBox(
                width: 42,
                height: 42,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: color.withValues(alpha: 0.14),
                        shape: BoxShape.circle,
                      ),
                    ),
                    if (isCurrent)
                      SizedBox(
                        width: 42,
                        height: 42,
                        child: CircularProgressIndicator(
                          value: progress,
                          strokeWidth: 2.4,
                          color: color,
                          backgroundColor: color.withValues(alpha: 0.16),
                        ),
                      ),
                    if (isPlaying)
                      iconoir.PauseSolid(width: 18, height: 18, color: color)
                    else
                      Padding(
                        padding: const EdgeInsets.only(left: 2),
                        child: iconoir.PlaySolid(
                          width: 18,
                          height: 18,
                          color: color,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            title: _displayTitle(),
            subtitle: subtitle,
            valueText: isCurrent ? null : entry.sizeHuman,
            trailing: TheavCheckCircle(
              selected: selected,
              size: 22,
              onTap: onToggleSelect,
            ),
            onTap: inSelectionMode
                ? () {
                    HapticUtils.selection();
                    onToggleSelect();
                  }
                : onOpen,
            onLongPressStart: (details) {
              if (!selected) {
                HapticUtils.selection();
                onToggleSelect();
              } else {
                onShowContextMenu(details.globalPosition);
              }
            },
            onSecondaryTapUp: (details) =>
                onShowContextMenu(details.globalPosition),
          );
        },
      );
    }

    Widget leading;
    if (isMedia) {
      leading = ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 42,
          height: 42,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Hero(
                tag: StorageMediaActions.heroTagForEntry(entry),
                child: _CachedMediaTileVisual(
                  entry: entry,
                  isVideo: entry.category == 'videos',
                  accentColor: color,
                  compact: true,
                ),
              ),
              if (entry.category == 'videos')
                Center(
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.56),
                      shape: BoxShape.circle,
                    ),
                    child: const Center(
                      child: iconoir.PlaySolid(
                        width: 10,
                        height: 10,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    } else {
      final ext = p
          .extension(entry.effectiveName)
          .replaceFirst('.', '')
          .toUpperCase();
      final showExtBadge = ext.isNotEmpty && ext.length <= 4;
      leading = Container(
        width: 42,
        height: 42,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(11),
        ),
        child: Center(
          child: showExtBadge
              ? Text(
                  ext,
                  style: TextStyle(
                    fontSize: ext.length >= 4 ? 10 : 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                    color: color,
                  ),
                )
              : iconoir.Page(width: 20, height: 20, color: color),
        ),
      );
    }

    return TheavListRow(
      leading: leading,
      title: _displayTitle(),
      subtitle: _baseSubtitle(),
      valueText: entry.sizeHuman,
      trailing: TheavCheckCircle(
        selected: selected,
        size: 22,
        onTap: onToggleSelect,
      ),
      onTap: inSelectionMode
          ? () {
              HapticUtils.selection();
              onToggleSelect();
            }
          : onOpen,
      onLongPressStart: (details) {
        if (!selected) {
          HapticUtils.selection();
          onToggleSelect();
        } else {
          onShowContextMenu(details.globalPosition);
        }
      },
      onSecondaryTapUp: (details) => onShowContextMenu(details.globalPosition),
    );
  }
}

/// Renders a crisp local thumbnail for a cached photo or video (with native
/// first-frame extraction cached in [MediaCacheManager] for videos).
class _CachedMediaTileVisual extends StatefulWidget {
  final CachedFileEntry entry;
  final bool isVideo;
  final Color accentColor;
  final bool compact;

  const _CachedMediaTileVisual({
    required this.entry,
    required this.isVideo,
    required this.accentColor,
    this.compact = false,
  });

  @override
  State<_CachedMediaTileVisual> createState() => _CachedMediaTileVisualState();
}

class _CachedMediaTileVisualState extends State<_CachedMediaTileVisual> {
  Uint8List? _videoFrame;
  bool _extractionAttempted = false;

  @override
  void initState() {
    super.initState();
    _initVideoThumb();
  }

  @override
  void didUpdateWidget(covariant _CachedMediaTileVisual oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.entry.path != widget.entry.path ||
        oldWidget.isVideo != widget.isVideo) {
      _videoFrame = null;
      _extractionAttempted = false;
      _initVideoThumb();
    }
  }

  void _initVideoThumb() {
    if (!widget.isVideo || kIsWeb) return;
    final syncThumb = MediaCacheManager.instance
        .getCachedVideoThumbnailSync(widget.entry.path);
    if (syncThumb != null) {
      _videoFrame = syncThumb;
      return;
    }
    if ((Platform.isAndroid || Platform.isIOS || Platform.isMacOS) &&
        !_extractionAttempted) {
      _extractionAttempted = true;
      _extractNativeVideoThumb(widget.entry.path);
    }
  }

  Future<void> _extractNativeVideoThumb(String videoPath) async {
    final bytes = await MediaCacheManager.instance.extractVideoThumbnail(
      videoPath,
      maxSize: widget.compact ? 240 : 480,
    );
    if (bytes != null && bytes.isNotEmpty && mounted && widget.entry.path == videoPath) {
      setState(() => _videoFrame = bytes);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hasBlur = widget.entry.thumbBase64 != null &&
        widget.entry.thumbBase64!.isNotEmpty;
    final Widget placeholder = hasBlur
        ? BlurredMediaPlaceholder(
            thumbBase64: widget.entry.thumbBase64,
            fit: BoxFit.cover,
          )
        : _fallbackBox();

    if (!widget.isVideo && !kIsWeb) {
      return Stack(
        fit: StackFit.expand,
        children: [
          placeholder,
          Image.file(
            File(widget.entry.path),
            fit: BoxFit.cover,
            cacheWidth: widget.compact ? 140 : 320,
            filterQuality: FilterQuality.low,
            gaplessPlayback: true,
            frameBuilder: theavMediaFadeInFrameBuilder,
            errorBuilder: (_, __, ___) => _fallbackBox(),
          ),
        ],
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        placeholder,
        if (_videoFrame != null)
          Image.memory(
            _videoFrame!,
            fit: BoxFit.cover,
            cacheWidth: widget.compact ? 140 : 320,
            filterQuality: FilterQuality.low,
            gaplessPlayback: true,
            frameBuilder: theavMediaFadeInFrameBuilder,
          ),
      ],
    );
  }

  Widget _fallbackBox() {
    return Container(
      color: widget.accentColor.withValues(alpha: 0.16),
      child: Center(
        child: widget.isVideo
            ? iconoir.PlaySolid(
                width: widget.compact ? 16 : 26,
                height: widget.compact ? 16 : 26,
                color: widget.accentColor,
              )
            : iconoir.MediaImage(
                width: widget.compact ? 18 : 24,
                height: widget.compact ? 18 : 24,
                color: widget.accentColor,
              ),
      ),
    );
  }
}
