import 'package:flutter/material.dart';

import '../../screens/settings/chat_storage_detail_screen.dart';
import '../../services/cache_service.dart';
import '../../services/storage_settings_provider.dart';
import '../../utils/swipe_back_route.dart';

/// Opens the Telegram-style per-chat storage explorer ([ChatStorageDetailScreen])
/// with media gallery preview, inline audio playback, native document opening,
/// per-category selective cleanup, and "Keep Forever" auto-cleanup protection.
Future<void> showChatCacheDetailSheet({
  required BuildContext context,
  required StorageSettingsProvider provider,
  required ChatCacheDetail chat,
  required String resolvedName,
  required String? resolvedAvatar,
  required String? peerUserId,
  required bool isPrivate,
  required bool isPrivateHuman,
}) async {
  await Navigator.of(context).push<void>(
    SwipeBackPageRoute<void>(
      builder: (_) => ChatStorageDetailScreen(
        provider: provider,
        initialChat: chat,
        resolvedName: resolvedName,
        resolvedAvatar: resolvedAvatar,
        peerUserId: peerUserId,
        isPrivate: isPrivate,
        isPrivateHuman: isPrivateHuman,
      ),
    ),
  );
}
